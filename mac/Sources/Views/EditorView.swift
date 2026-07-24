import AVKit
import SwiftUI

/// Workflow A, redefined for native: watch the source to find times, toggle
/// Trim to type exact Start/End timecodes (no draggable bar), pick a layout ×
/// style, and read the combo from a short looping preview on the right.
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
    @State private var layout = ""
    @State private var style = ""

    // Preview clip (short)
    @State private var previewURL: URL?
    @State private var previewJob: RenderJob?
    @State private var previewRendering = false

    // Final save
    @State private var finalJob: RenderJob?
    @State private var finalRendering = false

    @State private var errorText: String?

    /// Length of the short preview clip, in seconds (within the 5–10s ask).
    private let maxPreviewSeconds = 8.0
    private let minClip = 0.1

    // MARK: Derived trim window

    private var effectiveStart: Double { trimOn ? max(0, start) : 0 }
    private var effectiveEnd: Double { trimOn ? min(media.duration, end) : media.duration }
    private var clipLength: Double { effectiveEnd - effectiveStart }

    private var previewWindow: Double {
        min(maxPreviewSeconds, max(2.0, clipLength))
    }
    private var previewEnd: Double {
        min(effectiveEnd, effectiveStart + previewWindow)
    }
    private var stillTime: Double {
        min(max(0, media.duration - 0.05), effectiveStart + previewWindow / 2)
    }

    private var readyLook: Bool { !layout.isEmpty && !style.isEmpty }
    private var validClip: Bool { clipLength >= minClip }
    private var canRender: Bool { app.backendConnected && readyLook && validClip }

    /// Anything that changes the rendered combo invalidates a stale preview.
    private var previewSignature: String {
        "\(layout)|\(style)|\(trimOn)|\(effectiveStart)|\(previewEnd)"
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView { leftColumn.padding(20) }
                .frame(minWidth: 440)
            Divider()
            ScrollView { rightColumn.padding(20) }
                .frame(minWidth: 380)
        }
        .navigationTitle(media.original_name)
        .onAppear(perform: setup)
        .onChange(of: app.layouts) { _, _ in applyDefaultsIfNeeded() }
        .onChange(of: app.styles) { _, _ in applyDefaultsIfNeeded() }
        .onChange(of: trimOn) { _, on in
            if on && end <= start {
                start = 0
                end = min(media.duration, 15)
            }
        }
        .onChange(of: previewSignature) { _, _ in invalidatePreview() }
    }

    // MARK: Left column — source + trim + look

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            VideoPlayer(player: source.player)
                .frame(height: 250)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                Text("Playhead \(Timecode.format(source.currentTime))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Duration \(Timecode.format(media.duration))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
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
            Toggle(isOn: $trimOn) {
                Text("Trim clip").font(.headline)
            }
            .toggleStyle(.switch)

            if trimOn {
                HStack(alignment: .bottom, spacing: 16) {
                    TimecodeField(title: "Start", seconds: $start, maxSeconds: media.duration)
                    TimecodeField(title: "End", seconds: $end, maxSeconds: media.duration)
                    Spacer()
                }
                HStack(spacing: 8) {
                    Button("Set start = playhead") {
                        start = min(source.currentTime, end - minClip)
                    }
                    Button("Set end = playhead") {
                        end = max(source.currentTime, start + minClip)
                    }
                }
                .font(.caption)
                .buttonStyle(.bordered)

                if !validClip {
                    Label("End must be after start.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Clip \(Timecode.format(clipLength))")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Using the full video · \(Timecode.format(media.duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Look").font(.headline)
            Picker("Layout", selection: $layout) {
                ForEach(app.layouts) { l in Text(l.name).tag(l.id) }
            }
            Picker("Style", selection: $style) {
                ForEach(app.styles) { s in Text(s.name).tag(s.id) }
            }
        }
        .pickerStyle(.menu)
    }

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: renderFinal) {
                Label(
                    finalRendering ? "Saving full quality…" : "Save full-quality clip",
                    systemImage: "square.and.arrow.down"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canRender || finalRendering)

            if finalRendering, let job = finalJob {
                ProgressView(value: job.progress)
                Text("\(Int(job.progress * 100))%")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let job = finalJob, job.status == "done", let outputPath = job.output_path {
                HStack(spacing: 10) {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Reveal in Finder") { reveal(outputPath) }
                        .buttonStyle(.bordered)
                }
                .font(.callout)
            }

            if let errorText {
                Text(errorText).font(.callout).foregroundStyle(.red)
            }
        }
    }

    // MARK: Right column — quick preview

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preview").font(.headline)
            Text("A short \(Int(previewWindow))s clip of \(layoutName) × \(styleName) — not the whole video.")
                .font(.caption)
                .foregroundStyle(.secondary)

            previewArea
                .frame(height: 460)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            Button(action: renderPreview) {
                Label(
                    previewURL == nil ? "Render \(Int(previewWindow))s preview" : "Re-render preview",
                    systemImage: "play.rectangle.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!canRender || previewRendering)

            Text("Renders from the in-point at preview quality (480p). The still above is pixel-faithful to the final.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var previewArea: some View {
        if previewRendering {
            ZStack {
                Color.black
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    if let job = previewJob {
                        Text("\(Int(job.progress * 100))%")
                            .font(.caption).foregroundStyle(.white)
                    }
                }
            }
        } else if previewURL != nil {
            VideoPlayer(player: preview.player)
        } else if readyLook {
            AsyncImage(url: app.api.stillURL(
                mediaId: media.id, t: stillTime, layout: layout, style: style
            )) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    Text("preview unavailable").font(.caption).foregroundStyle(.secondary)
                default:
                    ProgressView().tint(.white)
                }
            }
        } else {
            Text("Loading layouts & styles…")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var layoutName: String {
        app.layouts.first { $0.id == layout }?.name ?? layout
    }
    private var styleName: String {
        app.styles.first { $0.id == style }?.name ?? style
    }

    // MARK: Actions

    private func setup() {
        source.load(app.api.fileURL(mediaId: media.id))
        if end == 0 { end = min(media.duration, 15) }
        applyDefaultsIfNeeded()
    }

    private func applyDefaultsIfNeeded() {
        if layout.isEmpty {
            layout = app.layouts.first { $0.id == "vertical_blur" }?.id
                ?? app.layouts.first?.id ?? ""
        }
        if style.isEmpty {
            style = app.styles.first { $0.id == "clean" }?.id
                ?? app.styles.first?.id ?? ""
        }
    }

    private func invalidatePreview() {
        preview.clear()
        previewURL = nil
        previewJob = nil
    }

    private func renderPreview() {
        guard canRender else { return }
        invalidatePreview()
        previewRendering = true
        errorText = nil
        Task {
            do {
                let response = try await app.api.createRender(RenderRequest(
                    media_id: media.id,
                    start: effectiveStart,
                    end: previewEnd,
                    layout: layout,
                    style: style,
                    quality: "preview"
                ))
                let done = try await app.poll(response.job_id) { previewJob = $0 }
                if done.status == "done" {
                    let url = app.api.renderFileURL(jobId: done.id)
                    previewURL = url
                    preview.play(url)
                } else {
                    errorText = done.error ?? "Preview render failed."
                }
            } catch {
                errorText = error.localizedDescription
            }
            previewRendering = false
        }
    }

    private func renderFinal() {
        guard canRender else { return }
        finalRendering = true
        finalJob = nil
        errorText = nil
        Task {
            do {
                let response = try await app.api.createRender(RenderRequest(
                    media_id: media.id,
                    start: effectiveStart,
                    end: effectiveEnd,
                    layout: layout,
                    style: style,
                    quality: "final"
                ))
                let done = try await app.poll(response.job_id) { finalJob = $0 }
                if done.status != "done" {
                    errorText = done.error ?? "Final render failed."
                }
            } catch {
                errorText = error.localizedDescription
            }
            finalRendering = false
        }
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
