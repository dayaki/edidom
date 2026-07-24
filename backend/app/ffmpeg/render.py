"""Build ffmpeg argument lists for clip renders and compilation pieces.

All cuts use `-ss START -t DURATION` BEFORE `-i` (PLAN decision 3): with a
re-encode, input seeking is fast AND frame-accurate, and clip timestamps reset
to 0. `-t` (duration) is used rather than `-to` to avoid version-dependent
absolute/relative ambiguity.
"""

from __future__ import annotations

from ..models import MediaFile
from . import graph as graph_mod

# Longest-side pixel budgets.
PREVIEW_MAX_DIM = 854  # ~480p class, fast
STILL_MAX_DIM = 480  # grid thumbnails

# Normalized compilation profile (must be identical across clips for concat).
COMPILE_FPS = 30
COMPILE_AUDIO_RATE = 48000
COMPILE_AUDIO_CH = 2


def dims_for(
    layout: graph_mod.Layout, media: MediaFile, quality: str
) -> tuple[int, int]:
    w, h = graph_mod.target_dims(layout, media.width, media.height)
    if quality == "preview":
        return graph_mod.scale_within(w, h, PREVIEW_MAX_DIM)
    if quality == "still":
        return graph_mod.scale_within(w, h, STILL_MAX_DIM)
    return w, h  # final


def _video_encode_opts(quality: str) -> list[str]:
    if quality == "preview":
        return ["-c:v", "libx264", "-preset", "ultrafast", "-crf", "28"]
    return ["-c:v", "libx264", "-preset", "medium", "-crf", "18"]


def build_clip_args(
    media: MediaFile,
    start: float,
    end: float,
    layout_id: str,
    style_id: str,
    quality: str,
    out_path: str,
) -> tuple[list[str], tuple[int, int]]:
    """ffmpeg args (sans global flags the manager prepends) for one trimmed clip.

    Returns (args, (out_w, out_h)).
    """
    layout = graph_mod.get_layout(layout_id)
    style = graph_mod.get_style(style_id)
    out_w, out_h = dims_for(layout, media, quality)
    built = graph_mod.build_video_filtergraph(layout, style, out_w, out_h)

    duration = max(0.05, end - start)
    args: list[str] = [
        "-y",
        "-ss",
        f"{start:.3f}",
        "-t",
        f"{duration:.3f}",
        "-i",
        media.playback_path,
    ]
    if built.watermark_png:
        args += ["-i", built.watermark_png]  # input 1 (matches wm_input_label)
    args += [
        "-filter_complex",
        built.filter_complex,
        "-map",
        f"[{built.out_label}]",
    ]
    if media.has_audio:
        args += ["-map", "0:a?"]
    args += _video_encode_opts(quality)
    args += ["-pix_fmt", "yuv420p"]
    if media.has_audio:
        args += ["-c:a", "aac", "-b:a", "160k"]
    args += ["-movflags", "+faststart", out_path]
    return args, (out_w, out_h)


def build_normalized_clip_args(
    media: MediaFile,
    start: float,
    end: float,
    layout_id: str,
    style_id: str,
    out_w: int,
    out_h: int,
    out_path: str,
) -> list[str]:
    """A compilation intermediate: fixed res/fps/SAR/pixfmt AND audio profile so
    the concat demuxer joins them cleanly. Always full-quality encode.
    """
    layout = graph_mod.get_layout(layout_id)
    style = graph_mod.get_style(style_id)
    built = graph_mod.build_video_filtergraph(layout, style, out_w, out_h)

    # Force fps on the final label so every intermediate has identical timing.
    fc = built.filter_complex.replace(
        f"[{built.out_label}]", f",fps={COMPILE_FPS}[{built.out_label}]", 1
    )

    duration = max(0.05, end - start)
    args: list[str] = [
        "-y",
        "-ss",
        f"{start:.3f}",
        "-t",
        f"{duration:.3f}",
        "-i",
        media.playback_path,
    ]
    # Watermark input (if any) is index 1; a synthetic silent track goes after it.
    next_input = 1
    if built.watermark_png:
        args += ["-i", built.watermark_png]
        next_input += 1
    silent_audio_idx = None
    if not media.has_audio:
        args += [
            "-f",
            "lavfi",
            "-i",
            f"anullsrc=r={COMPILE_AUDIO_RATE}:cl=stereo",
        ]
        silent_audio_idx = next_input

    args += [
        "-filter_complex",
        fc,
        "-map",
        f"[{built.out_label}]",
    ]
    # Always produce an audio track (silent if source has none) so concat matches.
    if media.has_audio:
        args += ["-map", "0:a?"]
    else:
        args += ["-shortest", "-map", f"{silent_audio_idx}:a"]
    args += ["-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p"]
    args += [
        "-c:a",
        "aac",
        "-b:a",
        "160k",
        "-ar",
        str(COMPILE_AUDIO_RATE),
        "-ac",
        str(COMPILE_AUDIO_CH),
    ]
    args += ["-r", str(COMPILE_FPS), "-video_track_timescale", "15360"]
    args += ["-movflags", "+faststart", out_path]
    return args


def build_concat_args(list_file: str, out_path: str, quality: str) -> list[str]:
    """Concat pre-normalized intermediates via the demuxer (stream copy)."""
    return [
        "-y",
        "-f",
        "concat",
        "-safe",
        "0",
        "-i",
        list_file,
        "-c",
        "copy",
        "-movflags",
        "+faststart",
        out_path,
    ]
