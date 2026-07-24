"""Render a text watermark to a transparent PNG (cached).

The homebrew ffmpeg build here has no drawtext filter (no libfreetype), so text
watermarks are rendered with Pillow into an RGBA PNG and composited via ffmpeg's
`overlay` filter, which is always available. Positioning is done in the overlay
expression (see graph.py), so this module only needs to produce the label image.
"""

from __future__ import annotations

import hashlib
import json
import os
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFont

from .. import config

_FONT_CANDIDATES = [
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/Library/Fonts/Arial.ttf",
]

_WM_DIR = config.CACHE_DIR / "watermarks"


@lru_cache(maxsize=1)
def _default_fontfile() -> str | None:
    for f in _FONT_CANDIDATES:
        if os.path.exists(f):
            return f
    return None


def _rgba(color: str, opacity: float) -> tuple[int, int, int, int]:
    r, g, b = ImageColor.getrgb(color)[:3]
    return (r, g, b, max(0, min(255, int(round(opacity * 255)))))


def render_watermark_png(wm: dict, out_h: int) -> Path | None:
    """Render the watermark label. Returns the PNG path, or None if no text."""
    text = wm.get("text")
    if not text:
        return None

    fontfile = wm.get("fontfile") or _default_fontfile()
    frac = float(wm.get("fontsize_frac", 0.045))
    fontsize = max(12, int(round(out_h * frac)))
    color = wm.get("color", "white")
    opacity = float(wm.get("opacity", 0.9))
    box = bool(wm.get("box", True))
    boxcolor = wm.get("boxcolor", "black")
    boxopacity = float(wm.get("boxopacity", 0.35))
    pad = int(wm.get("boxborderw", max(6, int(fontsize * 0.35)))) if box else 0
    shadow = bool(wm.get("shadow", True))

    _WM_DIR.mkdir(parents=True, exist_ok=True)
    key = json.dumps(
        {
            "text": text,
            "font": fontfile,
            "size": fontsize,
            "color": color,
            "opacity": opacity,
            "box": box,
            "boxcolor": boxcolor,
            "boxopacity": boxopacity,
            "pad": pad,
            "shadow": shadow,
        },
        sort_keys=True,
    )
    out = _WM_DIR / f"{hashlib.sha1(key.encode()).hexdigest()[:16]}.png"
    if out.exists():
        return out

    try:
        font = ImageFont.truetype(fontfile, fontsize) if fontfile else ImageFont.load_default()
    except OSError:
        font = ImageFont.load_default()

    # Measure text.
    tmp = Image.new("RGBA", (4, 4))
    d = ImageDraw.Draw(tmp)
    bbox = d.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    shadow_off = 2 if shadow else 0

    W = tw + 2 * pad + shadow_off
    H = th + 2 * pad + shadow_off
    img = Image.new("RGBA", (max(1, W), max(1, H)), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    if box:
        draw.rectangle([0, 0, tw + 2 * pad, th + 2 * pad], fill=_rgba(boxcolor, boxopacity))

    tx, ty = pad - bbox[0], pad - bbox[1]
    if shadow:
        draw.text((tx + shadow_off, ty + shadow_off), text, font=font, fill=_rgba("black", 0.5))
    draw.text((tx, ty), text, font=font, fill=_rgba(color, opacity))

    img.save(out)
    return out
