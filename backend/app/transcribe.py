"""Local transcription via mlx-whisper (Apple Silicon).

Extract 16kHz mono wav first, then transcribe with segment-level timestamps.
Transcript JSON is cached per (media, model). mlx_whisper is imported lazily so
the server starts even before the model is downloaded.
"""

from __future__ import annotations

import json
import subprocess
from pathlib import Path

from . import config


def _wav_path(media_id: int) -> Path:
    return config.TRANSCRIPTS_DIR / f"{media_id}.16k.wav"


def transcript_cache_path(media_id: int, model: str) -> Path:
    safe = model.replace("/", "_")
    return config.TRANSCRIPTS_DIR / f"{media_id}.{safe}.json"


def extract_audio(src_path: str, media_id: int) -> Path:
    out = _wav_path(media_id)
    cmd = [
        config.FFMPEG,
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-i",
        src_path,
        "-vn",
        "-ac",
        "1",
        "-ar",
        "16000",
        "-c:a",
        "pcm_s16le",
        str(out),
    ]
    subprocess.run(cmd, check=True, capture_output=True)
    return out


def transcribe(src_path: str, media_id: int, model: str | None = None) -> list[dict]:
    """Return a list of segments: [{idx, start, end, text}, ...]. Cached per model."""
    model = model or config.WHISPER_MODEL
    cache = transcript_cache_path(media_id, model)
    if cache.exists():
        return json.loads(cache.read_text())

    import mlx_whisper  # lazy: heavy import, model download on first use

    wav = extract_audio(src_path, media_id)
    result = mlx_whisper.transcribe(
        str(wav),
        path_or_hf_repo=model,
        word_timestamps=False,
    )

    segments = [
        {
            "idx": i,
            "start": float(seg["start"]),
            "end": float(seg["end"]),
            "text": seg["text"].strip(),
        }
        for i, seg in enumerate(result.get("segments", []))
    ]
    cache.write_text(json.dumps(segments))
    return segments
