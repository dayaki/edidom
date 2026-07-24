"""Job polling and cancellation."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlmodel import Session

from ..db import get_session
from ..jobs.manager import manager
from ..models import RenderJob

router = APIRouter(prefix="/api/jobs", tags=["jobs"])


def _serialize(job: RenderJob) -> dict:
    return {
        "id": job.id,
        "kind": job.kind,
        "status": job.status,
        "progress": round(job.progress, 4),
        "output_path": job.output_path,
        "error": job.error,
        "params": job.params,
        "created_at": job.created_at.isoformat(),
    }


@router.get("/{job_id}")
def get_job(job_id: int, session: Session = Depends(get_session)) -> dict:
    job = session.get(RenderJob, job_id)
    if not job:
        raise HTTPException(404, "Job not found")
    return _serialize(job)


@router.post("/{job_id}/cancel")
def cancel_job(job_id: int, session: Session = Depends(get_session)) -> dict:
    job = session.get(RenderJob, job_id)
    if not job:
        raise HTTPException(404, "Job not found")
    manager.cancel(job_id)
    return {"ok": True}
