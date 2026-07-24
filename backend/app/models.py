"""SQLModel table definitions.

Media bytes never live in the DB — only metadata and paths. JSON-shaped columns
(segments, params, ordered ids) are stored as TEXT via a small JSON helper.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Optional

from sqlalchemy import Column, Text
from sqlmodel import Field, SQLModel

from .jsontype import JSONText


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


# --- Media -----------------------------------------------------------------


class MediaFile(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(default_factory=_utcnow)

    original_name: str
    # Absolute path of the canonical source we keep (may be a copy in sources/).
    source_path: str
    # Path browsers should actually load: source, remuxed mp4, or proxy mp4.
    playback_path: str

    # Playability classification: "direct" | "remux" | "proxy" | "proxy-pending"
    playability: str = "direct"

    # ffprobe-derived, display-matrix-aware (rotation applied).
    duration: float = 0.0
    width: int = 0
    height: int = 0
    fps: float = 0.0
    video_codec: str = ""
    audio_codec: str = ""
    container: str = ""
    has_audio: bool = True


# --- Transcription ---------------------------------------------------------


class Transcript(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(default_factory=_utcnow)

    media_id: int = Field(foreign_key="mediafile.id", index=True)
    model: str
    status: str = "pending"  # pending | running | done | error
    error: Optional[str] = None
    # [{idx, start, end, text}, ...]
    segments: list[dict[str, Any]] = Field(default=[], sa_column=Column(JSONText))


# --- Detection -------------------------------------------------------------


class DetectionRun(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(default_factory=_utcnow)

    media_id: int = Field(foreign_key="mediafile.id", index=True)
    preset_id: str
    model: str = ""
    status: str = "pending"  # pending | running | done | error
    error: Optional[str] = None
    raw_response: Optional[str] = Field(default=None, sa_column=Column(Text))


class Candidate(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)

    run_id: int = Field(foreign_key="detectionrun.id", index=True)
    # Times in seconds (mapped from segment indices, then user-nudgeable).
    start: float
    end: float
    score: float = 0.0
    title: str = ""
    reason: str = ""
    status: str = "pending"  # pending | accepted | rejected
    order_index: int = 0


# --- Jobs & renders --------------------------------------------------------


class RenderJob(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(default_factory=_utcnow)

    # still | filmstrip | preview | final | proxy | compile-clip | concat | compile
    kind: str
    status: str = "pending"  # pending | running | done | error | cancelled
    progress: float = 0.0  # 0..1
    params: dict[str, Any] = Field(default={}, sa_column=Column(JSONText))
    output_path: Optional[str] = None
    error: Optional[str] = None


class Compilation(SQLModel, table=True):
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(default_factory=_utcnow)

    run_id: int = Field(foreign_key="detectionrun.id", index=True)
    layout_id: str
    style_id: str
    quality: str = "preview"  # preview | final
    ordered_candidate_ids: list[int] = Field(default=[], sa_column=Column(JSONText))
    status: str = "pending"
    job_id: Optional[int] = None
    output_path: Optional[str] = None
