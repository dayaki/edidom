# edidom

Internal, local-first video clip editor + transcript-based highlight detector.
macOS / Apple Silicon. Two workflows:

- **Clip Editor** — pick a local video, trim it, choose a **Layout** (9:16 blurred-pad,
  9:16 center-crop, 1:1, 16:9) and a **Style** (color grade / watermark) independently,
  preview still combos, render a fast preview, then save a full-quality clip.
- **Highlights** — transcribe a long video locally, ask Claude to find candidate
  highlight moments with a swappable detection preset (viral / worship / …), review
  candidates (preview, accept/reject, nudge in/out, drag to reorder), then compile the
  accepted clips into one output with a layout + style.

## Requirements

- `ffmpeg` + `ffprobe` on PATH (`brew install ffmpeg`)
- [`uv`](https://docs.astral.sh/uv/) for the Python backend
- Node 18+ / npm for the frontend
- `ANTHROPIC_API_KEY` in the environment — only needed for highlight **detection**
  (everything else works without it)

## Run

Backend (port 8000):

```bash
cd backend
uv sync                       # first time only
uv run uvicorn app.main:app --reload --reload-dir app --port 8000
```

Frontend (port 5173, proxies `/api` → backend):

```bash
cd frontend
npm install                   # first time only
npm run dev
```

Open http://localhost:5173.

## How it fits together

- **Backend** — FastAPI + SQLite (`data/edidom.db`). All generated media lives under
  `data/` (outside the reload-watched source tree, so renders never restart the server).
- **Filter contract** (`backend/app/ffmpeg/graph.py`) — every layout/style is a YAML
  file compiled into one ffmpeg filter graph. Stills, previews, finals, and compilation
  clips all render through this single path, so a still preview is pixel-faithful to the
  final render.
- **Jobs** (`backend/app/jobs/manager.py`) — in-process async runner over ffmpeg
  subprocesses; progress via `-progress`, cancel via process-group kill, stale jobs
  reconciled on startup.
- **Transcription** — `mlx-whisper` (`whisper-large-v3-turbo`), cached per file. The
  model (~1.5 GB) downloads on first use.
- **Detection** — one Claude call (`claude-opus-4-8`) over the numbered transcript; the
  model returns segment-index ranges (not raw timestamps) which the backend maps to
  seconds and pads per preset.

## Adding layouts / styles / presets — no code changes

- **Layout**: add `backend/layouts/<id>.yaml` with `aspect` (`{w,h}` or `source`) and a
  `graph` template that maps `[IN]`→`[OUT]` using `{W}`/`{H}` placeholders.
- **Style**: add `backend/styles/<id>.yaml` with a linear `filters` string and/or a
  `watermark` block.
- **Detection preset**: add `backend/presets/<id>.yaml` with `prompt` criteria plus
  clip-length / padding params.

Restart the backend (or it reloads) and the new entry appears in the pickers.
