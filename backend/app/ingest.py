"""Media ingest: probe, classify playability, register a MediaFile row.

Playability classes (PLAN decision 2):
  - "direct": mp4/mov + h264/hevc  -> browser plays the source as-is.
  - "remux":  mkv + h264/hevc      -> lossless remux to mp4 (fast, -c copy).
  - "proxy":  anything else (ProRes, exotic codecs) -> lazy 480p h264 proxy,
              generated on first open. Registered as "proxy-pending" until built.

Candidate review (workflow B) relies on the browser playing playback_path via
Range requests, so classification must guarantee a playable file.
"""

from __future__ import annotations

import shutil
import subprocess
import uuid
from pathlib import Path

from sqlmodel import Session

from . import config
from .ffmpeg import probe as probe_mod
from .models import MediaFile

# Codecs browsers decode natively on macOS (Safari + Chrome via VideoToolbox).
BROWSER_VIDEO_CODECS = {"h264", "hevc", "vp9", "av1"}
# Containers a browser will open directly.
BROWSER_CONTAINERS = {"mov", "mp4", "m4v", "3gp", "webm"}


def _container_family(path: Path, probed_container: str) -> str:
    ext = path.suffix.lower().lstrip(".")
    # ffprobe reports "mov" for the mov/mp4/m4a family; trust the extension for intent.
    if ext in ("mp4", "m4v", "mov", "webm", "mkv"):
        return ext
    return probed_container or ext


def classify(path: Path, pr: probe_mod.ProbeResult) -> str:
    fam = _container_family(path, pr.container)
    codec = pr.video_codec.lower()

    if codec in BROWSER_VIDEO_CODECS and fam in ("mp4", "m4v", "mov", "webm"):
        return "direct"
    if codec in BROWSER_VIDEO_CODECS and fam == "mkv":
        return "remux"
    return "proxy"


def _remux_to_mp4(src: Path, dst: Path) -> None:
    """Lossless container change (no re-encode). Seconds, not minutes."""
    cmd = [
        config.FFMPEG,
        "-v",
        "error",
        "-y",
        "-i",
        str(src),
        "-c",
        "copy",
        "-movflags",
        "+faststart",
        str(dst),
    ]
    subprocess.run(cmd, check=True, capture_output=True)


def build_proxy(src: Path, dst: Path) -> None:
    """480p h264 proxy for browser playback of otherwise-unplayable sources.

    Called lazily as a job (see routers/media.py). Re-encodes; slow-ish but only
    happens once per problematic file.
    """
    cmd = [
        config.FFMPEG,
        "-v",
        "error",
        "-y",
        "-i",
        str(src),
        "-vf",
        "scale=-2:480",
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        "26",
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-movflags",
        "+faststart",
        str(dst),
    ]
    subprocess.run(cmd, check=True, capture_output=True)


def register(
    session: Session,
    src_path: Path,
    original_name: str,
    *,
    copy_into_sources: bool,
) -> MediaFile:
    """Probe + classify + persist a MediaFile.

    copy_into_sources=True for uploads (bytes already landed somewhere temporary
    or we want our own copy); False for register-in-place of an existing path.
    """
    src_path = src_path.resolve()
    if not src_path.exists():
        raise FileNotFoundError(src_path)

    pr = probe_mod.probe(src_path)

    if copy_into_sources:
        stem = uuid.uuid4().hex[:12]
        kept = config.SOURCES_DIR / f"{stem}{src_path.suffix.lower()}"
        shutil.copy2(src_path, kept)
        source_path = kept
    else:
        source_path = src_path

    playability = classify(source_path, pr)

    if playability == "direct":
        playback_path = source_path
    elif playability == "remux":
        stem = uuid.uuid4().hex[:12]
        remuxed = config.REMUXED_DIR / f"{stem}.mp4"
        _remux_to_mp4(source_path, remuxed)
        playback_path = remuxed
    else:  # proxy — defer the expensive encode; mark pending.
        playability = "proxy-pending"
        playback_path = source_path  # provisional; won't play, UI shows "preparing"

    media = MediaFile(
        original_name=original_name,
        source_path=str(source_path),
        playback_path=str(playback_path),
        playability=playability,
        duration=pr.duration,
        width=pr.width,
        height=pr.height,
        fps=pr.fps,
        video_codec=pr.video_codec,
        audio_codec=pr.audio_codec,
        container=pr.container,
        has_audio=pr.has_audio,
    )
    session.add(media)
    session.commit()
    session.refresh(media)
    return media
