"""Central configuration and path management for edidom.

All generated media/data lives under ``data/`` at the repo root, deliberately
OUTSIDE the backend source tree so it never triggers uvicorn's --reload watcher.
"""

from __future__ import annotations

import os
from pathlib import Path

# backend/app/config.py -> repo root is three parents up.
REPO_ROOT = Path(__file__).resolve().parents[2]

DATA_DIR = Path(os.environ.get("EDIDOM_DATA_DIR", REPO_ROOT / "data"))

# Source / playback media
MEDIA_DIR = DATA_DIR / "media"
SOURCES_DIR = MEDIA_DIR / "sources"
REMUXED_DIR = MEDIA_DIR / "remuxed"
PROXIES_DIR = MEDIA_DIR / "proxies"

# Caches (cheap, regenerable artifacts)
CACHE_DIR = DATA_DIR / "cache"
STILLS_DIR = CACHE_DIR / "stills"
FILMSTRIPS_DIR = CACHE_DIR / "filmstrips"
TRANSCRIPTS_DIR = CACHE_DIR / "transcripts"

# Renders (expensive outputs)
RENDERS_DIR = DATA_DIR / "renders"
PREVIEWS_DIR = RENDERS_DIR / "previews"
FINALS_DIR = RENDERS_DIR / "finals"

DB_PATH = DATA_DIR / "edidom.db"

# Registry directories (data-driven layouts/styles/presets), inside source tree.
BACKEND_DIR = Path(__file__).resolve().parents[1]
LAYOUTS_DIR = BACKEND_DIR / "layouts"
STYLES_DIR = BACKEND_DIR / "styles"
PRESETS_DIR = BACKEND_DIR / "presets"

# External tools
FFMPEG = os.environ.get("EDIDOM_FFMPEG", "ffmpeg")
FFPROBE = os.environ.get("EDIDOM_FFPROBE", "ffprobe")

# Anthropic
ANTHROPIC_API_KEY = os.environ.get("ANTHROPIC_API_KEY")
DETECTION_MODEL = os.environ.get("EDIDOM_DETECTION_MODEL", "claude-opus-4-8")
# Adaptive thinking is always on; effort caps thinking spend so the candidate
# JSON isn't truncated by max_tokens on a long transcript.
DETECTION_EFFORT = os.environ.get("EDIDOM_DETECTION_EFFORT", "medium")

# Whisper
WHISPER_MODEL = os.environ.get(
    "EDIDOM_WHISPER_MODEL", "mlx-community/whisper-large-v3-turbo"
)

# Job concurrency (ffmpeg saturates cores itself; keep this small).
MAX_CONCURRENT_JOBS = int(os.environ.get("EDIDOM_MAX_JOBS", "2"))

ALL_DIRS = [
    SOURCES_DIR,
    REMUXED_DIR,
    PROXIES_DIR,
    STILLS_DIR,
    FILMSTRIPS_DIR,
    TRANSCRIPTS_DIR,
    PREVIEWS_DIR,
    FINALS_DIR,
]


def ensure_dirs() -> None:
    """Create all data directories if they don't exist."""
    for d in ALL_DIRS:
        d.mkdir(parents=True, exist_ok=True)
