# edidom

A fully-native **macOS** app for turning long videos into short clips and
transcript-based highlights. SwiftUI + AVFoundation + Core Image — **no Python,
no server, no ffmpeg.** Everything (probing, rendering, transcription,
detection) runs in-process on-device; the only network call is one request to
the Claude API for highlight detection.

Two workflows:

- **Clip Editor** — pick a local video, trim it (type exact timecodes), choose a
  **Layout** (9:16 blurred-pad, 9:16 crop, 1:1, original) and a **Style** (color
  grade / watermark), preview a short looping clip of the combo, and save a
  full-quality clip.
- **Highlights** — transcribe a long video on-device, ask Claude to find
  candidate highlight moments with a swappable preset (viral / worship), review
  the candidates (clamped playback, accept/reject, nudge, reorder), then compile
  the accepted clips into one output with a layout + style.

## Requirements

- **macOS 26+** and Apple Silicon (transcription uses the macOS 26
  `SpeechAnalyzer` API).
- Xcode 26+.
- [XcodeGen](https://github.com/yonyz/XcodeGen) to generate the project:
  `brew install xcodegen`
- An **Anthropic API key** — only for highlight *detection*. Everything else
  works without it. Set it in the app under **Settings (⌘,)**; it's stored in
  your login Keychain, never on disk in the clear.

## Build & run

```bash
xcodegen generate     # generate edidom.xcodeproj from project.yml
open edidom.xcodeproj  # ⌘R in Xcode
```

It's a single app — nothing else to start. Data (the media library, caches,
preview clips) lives in `~/Library/Application Support/edidom/`.

## How it renders

Every clip's **layout geometry + color grade + watermark** is one Core Image
pipeline (`Sources/Core/RenderPipeline.swift`). The video exporter runs it
per-frame via `AVVideoComposition` and encodes with VideoToolbox
(`AVAssetExportSession`); the still preview runs the *same* pipeline on a single
frame, so a still is faithful to the eventual render. Compilation is the same
exporter fed multiple source time ranges concatenated into one composition.

| Layout | Geometry |
|---|---|
| `vertical_blur` | 9:16, fitted over a blurred fill (Reels/Shorts) |
| `vertical_crop` | 9:16 center-crop |
| `square` | 1:1 center-crop |
| `original` | source geometry (passthrough) |

Styles (`clean`, `warm`, `mono`, `punch`, `branded`) are Core Image grades
(`CIColorControls`, `CIGammaAdjust`, `CITemperatureAndTint`, `CISharpenLuminance`)
plus an optional AppKit-rendered text watermark, defined in
`Sources/Core/Registries.swift`. Detection presets are in
`Sources/Core/HighlightModels.swift`.

> Supported input: mp4/mov with H.264 / HEVC / ProRes (whatever AVFoundation can
> read). mkv/webm aren't supported natively — the tradeoff of not bundling ffmpeg.

## Project layout

```
project.yml            # XcodeGen spec (source of truth; .xcodeproj is generated)
Support/Info.plist
Smoke/main.swift       # headless render/transcription smoke test (target: edidom-smoke)
Sources/
  App/    edidomApp, RootView, AppState
  Core/   Registries, Geometry, AppPaths, Models, HighlightModels, Settings,
          MediaProbe, RenderPipeline, VideoRenderer, StillRenderer,
          WatermarkRenderer, Transcription, Detection, HighlightsModel,
          Players, Timecode
  Views/  LibraryView, EditorView, HighlightsView, SettingsView,
          StillImageView, ClipPlayerView, TimecodeField
```

## Smoke test

Exercises the render + transcription paths headlessly:

```bash
xcodegen generate
xcodebuild -project edidom.xcodeproj -scheme edidom-smoke -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO build
# render + compile only:
build/Build/Products/Debug/edidom-smoke input.mp4 outdir
# also transcribe a clip:
build/Build/Products/Debug/edidom-smoke input.mp4 outdir --transcribe speech.mp4
```

## Notes / follow-ups

- The color grades are tuned by eye, not numeric ports of the old ffmpeg
  `eq`/`curves` math, so looks differ slightly from the previous web version.
- `AVMutableVideoComposition` and `AVAssetExportSession.exportAsynchronously`
  are deprecated in macOS 26 (still functional). A later pass should migrate to
  `AVVideoComposition.Configuration` + `export(to:as:)` / `states(updateInterval:)`.
