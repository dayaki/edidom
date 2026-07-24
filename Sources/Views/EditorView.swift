import AVKit
import AppKit
import SwiftUI

/// Workflow A, fully native: watch the source to find times, toggle Trim to type
/// exact Start/End timecodes, pick a layout × style, read the combo from a short
/// looping preview on the right, then save a full-quality clip. All rendering is
/// AVFoundation + Core Image.
struct EditorView: View {
    let media: Media
    @EnvironmentObject var app: AppState

    @StateObject private var source = SourcePlayer()
    @StateObject private var preview = LoopingPlayer()

    // Trim
    @State private var trimOn = false
    @State private var start = 0.0
    @State private var end = 0.0

    // Look
    @State private var layoutID = "vertical_blur"
    @State private var styleID = "clean"

    // Preview clip
    @State private var previewURL: URL?
    @State private var previewRendering = false
    @State private var previewProgress = 0.0
    @State private var previewTask: Task<Void, Never>?

    // Final save
    @State private var finalRendering = false
    @State private var finalProgress = 0.0
    @State private var savedURL: URL?
    @State private var finalTask: Task<Void, Never>?

    @State private var errorText: String?

    private let maxPreviewSeconds = 8.0
    private let minClip = 0.1

    private var layout: LayoutDef { Registries.layout(layoutID) }
    private var style: StyleDef { Registries.style(styleID) }

    private var effectiveStart: Double { trimOn ? max(0, start) : 0 }
    private var effectiveEnd: Double { trimOn ? min(media.duration, end) : media.duration }
    private var clipLength: Double { effectiveEnd - effectiveStart }
    private var previewWindow: Double { min(maxPreviewSeconds, max(2.0, clipLength)) }
    private var previewEnd: Double { min(effectiveEnd, effectiveStart + previewWindow) }
    private var stillTime: Double { min(max(0, media.duration - 0.05), effectiveStart + previewWindow / 2) }
    private var validClip: Bool { clipLength >= minClip }

    private var previewSignature: String {
        "\(layoutID)|\(styleID)|\(trimOn)|\(effectiveStart)|\(previewEnd)"
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView { leftColumn.padding(20) }.frame(minWidth: 440)
            Divider()
            ScrollView { rightColumn.padding(20) }.frame(minWidth: 380)
        }
        .navigationTitle(media.originalName)
        .onAppear(perform: setup)
        .onChange(of: trimOn) { _, on in
            if on && end <= start { start = 0; end = min(media.duration, 15) }
        }
        .onChange(of: previewSignature) { _, _ in invalidatePreview() }
        .onDisappear {
            previewTask?.cancel()
            finalTask?.cancel()
            preview.clear()
        }
    }

    // MARK: Left — source, trim, look, save

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            VideoPlayer(player: source.player)
                .frame(height: 250)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                Text("Playhead \(Timecode.format(source.currentTime))")
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Text("Duration \(Timecode.format(media.duration))")
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            }

            trimSection
            Divider()
            lookSection
            Divider()
            saveSection
        }
    }

    private var trimSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $trimOn) { Text("Trim clip").font(.headline) }
                .toggleStyle(.switch)

            if trimOn {
                HStack(alignment: .bottom, spacing: 16) {
                    TimecodeField(title: "Start", seconds: $start, maxSeconds: media.duration)
                    TimecodeField(title: "End", seconds: $end, maxSeconds: media.duration)
                    Spacer()
                }
                HStack(spacing: 8) {
                    Button("Set start = playhead") { start = min(source.currentTime, end - minClip) }
                    Button("Set end = playhead") { end = max(source.currentTime, start + minClip) }
                }
                .font(.caption).buttonStyle(.bordered)

                if !validClip {
                    Label("End must be after start.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Clip \(Timecode.format(clipLength))")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            } else {
                Text("Using the full video · \(Timecode.format(media.duration))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Look").font(.headline)
            Picker("Layout", selection: $layoutID) {
                ForEach(app.layouts) { Text($0.name).tag($0.id) }
            }
            Picker("Style", selection: $styleID) {
                ForEach(app.styles) { Text($0.name).tag($0.id) }
            }
        }
        .pickerStyle(.menu)
    }

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: saveFinal) {
                Label(finalRendering ? "Saving full quality…" : "Save full-quality clip",
                      systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!validClip || finalRendering)

            if finalRendering {
                ProgressView(value: finalProgress)
                Text("\(Int(finalProgress * 100))%").font(.caption).foregroundStyle(.secondary)
            }

            if let savedURL {
                HStack(spacing: 10) {
                    Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                    }
                    .buttonStyle(.bordered)
                }
                .font(.callout)
            }

            if let errorText {
                Text(errorText).font(.callout).foregroundStyle(.red)
            }
        }
    }

    // MARK: Right — quick preview

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preview").font(.headline)
            Text("A short \(Int(previewWindow))s clip of \(layout.name) × \(style.name) — not the whole video.")
                .font(.caption).foregroundStyle(.secondary)

            previewArea
                .frame(height: 460)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            Button(action: renderPreview) {
                Label(previewURL == nil ? "Render \(Int(previewWindow))s preview" : "Re-render preview",
                      systemImage: "play.rectangle.fill")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!validClip || previewRendering)

            Text("The still above updates instantly and is faithful to the final render.")
                .font(.caption2).foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var previewArea: some View {
        if previewRendering {
            ZStack {
                Color.black
                VStack(spacing: 8) {
                    ProgressView().controlSize(.large).tint(.white)
                    Text("\(Int(previewProgress * 100))%").font(.caption).foregroundStyle(.white)
                }
            }
        } else if previewURL != nil {
            VideoPlayer(player: preview.player)
        } else {
            StillImageView(media: media, time: stillTime, layout: layout, style: style)
        }
    }

    // MARK: Actions

    private func setup() {
        source.load(media.url)
        if end == 0 { end = min(media.duration, 15) }
    }

    private func invalidatePreview() {
        previewTask?.cancel()
        preview.clear()
        previewURL = nil
        previewProgress = 0
    }

    private func renderPreview() {
        invalidatePreview()
        previewRendering = true
        errorText = nil
        let out = AppPaths.cacheFile("preview-\(UUID().uuidString).mp4")
        previewTask = Task {
            do {
                try await VideoRenderer.export(
                    source: media.url, start: effectiveStart, end: previewEnd,
                    layout: layout, style: style, quality: .preview, to: out,
                    onProgress: { previewProgress = $0 }
                )
                if !Task.isCancelled {
                    previewURL = out
                    preview.play(out)
                }
            } catch is CancellationError {
                // superseded by a newer preview
            } catch {
                errorText = error.localizedDescription
            }
            previewRendering = false
        }
    }

    private func saveFinal() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = suggestedFilename()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let out = panel.url else { return }

        finalRendering = true
        finalProgress = 0
        savedURL = nil
        errorText = nil
        finalTask = Task {
            do {
                try await VideoRenderer.export(
                    source: media.url, start: effectiveStart, end: effectiveEnd,
                    layout: layout, style: style, quality: .final, to: out,
                    onProgress: { finalProgress = $0 }
                )
                if !Task.isCancelled { savedURL = out }
            } catch is CancellationError {
                // cancelled
            } catch {
                errorText = error.localizedDescription
            }
            finalRendering = false
        }
    }

    private func suggestedFilename() -> String {
        let base = (media.originalName as NSString).deletingPathExtension
        return "\(base)-\(layoutID)-\(styleID).mp4"
    }
}
