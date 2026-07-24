"""ffprobe wrappers.

The important subtlety (PLAN decision 2): iPhone .mov files carry a rotation
display matrix. The *coded* width/height are landscape even when the video
displays portrait. We must report *display* dimensions or 9:16 detection inverts.
ffmpeg 8.x exposes side_data_list with a rotation entry; we apply it here.
"""

from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass
from pathlib import Path

from .. import config


@dataclass
class ProbeResult:
    duration: float
    width: int  # display width (rotation applied)
    height: int  # display height (rotation applied)
    fps: float
    video_codec: str
    audio_codec: str
    container: str
    has_audio: bool


def _parse_fps(rate: str) -> float:
    if not rate or rate in ("0/0",):
        return 0.0
    if "/" in rate:
        num, den = rate.split("/")
        den_f = float(den)
        return float(num) / den_f if den_f else 0.0
    return float(rate)


def _rotation_from_stream(stream: dict) -> int:
    """Return net rotation in degrees (0/90/180/270), normalized to [0,360)."""
    rot = 0
    # Newer ffmpeg: side_data_list with rotation (often negative, e.g. -90).
    for sd in stream.get("side_data_list", []) or []:
        if "rotation" in sd:
            try:
                rot = int(round(float(sd["rotation"])))
            except (TypeError, ValueError):
                rot = 0
    # Older/fallback: tags.rotate
    if rot == 0:
        tag = (stream.get("tags") or {}).get("rotate")
        if tag is not None:
            try:
                rot = int(round(float(tag)))
            except (TypeError, ValueError):
                rot = 0
    return rot % 360


def probe(path: str | Path) -> ProbeResult:
    path = str(path)
    cmd = [
        config.FFPROBE,
        "-v",
        "error",
        "-show_format",
        "-show_streams",
        "-of",
        "json",
        path,
    ]
    out = subprocess.run(cmd, capture_output=True, text=True, check=True)
    data = json.loads(out.stdout)

    fmt = data.get("format", {})
    streams = data.get("streams", [])
    vstream = next((s for s in streams if s.get("codec_type") == "video"), None)
    astream = next((s for s in streams if s.get("codec_type") == "audio"), None)

    if vstream is None:
        raise ValueError(f"No video stream found in {path}")

    coded_w = int(vstream.get("width", 0))
    coded_h = int(vstream.get("height", 0))
    rot = _rotation_from_stream(vstream)
    if rot in (90, 270):
        disp_w, disp_h = coded_h, coded_w
    else:
        disp_w, disp_h = coded_w, coded_h

    # Duration: prefer format duration, fall back to stream.
    duration = 0.0
    for src in (fmt.get("duration"), vstream.get("duration")):
        if src:
            try:
                duration = float(src)
                break
            except (TypeError, ValueError):
                continue

    fps = _parse_fps(vstream.get("avg_frame_rate") or vstream.get("r_frame_rate") or "0/0")

    container = (fmt.get("format_name") or "").split(",")[0]

    return ProbeResult(
        duration=duration,
        width=disp_w,
        height=disp_h,
        fps=fps,
        video_codec=vstream.get("codec_name", ""),
        audio_codec=astream.get("codec_name", "") if astream else "",
        container=container,
        has_audio=astream is not None,
    )
