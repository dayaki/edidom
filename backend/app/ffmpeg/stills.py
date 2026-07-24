"""Still-frame combo previews (PLAN decision 12).

Extract one frame at a given time and apply the exact layout+style graph to it.
Because it reuses graph.build_video_filtergraph, the still is pixel-faithful to
the eventual video render. Cached by (media, t, layout, style)."""

from __future__ import annotations

import hashlib
import subprocess
from pathlib import Path

from .. import config
from ..models import MediaFile
from . import graph as graph_mod
from . import render as render_mod


def still_cache_path(media_id: int, t: float, layout_id: str, style_id: str) -> Path:
    key = f"{media_id}:{t:.3f}:{layout_id}:{style_id}"
    h = hashlib.sha1(key.encode()).hexdigest()[:16]
    return config.STILLS_DIR / f"{h}.jpg"


def render_still(
    media: MediaFile, t: float, layout_id: str, style_id: str
) -> Path:
    """Synchronously render (or return cached) a still. Fast (<1s), so no job."""
    out = still_cache_path(media.id, t, layout_id, style_id)
    if out.exists():
        return out

    layout = graph_mod.get_layout(layout_id)
    style = graph_mod.get_style(style_id)
    out_w, out_h = render_mod.dims_for(layout, media, "still")
    built = graph_mod.build_video_filtergraph(layout, style, out_w, out_h)

    t = max(0.0, min(t, max(0.0, media.duration - 0.05)))
    cmd = [
        config.FFMPEG,
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-ss",
        f"{t:.3f}",
        "-i",
        media.playback_path,
    ]
    if built.watermark_png:
        cmd += ["-i", built.watermark_png]  # input 1 (matches wm_input_label)
    cmd += [
        "-frames:v",
        "1",
        "-filter_complex",
        built.filter_complex,
        "-map",
        f"[{built.out_label}]",
        "-q:v",
        "3",
        str(out),
    ]
    subprocess.run(cmd, check=True, capture_output=True)
    return out
