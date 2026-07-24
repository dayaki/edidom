# edidom — native macOS app

SwiftUI front end for edidom. Replaces the web (React) UI. The heavy lifting —
transcription (mlx-whisper), the ffmpeg filter-graph contract, jobs, and Claude
detection — stays in the Python backend, which this app talks to over HTTP on
`http://127.0.0.1:8000`.

## Requirements

- Xcode 16+ (built/tested with Xcode 26, Swift 5 language mode, macOS 14+ target)
- [XcodeGen](https://github.com/yonyz/XcodeGen) to (re)generate the project: `brew install xcodegen`
- The Python backend running (for now, started manually — see below)

## Build & run

```bash
cd mac
xcodegen generate          # regenerate edidom.xcodeproj from project.yml
open edidom.xcodeproj       # then press ⌘R in Xcode
```

Or from the command line:

```bash
xcodebuild -project edidom.xcodeproj -scheme edidom -configuration Debug build
```

**The app starts the backend for you.** On launch it:

1. Checks `http://127.0.0.1:8000` — if a backend is already running (e.g. you
   started one by hand), it adopts it and leaves it alone.
2. Otherwise spawns `<backend>/.venv/bin/python -m uvicorn app.main:app --port 8000`
   (no `--reload` — embedded mode wants one stable process), waits for health,
   and **terminates it on quit** (via `applicationWillTerminate`, so nothing is
   orphaned).

The backend folder is found at `~/Developer/vibecoded/edidom/backend` by
default; if it's elsewhere the sidebar shows **Locate backend folder…**. The
sidebar footer shows live status: *Starting backend… → Backend running*.

A GUI app doesn't inherit your shell `PATH`, so the app injects
`/opt/homebrew/bin` (etc.) and `EDIDOM_FFMPEG`/`EDIDOM_FFPROBE` into the backend's
environment so ffmpeg resolves.

## What's here (first native slice — workflow A)

- **Library** — register a local file by path or with a file picker; grid of
  media with a still thumbnail; **Edit clip** opens the editor.
- **Clip Editor** (redefined)
  - Source player to find moments (no draggable filmstrip).
  - **Trim** toggle → **Start / End** timecode fields accepting `MM:SS` or
    `HH:MM:SS`; "Set start/end = playhead" buttons.
  - Layout × Style pickers.
  - **Quick preview on the right**: an instant pixel-faithful still, plus an
    on-demand looping **5–8s** clip of the selected layout × style (not the
    whole video).
  - **Save full-quality clip** → renders the full trim range and reveals the
    output in Finder.
- **Highlights** — placeholder; native port of the transcribe → detect →
  review → compile flow comes next.

## Project layout

```
mac/
  project.yml            # XcodeGen spec (source of truth; .xcodeproj is generated)
  Support/Info.plist     # ATS: NSAllowsLocalNetworking (loopback HTTP to backend)
  Sources/
    App/     edidomApp.swift, RootView.swift, AppState.swift
    Core/    APIClient.swift, Models.swift, Timecode.swift, Players.swift
    Views/   LibraryView.swift, EditorView.swift, HighlightsView.swift, TimecodeField.swift
```

## Not yet done (follow-ups)

- **Self-contained distribution**: the app now *launches* the backend, but still
  relies on the repo's `.venv` existing on disk. To hand someone a single
  double-clickable app, bundle the Python runtime + deps inside the `.app`
  (PyInstaller / py2app / an embedded uv venv). This is the last "not web" gap.
- **Highlights** workflow ported to native. Embedded detection also needs a way
  to supply `ANTHROPIC_API_KEY` to the spawned backend (a Settings field →
  passed into the child environment).
- **Going fully native (optional)**: nothing here is Python-locked except
  transcription. The ffmpeg pipeline (subprocess calls) and Claude detection
  (plain HTTPS) port cleanly to Swift; mlx-whisper could be replaced by
  macOS 26's `SpeechAnalyzer`/`SpeechTranscriber` or whisper.cpp. Then Python —
  and the whole HTTP layer — could be dropped.
- App sandbox is currently off (needed for register-in-place of arbitrary paths
  and localhost); revisit if this is ever distributed.
