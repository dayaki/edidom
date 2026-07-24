# edidom — local-first video clip editor + highlight detector

## Context

Internal, single-user, local-first web tool (macOS, Apple Silicon, ffmpeg 8.1 via homebrew already installed). Two workflows:

- **A. Core loop**: pick a local video → trim via scrub/range UI → choose **Layout** (geometry: 9:16 blurred-pad, 9:16 center-crop, 1:1, 16:9 passthrough) and **Style** (color grade / watermark / overlays) independently, any×any → cheap still-frame previews of combos → fast low-res preview render → save (full-quality render) or discard and retry.
- **B. Highlight detection**: long video (30+ min) → local transcription → Claude analyzes transcript with a swappable **detection preset** ("viral", "prayer/worship", addable without code changes) → ranked candidates {start, end, score, reason} → review UI (preview, accept/reject, nudge boundaries, reorder) → compile accepted clips into one output with layout+style.

**Confirmed decisions**: Python + FastAPI backend; local Whisper (mlx-whisper) transcription; Claude API detection; all four layouts in v1.

**Style/layout for compilations — locked, not per-clip (v1)**: locked across the compilation for visual coherence and a simpler UI. The pipeline renders each clip independently anyway (normalize → concat), so unlocking per-clip styling later is a UI + one-field change, not a pipeline change.

## Stack

- **Backend**: Python (uv-managed, `uv python pin 3.12` — mlx wheel safety), FastAPI + uvicorn, SQLModel/SQLite (WAL mode, sync sessions are fine single-user), `anthropic`, `mlx-whisper`, `pyyaml`.
- **Frontend**: Vite + React + TypeScript + Tailwind; plain `<video>` element (no heavy player lib); `@dnd-kit` for candidate reorder.
- **Processing**: ffmpeg/ffprobe subprocesses. No Redis/Celery — in-process async JobManager.

## Directory layout

```
edidom/
  backend/
    app/
      main.py                 # FastAPI app, lifespan (startup job reconciliation)
      config.py               # paths, ANTHROPIC_API_KEY, whisper model
      db.py, models.py        # SQLModel: MediaFile, Transcript, DetectionRun, Candidate, RenderJob, Compilation
      ingest.py               # ffprobe + playability classifier + registration
      ffmpeg/
        graph.py              # THE filter-fragment composition contract (build first)
        probe.py, stills.py, filmstrip.py, render.py
      jobs/manager.py         # asyncio subprocess JobManager
      transcribe.py           # mlx-whisper wrapper + transcript cache
      detect.py               # Claude structured-output detection engine
      routers/                # media.py, editor.py, highlights.py, jobs.py
    layouts/*.yaml            # data-driven layout registry
    styles/*.yaml             # data-driven style registry
    presets/*.yaml            # detection presets (viral.yaml, worship.yaml)
    pyproject.toml
  frontend/                   # Vite + React + TS
    src/pages/{Library,Editor,Highlights}.tsx
    src/components/{Player,TrimBar,ComboGrid,CandidateCard,...}
  data/                       # SQLite + all generated media — OUTSIDE --reload watch
    edidom.db
    media/{sources,remuxed,proxies}/
    cache/{stills,filmstrips,transcripts}/
    renders/{previews,finals}/
```

## Key technical decisions (validated by design review)

1. **Video serving**: Starlette `FileResponse` supports HTTP Range out of the box (since 0.39.0) — `<video>` seeking works with no custom code. Set `media_type` explicitly.
2. **Ingest playability classifier** (stored on MediaFile): mp4/mov + h264/hevc → serve as-is (both Safari & Chrome hw-decode HEVC on macOS); mkv + h264/hevc → lossless remux to mp4 (`-c copy`, seconds); anything else (ProRes etc.) → lazy 480p h264 proxy as a background job on first open. Use ffprobe display-matrix-aware dimensions (iPhone rotation metadata) or aspect detection inverts.
3. **All cuts**: `-ss X -to Y` **before** `-i`. With re-encode (always true here) input seeking is both fast and frame-accurate (`-accurate_seek` default), and clip timestamps reset to 0 so style overlay timings are clip-relative. No lossless smart-cut in v1.
4. **Filter contract** (`ffmpeg/graph.py`, first backend task): every layout/style YAML compiles to a fragment with fixed labels/placeholders (`{W}`,`{H}`, `[vin]`→`[vout]`). Composition = trim → layout → style → watermark overlay → `format=yuv420p,setsar=1`. Everything (stills, previews, finals, compilation clips) renders through this one path.
   - Blurred-pad 9:16 reference graph (validated on ffmpeg 8.1): `split=2` → bg: `scale=W:H:force_original_aspect_ratio=increase,crop=W:H,scale=iw/10:ih/10,gblur=sigma=8,scale=W:H,setsar=1`; fg: `scale=W:H:force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1`; `overlay=(W-w)/2:(H-h)/2`. Blur cost is negligible; encoding dominates.
5. **Renders**: preview = 480p, `libx264 -preset ultrafast -crf 28`; final = layout target res (e.g. 1080×1920), `libx264 -preset medium -crf 18` (single output path, no videotoolbox in v1). Audio always `-map 0:a?`, aac.
6. **Compilation**: render each accepted clip to a normalized intermediate (fixed res/fps/SAR/pixfmt **and audio profile** aac/48k/stereo) → concat demuxer. Per-clip rendering is what makes later per-clip styling trivial.
7. **JobManager** (`jobs/manager.py`): `asyncio.create_subprocess_exec`, `asyncio.Semaphore(2)`, parse `-progress pipe:1` (+ `-nostats -loglevel error`, drain stderr too or long renders deadlock), spawn with `start_new_session=True` and kill process group on cancel/shutdown, mark stale "running" rows failed at startup. Run uvicorn with `--reload-dir backend/app` so generated files in `data/` never trigger reloads (top dev-loop risk).
8. **Transcription**: `mlx-whisper` with `mlx-community/whisper-large-v3-turbo` (~10x realtime; 60-min video ≈ 4–6 min). Extract 16kHz mono wav first. Segment-level timestamps only (no word timestamps in v1). Cache transcript JSON per media file, keyed by model.
9. **Detection** (`detect.py`): single Claude call (30–60 min transcript ≈ 8–15k tokens, no chunking — ranking needs the whole transcript). Send a **numbered segment list**; model returns `start_idx`/`end_idx` **segment indices**, not raw timestamps (eliminates hallucinated times; backend maps indices→times, boundary-snapping becomes a no-op). Use `client.messages.parse(...)` with a Pydantic schema, model `claude-opus-4-8`, adaptive thinking, streaming. ~$0.10–0.15/run.
10. **Detection presets** = YAML: `{id, name, description, prompt (criteria text), min/max clip seconds, max_candidates, pre_roll, post_roll}`. Pre/post-roll padding per preset matters more for perceived boundary quality than model choice.
11. **Candidate review previews need no rendering**: browser plays the source (or remux/proxy) via Range requests, JS clamps playback to [start,end]. Nudge = ±0.5s/±1s buttons updating the candidate row.
12. **Still-frame combo previews**: extract one frame at trim midpoint, apply each layout×style chain to the still (<1s each), cache by (media, t, layout, style), serve as images in a grid.

## Data model (SQLModel)

- `MediaFile`: path, playback_path (remux/proxy), playability class, duration, display w/h, fps, codec
- `Transcript`: media_id, model, status, segments JSON `[{idx, start, end, text}]`
- `DetectionRun`: media_id, preset_id, status, model, raw_response
- `Candidate`: run_id, start, end (mapped from indices, then user-nudged), score, reason, title, status (pending/accepted/rejected), order_index
- `RenderJob`: kind (still/filmstrip/preview/final/proxy/compile-clip/concat), params JSON, status, progress, output_path, error
- `Compilation`: run_id, layout_id, style_id, ordered candidate ids, status, output_path

## API sketch

- `POST /api/media` (upload) / `POST /api/media/register` {path} — ingest + classify
- `GET /api/media`, `GET /api/media/{id}`, `GET /api/media/{id}/file` (Range), `GET /api/media/{id}/filmstrip?n=`
- `GET /api/layouts`, `GET /api/styles`, `GET /api/presets` (registries)
- `GET /api/media/{id}/still?t=&layout=&style=` — cached combo preview
- `POST /api/renders` {media_id, start, end, layout, style, quality: preview|final} → job
- `GET /api/jobs/{id}` (poll), `GET /api/renders/{id}/file`
- `POST /api/media/{id}/transcribe` → job; `GET /api/media/{id}/transcript`
- `POST /api/media/{id}/detect` {preset} → job → candidates
- `GET /api/runs/{id}/candidates`; `PATCH /api/candidates/{id}` {status, start, end, order_index}
- `POST /api/compilations` {run_id, layout, style, quality} → job

## Milestones (build order)

1. **Skeleton + ingest**: uv project, FastAPI scaffold, SQLite, ingest.py (ffprobe + classifier + remux), Vite scaffold, Library page, `<video>` playback via Range. *Verify: register a real video, play + seek it in the browser.*
2. **Filter contract + core loop**: `ffmpeg/graph.py`, 4 layout YAMLs + 2–3 style YAMLs (e.g. `clean`, `warm-grade`, `mono` + optional watermark), still-combo grid, TrimBar with filmstrip, JobManager, preview render → accept/final render. *This completes workflow A end-to-end.*
3. **Transcription**: transcribe.py + caching + transcript endpoint.
4. **Detection**: detect.py (messages.parse, segment indices), viral.yaml + worship.yaml presets, DetectionRun/Candidate persistence.
5. **Review + compile**: Highlights page (run preset, candidate cards with clamped playback, accept/reject/nudge, dnd reorder), compilation pipeline (normalized intermediates → concat), preview then final. *This completes workflow B.*

## Verification

- **Workflow A e2e**: register a real local video → trim 10s → pick 9:16 blurred-pad × a grade style → confirm still grid renders all combos → preview render plays → final render output is 1080×1920, correct duration, audio intact (`ffprobe` the output).
- **Workflow B e2e without a real sermon**: synthesize a test video with macOS `say` (TTS several distinct passages, e.g. mundane talk + an exciting story + a prayer) muxed over `testsrc` video via ffmpeg → transcribe → run both presets → confirm candidates land on the right passages with sane indices→times → accept two, reorder, nudge one boundary → compile → ffprobe/play the concatenated output.
- **Job robustness**: kill a render mid-flight (cancel endpoint) → no orphaned ffmpeg (check `pgrep`); restart backend with a stuck "running" row → row marked failed.
- Edge checks: iPhone .mov (rotation), an mkv (remux path), trim at t=0 and t=end.

## Risks to design around (from review)

1. uvicorn reload killing/orphaning ffmpeg jobs and generated files re-triggering reloads → `data/` outside watch, process groups, startup reconciliation (decision 7).
2. Unplayable sources breaking no-render candidate review → ingest classifier (decision 2).
3. Coarse transcript segments (20–30s) making candidate boundaries feel mis-cut → nudge UI + per-preset pre/post-roll (decision 10).
