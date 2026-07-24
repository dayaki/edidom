"""Transcript-based highlight detection via the Claude API.

Detection presets are YAML files (backend/presets/*.yaml) with a prompt/criteria
text and clip-shaping params — new presets need no code changes.

Model returns SEGMENT INDICES (start_idx/end_idx into the numbered segment list
we send), not raw timestamps — this eliminates hallucinated times; the backend
maps indices -> seconds and applies per-preset pre/post-roll padding.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path

import yaml
from pydantic import BaseModel

from . import config


# --- Presets ---------------------------------------------------------------


@dataclass
class Preset:
    id: str
    name: str
    description: str
    prompt: str
    min_seconds: float = 15.0
    max_seconds: float = 90.0
    max_candidates: int = 15
    pre_roll: float = 0.5
    post_roll: float = 0.75
    raw: dict = field(default_factory=dict)


@lru_cache(maxsize=1)
def load_presets() -> dict[str, Preset]:
    out: dict[str, Preset] = {}
    d = config.PRESETS_DIR
    if not d.exists():
        return out
    for p in sorted(d.glob("*.yaml")) + sorted(d.glob("*.yml")):
        data = yaml.safe_load(p.read_text()) or {}
        pid = data.get("id", p.stem)
        out[pid] = Preset(
            id=pid,
            name=data.get("name", pid),
            description=data.get("description", ""),
            prompt=data.get("prompt", ""),
            min_seconds=float(data.get("min_seconds", 15)),
            max_seconds=float(data.get("max_seconds", 90)),
            max_candidates=int(data.get("max_candidates", 15)),
            pre_roll=float(data.get("pre_roll", 0.5)),
            post_roll=float(data.get("post_roll", 0.75)),
            raw=data,
        )
    return out


def get_preset(preset_id: str) -> Preset:
    presets = load_presets()
    if preset_id not in presets:
        raise KeyError(f"Unknown preset: {preset_id}")
    return presets[preset_id]


# --- Structured-output schema ----------------------------------------------


class CandidateOut(BaseModel):
    start_idx: int
    end_idx: int
    score: float
    title: str
    reason: str


class CandidateList(BaseModel):
    candidates: list[CandidateOut]


# --- Prompt assembly -------------------------------------------------------


def _fmt_ts(seconds: float) -> str:
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    return f"{h:d}:{m:02d}:{s:02d}" if h else f"{m:d}:{s:02d}"


def _numbered_segments(segments: list[dict]) -> str:
    return "\n".join(
        f"[{seg['idx']}] ({_fmt_ts(seg['start'])}) {seg['text']}" for seg in segments
    )


SYSTEM = (
    "You are a video editor's assistant that finds the best highlight clips in a "
    "transcript. You will be given a numbered, timestamped transcript and a set of "
    "criteria. Identify the strongest self-contained moments that match the criteria.\n\n"
    "Return candidates as ranges of SEGMENT INDICES from the numbered list — never "
    "invent timestamps. Each candidate must start and end on a complete thought. "
    "Rank by how well it matches the criteria (score 0.0-1.0, 1.0 = perfect). Give "
    "each a short punchy title and a one-sentence reason it was flagged."
)


def build_user_prompt(preset: Preset, segments: list[dict]) -> str:
    return (
        f"# Criteria\n{preset.prompt}\n\n"
        f"# Constraints\n"
        f"- Target clip length: roughly {int(preset.min_seconds)}-{int(preset.max_seconds)} seconds.\n"
        f"- Return at most {preset.max_candidates} candidates, best first.\n"
        f"- start_idx and end_idx are indices into the transcript below (inclusive).\n\n"
        f"# Transcript\n{_numbered_segments(segments)}"
    )


# --- Detection call --------------------------------------------------------


@dataclass
class DetectionResult:
    candidates: list[dict]  # {start, end, score, title, reason}
    raw_response: str


def _client():
    import anthropic

    if not config.ANTHROPIC_API_KEY:
        raise RuntimeError(
            "ANTHROPIC_API_KEY is not set — required for highlight detection."
        )
    return anthropic.Anthropic(api_key=config.ANTHROPIC_API_KEY)


def detect(preset: Preset, segments: list[dict], duration: float) -> DetectionResult:
    if not segments:
        return DetectionResult(candidates=[], raw_response="")

    client = _client()
    response = client.messages.parse(
        model=config.DETECTION_MODEL,
        max_tokens=16000,
        thinking={"type": "adaptive"},
        output_config={"effort": config.DETECTION_EFFORT},
        system=SYSTEM,
        messages=[{"role": "user", "content": build_user_prompt(preset, segments)}],
        output_format=CandidateList,
    )

    parsed: CandidateList | None = response.parsed_output
    n = len(segments)
    candidates: list[dict] = []
    if parsed:
        for c in parsed.candidates:
            si = max(0, min(c.start_idx, n - 1))
            ei = max(si, min(c.end_idx, n - 1))
            start = max(0.0, segments[si]["start"] - preset.pre_roll)
            end = min(duration, segments[ei]["end"] + preset.post_roll)
            if end <= start:
                continue
            candidates.append(
                {
                    "start": round(start, 3),
                    "end": round(end, 3),
                    "score": max(0.0, min(1.0, float(c.score))),
                    "title": c.title.strip()[:200],
                    "reason": c.reason.strip()[:500],
                }
            )

    candidates.sort(key=lambda x: x["score"], reverse=True)
    return DetectionResult(
        candidates=candidates, raw_response=response.model_dump_json()
    )
