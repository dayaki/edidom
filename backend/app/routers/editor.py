"""Layout/style registries, still-combo previews, and clip renders (workflow A)."""

from __future__ import annotations

import uuid
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel
from sqlmodel import Session

from .. import config
from ..db import get_session
from ..ffmpeg import graph as graph_mod
from ..ffmpeg import render as render_mod
from ..ffmpeg import stills as stills_mod
from ..jobs.manager import JobContext, manager
from ..models import MediaFile

router = APIRouter(prefix="/api", tags=["editor"])


@router.get("/layouts")
def list_layouts() -> list[dict]:
    return [
        {"id": l.id, "name": l.name, "description": l.description.strip()}
        for l in graph_mod.load_layouts().values()
    ]


@router.get("/styles")
def list_styles() -> list[dict]:
    return [
        {"id": s.id, "name": s.name, "description": s.description.strip()}
        for s in graph_mod.load_styles().values()
    ]


@router.get("/media/{media_id}/still")
def still(
    media_id: int,
    t: float = Query(...),
    layout: str = Query(...),
    style: str = Query(...),
    session: Session = Depends(get_session),
):
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    try:
        out = stills_mod.render_still(m, t, layout, style)
    except KeyError as e:
        raise HTTPException(400, str(e)) from e
    except Exception as e:  # noqa: BLE001
        raise HTTPException(500, f"Still render failed: {e}") from e
    return FileResponse(str(out), media_type="image/jpeg")


class RenderRequest(BaseModel):
    media_id: int
    start: float
    end: float
    layout: str
    style: str
    quality: str = "preview"  # preview | final


@router.post("/renders")
async def create_render(
    req: RenderRequest, session: Session = Depends(get_session)
) -> dict:
    m = session.get(MediaFile, req.media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    if req.quality not in ("preview", "final"):
        raise HTTPException(400, "quality must be 'preview' or 'final'")
    if req.end <= req.start:
        raise HTTPException(400, "end must be greater than start")

    out_dir = config.PREVIEWS_DIR if req.quality == "preview" else config.FINALS_DIR
    out_path = str(out_dir / f"{uuid.uuid4().hex[:12]}.mp4")

    try:
        args, dims = render_mod.build_clip_args(
            m, req.start, req.end, req.layout, req.style, req.quality, out_path
        )
    except KeyError as e:
        raise HTTPException(400, str(e)) from e

    duration = req.end - req.start

    async def worker(ctx: JobContext) -> str:
        await ctx.run_ffmpeg(args, total_duration=duration)
        return out_path

    job_id = manager.submit(
        req.quality,
        {
            "media_id": req.media_id,
            "start": req.start,
            "end": req.end,
            "layout": req.layout,
            "style": req.style,
            "width": dims[0],
            "height": dims[1],
        },
        worker,
    )
    return {"job_id": job_id, "width": dims[0], "height": dims[1]}


@router.get("/renders/{job_id}/file")
def serve_render(job_id: int, session: Session = Depends(get_session)):
    from ..models import RenderJob

    job = session.get(RenderJob, job_id)
    if not job or not job.output_path:
        raise HTTPException(404, "Render not ready")
    path = Path(job.output_path)
    if not path.exists():
        raise HTTPException(404, "Render file missing")
    return FileResponse(str(path), media_type="video/mp4")
