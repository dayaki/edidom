"""In-process async job manager for ffmpeg and Python work.

Design (PLAN decision 7):
  * asyncio.create_subprocess_exec, capped by an asyncio.Semaphore.
  * ffmpeg spawned with start_new_session=True; cancel kills the whole process
    group so no orphaned encoders survive.
  * -progress pipe:1 parsed for progress; stderr drained concurrently (a full
    stderr pipe would otherwise deadlock a long render).
  * On startup, any job left "running"/"pending" from a killed reload is marked
    failed (reconciliation).

A "worker" is `async def worker(ctx: JobContext) -> str | None` returning the
output path. Workers call ctx.run_ffmpeg(...) for encode steps.
"""

from __future__ import annotations

import asyncio
import contextlib
import os
import signal
from collections.abc import Awaitable, Callable
from typing import Any

from sqlmodel import Session, select

from .. import config
from ..db import get_engine
from ..models import RenderJob


class JobCancelled(Exception):
    pass


def _update_job(job_id: int, **fields: Any) -> None:
    with Session(get_engine()) as s:
        job = s.get(RenderJob, job_id)
        if job is None:
            return
        for k, v in fields.items():
            setattr(job, k, v)
        s.add(job)
        s.commit()


class JobContext:
    def __init__(self, manager: "JobManager", job_id: int):
        self._manager = manager
        self.job_id = job_id
        self._base = 0.0  # progress range base for the current ffmpeg step
        self._span = 1.0

    @property
    def cancelled(self) -> bool:
        return self.job_id in self._manager._cancel_requested

    def check_cancelled(self) -> None:
        if self.cancelled:
            raise JobCancelled()

    def set_progress(self, frac: float) -> None:
        frac = max(0.0, min(1.0, frac))
        _update_job(self.job_id, progress=frac)

    async def run_ffmpeg(
        self,
        args: list[str],
        *,
        total_duration: float | None = None,
        progress_range: tuple[float, float] = (0.0, 1.0),
    ) -> None:
        """Run one ffmpeg invocation, mapping its progress into progress_range."""
        self.check_cancelled()
        base, top = progress_range
        span = max(0.0, top - base)

        cmd = [
            config.FFMPEG,
            "-nostdin",
            "-hide_banner",
            "-loglevel",
            "error",
            "-nostats",
            "-progress",
            "pipe:1",
            *args,
        ]

        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            start_new_session=True,  # own process group for clean group-kill
        )
        self._manager._procs[self.job_id] = proc

        stderr_chunks: list[bytes] = []

        async def drain_stderr() -> None:
            assert proc.stderr is not None
            while True:
                line = await proc.stderr.readline()
                if not line:
                    break
                stderr_chunks.append(line)

        async def read_progress() -> None:
            assert proc.stdout is not None
            last_written = -1.0
            while True:
                raw = await proc.stdout.readline()
                if not raw:
                    break
                line = raw.decode("utf-8", "ignore").strip()
                if line.startswith("out_time_us=") and total_duration:
                    val = line.split("=", 1)[1]
                    try:
                        secs = int(val) / 1_000_000
                        frac = base + span * min(1.0, secs / total_duration)
                        # Only persist on a visible step (~0.5%) to avoid hammering
                        # SQLite with a write on every ffmpeg progress line.
                        if frac - last_written >= 0.005:
                            _update_job(self.job_id, progress=frac)
                            last_written = frac
                    except (ValueError, ZeroDivisionError):
                        pass

        stderr_task = asyncio.create_task(drain_stderr())
        progress_task = asyncio.create_task(read_progress())

        try:
            await proc.wait()
        finally:
            await asyncio.gather(stderr_task, progress_task, return_exceptions=True)
            self._manager._procs.pop(self.job_id, None)

        if self.cancelled:
            raise JobCancelled()

        if proc.returncode != 0:
            err = b"".join(stderr_chunks).decode("utf-8", "ignore")[-4000:]
            raise RuntimeError(f"ffmpeg failed (rc={proc.returncode}): {err}")

        _update_job(self.job_id, progress=top)

    async def run_blocking(self, fn: Callable[..., Any], *fargs: Any) -> Any:
        """Run a blocking Python callable off the event loop (transcription, API)."""
        self.check_cancelled()
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(None, fn, *fargs)


class JobManager:
    def __init__(self) -> None:
        self._sem: asyncio.Semaphore | None = None
        self._procs: dict[int, asyncio.subprocess.Process] = {}
        self._tasks: dict[int, asyncio.Task] = {}
        self._cancel_requested: set[int] = set()

    def _semaphore(self) -> asyncio.Semaphore:
        if self._sem is None:
            self._sem = asyncio.Semaphore(config.MAX_CONCURRENT_JOBS)
        return self._sem

    def create_job(self, kind: str, params: dict[str, Any]) -> int:
        with Session(get_engine()) as s:
            job = RenderJob(kind=kind, params=params, status="pending", progress=0.0)
            s.add(job)
            s.commit()
            s.refresh(job)
            return int(job.id)

    def submit(
        self,
        kind: str,
        params: dict[str, Any],
        worker: Callable[[JobContext], Awaitable[str | None]],
    ) -> int:
        job_id = self.create_job(kind, params)
        task = asyncio.create_task(self._run(job_id, worker))
        self._tasks[job_id] = task
        return job_id

    async def _run(
        self,
        job_id: int,
        worker: Callable[[JobContext], Awaitable[str | None]],
    ) -> None:
        ctx = JobContext(self, job_id)
        try:
            async with self._semaphore():
                if job_id in self._cancel_requested:
                    raise JobCancelled()
                _update_job(job_id, status="running")
                output = await worker(ctx)
                _update_job(
                    job_id, status="done", progress=1.0, output_path=output, error=None
                )
        except JobCancelled:
            _update_job(job_id, status="cancelled")
        except asyncio.CancelledError:
            _update_job(job_id, status="cancelled")
            raise
        except Exception as e:  # noqa: BLE001
            _update_job(job_id, status="error", error=str(e)[-4000:])
        finally:
            self._cancel_requested.discard(job_id)
            self._tasks.pop(job_id, None)

    def cancel(self, job_id: int) -> bool:
        self._cancel_requested.add(job_id)
        proc = self._procs.get(job_id)
        if proc is not None and proc.returncode is None:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        task = self._tasks.get(job_id)
        if task is not None:
            task.cancel()
        return True

    def shutdown(self) -> None:
        """Kill every running ffmpeg process group on app shutdown."""
        for job_id, proc in list(self._procs.items()):
            if proc.returncode is None:
                with contextlib.suppress(ProcessLookupError, PermissionError):
                    os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
            self._cancel_requested.add(job_id)

    @staticmethod
    def reconcile_on_startup() -> None:
        """Mark jobs orphaned by a previous crash/reload as failed."""
        with Session(get_engine()) as s:
            stale = s.exec(
                select(RenderJob).where(RenderJob.status.in_(["running", "pending"]))
            ).all()
            for job in stale:
                job.status = "error"
                job.error = "Interrupted (server restarted)"
                s.add(job)
            s.commit()


manager = JobManager()
