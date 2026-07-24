"""Workflow B: transcription, detection, candidate review, and compilation."""

from __future__ import annotations

import uuid
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlmodel import Session, select

from .. import config, detect, transcribe
from ..db import get_engine, get_session
from ..ffmpeg import graph as graph_mod
from ..ffmpeg import render as render_mod
from ..jobs.manager import JobContext, manager
from ..models import Candidate, Compilation, DetectionRun, MediaFile, Transcript

router = APIRouter(prefix="/api", tags=["highlights"])


# --- Presets ---------------------------------------------------------------


@router.get("/presets")
def list_presets() -> list[dict]:
    return [
        {
            "id": p.id,
            "name": p.name,
            "description": p.description.strip(),
            "min_seconds": p.min_seconds,
            "max_seconds": p.max_seconds,
        }
        for p in detect.load_presets().values()
    ]


# --- Transcription ---------------------------------------------------------


@router.post("/media/{media_id}/transcribe")
async def start_transcribe(
    media_id: int, session: Session = Depends(get_session)
) -> dict:
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")

    model = config.WHISPER_MODEL
    existing = session.exec(
        select(Transcript).where(
            Transcript.media_id == media_id, Transcript.model == model
        )
    ).first()
    if existing and existing.status == "done":
        return {"job_id": None, "transcript_id": existing.id, "status": "done"}

    tr = existing or Transcript(media_id=media_id, model=model, status="pending")
    tr.status = "running"
    session.add(tr)
    session.commit()
    session.refresh(tr)
    tr_id = tr.id
    src = m.source_path

    def _run() -> list[dict]:
        return transcribe.transcribe(src, media_id, model)

    async def worker(ctx: JobContext) -> None:
        ctx.set_progress(0.05)
        segments = await ctx.run_blocking(_run)
        with Session(get_engine()) as s:
            row = s.get(Transcript, tr_id)
            if row:
                row.segments = segments
                row.status = "done"
                s.add(row)
                s.commit()
        return None

    job_id = manager.submit("transcribe", {"media_id": media_id}, worker)
    return {"job_id": job_id, "transcript_id": tr_id, "status": "running"}


@router.get("/media/{media_id}/transcript")
def get_transcript(media_id: int, session: Session = Depends(get_session)) -> dict:
    tr = session.exec(
        select(Transcript)
        .where(Transcript.media_id == media_id)
        .order_by(Transcript.created_at.desc())
    ).first()
    if not tr:
        raise HTTPException(404, "No transcript")
    return {
        "id": tr.id,
        "status": tr.status,
        "model": tr.model,
        "segments": tr.segments if tr.status == "done" else [],
        "error": tr.error,
    }


# --- Detection -------------------------------------------------------------


class DetectRequest(BaseModel):
    preset: str


@router.post("/media/{media_id}/detect")
async def start_detect(
    media_id: int, req: DetectRequest, session: Session = Depends(get_session)
) -> dict:
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    try:
        preset = detect.get_preset(req.preset)
    except KeyError as e:
        raise HTTPException(400, str(e)) from e

    tr = session.exec(
        select(Transcript).where(
            Transcript.media_id == media_id, Transcript.status == "done"
        )
    ).first()
    if not tr:
        raise HTTPException(400, "Transcribe the media before running detection")

    if not config.ANTHROPIC_API_KEY:
        raise HTTPException(
            400, "ANTHROPIC_API_KEY is not set — required for detection"
        )

    run = DetectionRun(
        media_id=media_id,
        preset_id=preset.id,
        model=config.DETECTION_MODEL,
        status="running",
    )
    session.add(run)
    session.commit()
    session.refresh(run)
    run_id = run.id
    segments = list(tr.segments)
    duration = m.duration

    def _run() -> detect.DetectionResult:
        return detect.detect(preset, segments, duration)

    async def worker(ctx: JobContext) -> None:
        ctx.set_progress(0.1)
        try:
            result = await ctx.run_blocking(_run)
        except Exception as e:  # noqa: BLE001
            with Session(get_engine()) as s:
                r = s.get(DetectionRun, run_id)
                if r:
                    r.status = "error"
                    r.error = str(e)[:2000]
                    s.add(r)
                    s.commit()
            raise
        with Session(get_engine()) as s:
            r = s.get(DetectionRun, run_id)
            if r:
                r.status = "done"
                r.raw_response = result.raw_response
                s.add(r)
            for i, c in enumerate(result.candidates):
                s.add(
                    Candidate(
                        run_id=run_id,
                        start=c["start"],
                        end=c["end"],
                        score=c["score"],
                        title=c["title"],
                        reason=c["reason"],
                        status="pending",
                        order_index=i,
                    )
                )
            s.commit()
        return None

    job_id = manager.submit("detect", {"media_id": media_id, "run_id": run_id}, worker)
    return {"job_id": job_id, "run_id": run_id}


@router.get("/runs/{run_id}")
def get_run(run_id: int, session: Session = Depends(get_session)) -> dict:
    run = session.get(DetectionRun, run_id)
    if not run:
        raise HTTPException(404, "Run not found")
    return {
        "id": run.id,
        "media_id": run.media_id,
        "preset_id": run.preset_id,
        "status": run.status,
        "error": run.error,
    }


def _serialize_candidate(c: Candidate) -> dict:
    return {
        "id": c.id,
        "run_id": c.run_id,
        "start": c.start,
        "end": c.end,
        "score": c.score,
        "title": c.title,
        "reason": c.reason,
        "status": c.status,
        "order_index": c.order_index,
    }


@router.get("/runs/{run_id}/candidates")
def list_candidates(run_id: int, session: Session = Depends(get_session)) -> list[dict]:
    rows = session.exec(
        select(Candidate)
        .where(Candidate.run_id == run_id)
        .order_by(Candidate.order_index, Candidate.id)
    ).all()
    return [_serialize_candidate(c) for c in rows]


class CandidatePatch(BaseModel):
    status: str | None = None
    start: float | None = None
    end: float | None = None
    order_index: int | None = None


@router.patch("/candidates/{candidate_id}")
def patch_candidate(
    candidate_id: int,
    patch: CandidatePatch,
    session: Session = Depends(get_session),
) -> dict:
    c = session.get(Candidate, candidate_id)
    if not c:
        raise HTTPException(404, "Candidate not found")
    if patch.status is not None:
        if patch.status not in ("pending", "accepted", "rejected"):
            raise HTTPException(400, "invalid status")
        c.status = patch.status
    if patch.start is not None:
        c.start = max(0.0, patch.start)
    if patch.end is not None:
        c.end = patch.end
    if patch.order_index is not None:
        c.order_index = patch.order_index
    if c.end <= c.start:
        raise HTTPException(400, "end must be greater than start")
    session.add(c)
    session.commit()
    session.refresh(c)
    return _serialize_candidate(c)


# --- Compilation -----------------------------------------------------------


class CompileRequest(BaseModel):
    run_id: int
    layout: str
    style: str
    quality: str = "final"  # preview | final


@router.post("/compilations")
async def create_compilation(
    req: CompileRequest, session: Session = Depends(get_session)
) -> dict:
    run = session.get(DetectionRun, req.run_id)
    if not run:
        raise HTTPException(404, "Run not found")
    m = session.get(MediaFile, run.media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    try:
        layout = graph_mod.get_layout(req.layout)
        graph_mod.get_style(req.style)
    except KeyError as e:
        raise HTTPException(400, str(e)) from e

    accepted = session.exec(
        select(Candidate)
        .where(Candidate.run_id == req.run_id, Candidate.status == "accepted")
        .order_by(Candidate.order_index, Candidate.id)
    ).all()
    if not accepted:
        raise HTTPException(400, "No accepted candidates to compile")

    out_w, out_h = render_mod.dims_for(layout, m, req.quality)

    work = config.RENDERS_DIR / "compile" / uuid.uuid4().hex[:12]
    work.mkdir(parents=True, exist_ok=True)
    final_dir = config.FINALS_DIR if req.quality == "final" else config.PREVIEWS_DIR
    final_out = str(final_dir / f"compile_{uuid.uuid4().hex[:12]}.mp4")
    list_file = str(work / "list.txt")

    clips: list[tuple[list[str], float, str]] = []
    for i, c in enumerate(accepted):
        clip_out = str(work / f"clip_{i:03d}.mp4")
        args = render_mod.build_normalized_clip_args(
            m, c.start, c.end, req.layout, req.style, out_w, out_h, clip_out
        )
        clips.append((args, c.end - c.start, clip_out))

    concat_args = render_mod.build_concat_args(list_file, final_out, req.quality)

    comp = Compilation(
        run_id=req.run_id,
        layout_id=req.layout,
        style_id=req.style,
        quality=req.quality,
        ordered_candidate_ids=[c.id for c in accepted],
        status="running",
        output_path=None,
    )
    session.add(comp)
    session.commit()
    session.refresh(comp)
    comp_id = comp.id

    async def worker(ctx: JobContext) -> str:
        n = len(clips)
        # Render each normalized intermediate; last 10% for concat.
        for i, (args, dur, _out) in enumerate(clips):
            lo = 0.9 * i / n
            hi = 0.9 * (i + 1) / n
            await ctx.run_ffmpeg(args, total_duration=dur, progress_range=(lo, hi))
        # Write concat list only after every clip succeeded.
        with open(list_file, "w") as f:
            for _args, _dur, out in clips:
                f.write(f"file '{out}'\n")
        await ctx.run_ffmpeg(concat_args, progress_range=(0.9, 1.0))
        with Session(get_engine()) as s:
            cc = s.get(Compilation, comp_id)
            if cc:
                cc.status = "done"
                cc.output_path = final_out
                s.add(cc)
                s.commit()
        return final_out

    job_id = manager.submit(
        "compile", {"run_id": req.run_id, "compilation_id": comp_id}, worker
    )

    comp.job_id = job_id
    session.add(comp)
    session.commit()

    return {"job_id": job_id, "compilation_id": comp_id, "clips": len(accepted)}


@router.get("/compilations/{compilation_id}")
def get_compilation(
    compilation_id: int, session: Session = Depends(get_session)
) -> dict:
    cc = session.get(Compilation, compilation_id)
    if not cc:
        raise HTTPException(404, "Compilation not found")
    return {
        "id": cc.id,
        "run_id": cc.run_id,
        "layout_id": cc.layout_id,
        "style_id": cc.style_id,
        "quality": cc.quality,
        "status": cc.status,
        "job_id": cc.job_id,
        "output_path": cc.output_path,
    }
