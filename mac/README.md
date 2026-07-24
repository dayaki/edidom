# edidom — native macOS app

A fully-native SwiftUI + AVFoundation app. **No Python, no HTTP server, no
ffmpeg.** Video is rendered with AVFoundation + Core Image; a clip's layout,
color grade, and watermark are all applied per-frame through one Core Image
pipeline, then encoded with VideoToolbox (`AVAssetExportSession`).

## Requirements

- Xcode 16+ (built with Xcode 26, Swift 5 language mode, macOS 14+ target)
- [XcodeGen](https://github.com/yonyz/XcodeGen) to (re)generate the project:
  `brew install xcodegen`

## Build & run

```bash
cd mac
xcodegen generate     # regenerate edidom.xcodeproj from project.yml
open edidom.xcodeproj  # ⌘R in Xcode
```

Nothing else to start — it's a single app. Data (the media library, preview
cache) lives in `~/Library/Application Support/edidom/`.

## What works (workflow A — the Clip Editor)

- **Library** — add a local video (file picker or path); it's probed with
  AVFoundation and remembered across launches (register-in-place; no copy).
  Supported: mp4/mov with H.264 / HEVC / ProRes. (mkv/webm aren't supported
  natively — that's the tradeoff of dropping ffmpeg.)
- **Clip Editor**
  - Source player to find moments (no draggable filmstrip).
  - **Trim** toggle → **Start / End** timecode fields (`MM:SS` or `HH:MM:SS`),
    plus "Set start/end = playhead".
  - Layout × Style pickers.
  - **Quick preview (right):** an instant, pixel-faithful still, plus an
    on-demand looping **5–8s** clip of the selected layout × style.
  - **Save full-quality clip** → NSSavePanel → renders the full trim range and
    reveals the output in Finder.

## Layouts & styles

| Layout | Geometry |
|---|---|
| `vertical_blur` | 9:16, fitted over a blurred fill (Reels/Shorts) |
| `vertical_crop` | 9:16 center-crop |
| `square` | 1:1 center-crop |
| `original` | source geometry (passthrough) |

Styles (`clean`, `warm`, `mono`, `punch`, `branded`) are Core Image grades
(`CIColorControls`, `CIGammaAdjust`, `CITemperatureAndTint`, `CISharpenLuminance`)
+ an optional AppKit-rendered text watermark. They're defined in
`Sources/Core/Registries.swift` (the grades are tuned by eye, not ports of the
old ffmpeg math).

## Project layout

```
mac/
  project.yml            # XcodeGen spec (source of truth; .xcodeproj is generated)
  Support/Info.plist
  Smoke/main.swift       # headless render smoke test (target: edidom-smoke)
  Sources/
    App/    edidomApp.swift, RootView.swift, AppState.swift
    Core/   Registries, Geometry, AppPaths, Models,
            MediaProbe, RenderPipeline, VideoRenderer, StillRenderer,
            WatermarkRenderer, Players, Timecode
    Views/  LibraryView, EditorView, HighlightsView, StillImageView, TimecodeField
```

## Smoke test

Exercises the whole render path headlessly (probe → export several
layout×style combos → re-probe → still):

```bash
xcodegen generate
xcodebuild -project edidom.xcodeproj -scheme edidom-smoke -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO build
build/Build/Products/Debug/edidom-smoke /path/to/input.mp4 /path/to/outdir
```

## Not yet ported (Phase 2 — the Highlights workflow)

- **Transcription** via macOS 26 `SpeechAnalyzer`/`SpeechTranscriber` (replaces
  mlx-whisper).
- **Detection** via a direct Claude HTTPS call (URLSession) with an API key in a
  Settings screen.
- **Compilation** of accepted clips via `AVMutableComposition`.

The Python `backend/` and React `frontend/` still exist in the repo as the
reference for Phase 2; they're removed once the Highlights port lands.
