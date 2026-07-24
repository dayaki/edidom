"""Media ingest, listing, file serving (HTTP Range), filmstrip, lazy proxy."""

from __future__ import annotations

import uuid
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel
from sqlmodel import Session, select

from .. import config, ingest
from ..db import get_session
from ..ffmpeg import filmstrip as filmstrip_mod
from ..jobs.manager import JobContext, manager
from ..models import MediaFile

router = APIRouter(prefix="/api/media", tags=["media"])

_MEDIA_MIME = {
    ".mp4": "video/mp4",
    ".m4v": "video/mp4",
    ".mov": "video/quicktime",
    ".webm": "video/webm",
    ".mkv": "video/x-matroska",
}


class RegisterRequest(BaseModel):
    path: str


def _serialize(m: MediaFile) -> dict:
    return {
        "id": m.id,
        "original_name": m.original_name,
        "playability": m.playability,
        "duration": m.duration,
        "width": m.width,
        "height": m.height,
        "fps": m.fps,
        "video_codec": m.video_codec,
        "audio_codec": m.audio_codec,
        "container": m.container,
        "has_audio": m.has_audio,
        "created_at": m.created_at.isoformat(),
    }


@router.get("")
def list_media(session: Session = Depends(get_session)) -> list[dict]:
    rows = session.exec(select(MediaFile).order_by(MediaFile.created_at.desc())).all()
    return [_serialize(m) for m in rows]


@router.post("/register")
def register(req: RegisterRequest, session: Session = Depends(get_session)) -> dict:
    src = Path(req.path).expanduser()
    if not src.exists():
        raise HTTPException(404, f"File not found: {src}")
    try:
        media = ingest.register(session, src, src.name, copy_into_sources=False)
    except Exception as e:  # noqa: BLE001
        raise HTTPException(400, f"Ingest failed: {e}") from e
    return _serialize(media)


@router.post("/upload")
async def upload(
    file: UploadFile, session: Session = Depends(get_session)
) -> dict:
    suffix = Path(file.filename or "upload").suffix.lower() or ".bin"
    tmp = config.SOURCES_DIR / f"upload_{uuid.uuid4().hex[:12]}{suffix}"
    with open(tmp, "wb") as f:
        while chunk := await file.read(1 << 20):
            f.write(chunk)
    try:
        media = ingest.register(
            session, tmp, file.filename or tmp.name, copy_into_sources=False
        )
    except Exception as e:  # noqa: BLE001
        tmp.unlink(missing_ok=True)
        raise HTTPException(400, f"Ingest failed: {e}") from e
    return _serialize(media)


@router.get("/{media_id}")
def get_media(media_id: int, session: Session = Depends(get_session)) -> dict:
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    return _serialize(m)


@router.get("/{media_id}/file")
def serve_file(media_id: int, session: Session = Depends(get_session)):
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    path = Path(m.playback_path)
    if not path.exists():
        raise HTTPException(404, "Playback file missing")
    mime = _MEDIA_MIME.get(path.suffix.lower(), "video/mp4")
    # Starlette FileResponse supports HTTP Range out of the box (>=0.39).
    return FileResponse(str(path), media_type=mime)


@router.get("/{media_id}/filmstrip")
def filmstrip(
    media_id: int, n: int = 40, session: Session = Depends(get_session)
):
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    try:
        out = filmstrip_mod.render_filmstrip(m, n=n)
    except Exception as e:  # noqa: BLE001
        raise HTTPException(500, f"Filmstrip failed: {e}") from e
    return FileResponse(str(out), media_type="image/jpeg")


@router.post("/{media_id}/proxy")
async def build_proxy(media_id: int, session: Session = Depends(get_session)) -> dict:
    """Kick off a lazy 480p proxy render for a proxy-pending source."""
    m = session.get(MediaFile, media_id)
    if not m:
        raise HTTPException(404, "Media not found")
    if m.playability not in ("proxy-pending", "proxy"):
        return {"job_id": None, "playability": m.playability}

    src = m.source_path
    dst = config.PROXIES_DIR / f"{uuid.uuid4().hex[:12]}.mp4"

    def _run() -> None:
        ingest.build_proxy(Path(src), dst)

    async def worker(ctx: JobContext) -> str:
        await ctx.run_blocking(_run)
        with Session(manager_engine()) as s:  # type: ignore[name-defined]
            mm = s.get(MediaFile, media_id)
            if mm:
                mm.playback_path = str(dst)
                mm.playability = "proxy"
                s.add(mm)
                s.commit()
        return str(dst)

    job_id = manager.submit("proxy", {"media_id": media_id}, worker)
    return {"job_id": job_id}


def manager_engine():  # small indirection so the worker gets a fresh engine/session
    from ..db import get_engine

    return get_engine()
