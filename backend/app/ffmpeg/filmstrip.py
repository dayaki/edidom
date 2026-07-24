"""Filmstrip thumbnails for the trim bar: N evenly-spaced frames tiled into one
horizontal image. Cheap, cached per (media, n).

Each frame is grabbed with a fast *input* seek (``-ss`` before ``-i``), so cost
is O(N) quick seeks rather than a full decode of the whole file. Extractions run
concurrently and are tiled with Pillow. (The old approach, ``fps=N/duration``
over the whole input, decoded every frame of the source — ~47s on a 58-min file.)
"""

from __future__ import annotations

import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image

from .. import config
from ..models import MediaFile

THUMB_H = 90
_MAX_WORKERS = 6


def filmstrip_path(media_id: int, n: int) -> Path:
    return config.FILMSTRIPS_DIR / f"{media_id}_{n}.jpg"


def _grab_frame(src: str, t: float, dst: Path) -> Path | None:
    """Extract a single frame at time ``t`` via fast input seek. None on failure."""
    cmd = [
        config.FFMPEG,
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-ss",
        f"{t:.3f}",
        "-i",
        src,
        "-frames:v",
        "1",
        "-vf",
        f"scale=-1:{THUMB_H}",
        "-q:v",
        "4",
        str(dst),
    ]
    try:
        subprocess.run(cmd, check=True, capture_output=True)
    except subprocess.CalledProcessError:
        return None
    return dst if dst.exists() else None


def render_filmstrip(media: MediaFile, n: int = 40) -> Path:
    out = filmstrip_path(media.id, n)
    if out.exists():
        return out

    n = max(1, n)
    duration = max(0.1, media.duration)
    # Sample the center of each of N equal slices; clamp off the very last frame.
    last = max(0.0, duration - 0.05)
    times = [min(last, (i + 0.5) / n * duration) for i in range(n)]

    with tempfile.TemporaryDirectory(dir=str(config.FILMSTRIPS_DIR)) as tmp:
        tmp_dir = Path(tmp)
        with ThreadPoolExecutor(max_workers=_MAX_WORKERS) as pool:
            frames = list(
                pool.map(
                    lambda it: _grab_frame(
                        media.playback_path, it[1], tmp_dir / f"f_{it[0]:04d}.jpg"
                    ),
                    enumerate(times),
                )
            )

        opened = [Image.open(f).convert("RGB") if f is not None else None for f in frames]
        present = [im for im in opened if im is not None]
        if not present:
            raise RuntimeError("filmstrip: no frames could be extracted")

        tile_w = present[0].width
        strip = Image.new("RGB", (tile_w * n, THUMB_H), (0, 0, 0))
        # Each frame keeps its time-slot column; missing frames stay black.
        for col, im in enumerate(opened):
            if im is None:
                continue
            if im.width != tile_w or im.height != THUMB_H:
                im = im.resize((tile_w, THUMB_H))
            strip.paste(im, (col * tile_w, 0))

        # Write atomically so a concurrent reader never sees a half-written strip.
        tmp_out = tmp_dir / "strip.jpg"
        strip.save(tmp_out, quality=80)
        tmp_out.replace(out)

    return out
