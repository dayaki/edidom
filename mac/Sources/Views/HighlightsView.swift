import AppKit
import SwiftUI

/// Workflow B, fully native: transcribe (SpeechAnalyzer) → detect (Claude) →
/// review candidates (clamped playback, accept/reject, nudge, reorder) →
/// compile the accepted clips into one output.
struct HighlightsView: View {
    let media: Media
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var model: HighlightsModel

    init(media: Media) {
        self.media = media
        _model = StateObject(wrappedValue: HighlightsModel(media: media))
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView { leftColumn.padding(20) }.frame(minWidth: 520)
            Divider()
            ScrollView { compileRail.padding(20) }.frame(width: 320)
        }
        .navigationTitle(media.originalName)
    }

    // MARK: Left — controls + candidates

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            controls
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            if !model.candidates.isEmpty {
                Text("\(model.candidates.count) candidates · \(model.acceptedCount) accepted")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(model.candidates.sorted { $0.score > $1.score }) { candidate in
                    CandidateCard(media: media, candidate: candidate, model: model)
                }
            }
        }
    }

    private var controls: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: model.transcriptReady ? "checkmark.circle.fill" : "waveform")
                        .foregroundStyle(model.transcriptReady ? .green : .secondary)
                    Text(model.transcriptReady ? "Transcript ready" : "Not transcribed yet")
                        .font(.subheadline)
                    Spacer()
                    if !model.transcriptReady {
                        Button(action: model.transcribe) {
                            Text(model.phase == .transcribing ? "Transcribing…" : "Transcribe")
                        }
                        .disabled(model.phase != .idle)
                    }
                }

                if model.transcriptReady {
                    HStack(spacing: 10) {
                        Picker("Preset", selection: $model.presetID) {
                            ForEach(Presets.all) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 260)

                        Button(action: runDetect) {
                            Text(model.phase == .detecting ? "Finding…" : "Find highlights")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.phase != .idle || !settings.hasAPIKey)
                    }
                    if !settings.hasAPIKey {
                        Text("Add an Anthropic API key in Settings (⌘,) to enable detection.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }

                if model.phase == .transcribing || model.phase == .detecting {
                    ProgressView(value: model.phase == .detecting ? nil : model.progress)
                }
            }
            .padding(6)
        } label: {
            Label("Detect highlights", systemImage: "sparkles")
        }
    }

    private func runDetect() {
        guard let key = settings.apiKey() else { return }
        model.detect(apiKey: key, model: settings.model)
    }

    // MARK: Right — compile

    private var compileRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compile").font(.headline)
            Text("\(model.acceptedCount) accepted clip\(model.acceptedCount == 1 ? "" : "s") · one layout + style across the whole compilation.")
                .font(.caption).foregroundStyle(.secondary)

            Picker("Layout", selection: $model.layoutID) {
                ForEach(app.layouts) { Text($0.name).tag($0.id) }
            }
            Picker("Style", selection: $model.styleID) {
                ForEach(app.styles) { Text($0.name).tag($0.id) }
            }

            HStack {
                Button("Preview") { compile(.preview) }
                    .disabled(model.acceptedCount == 0 || model.phase == .compiling)
                Button("Compile final") { compile(.final) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.acceptedCount == 0 || model.phase == .compiling)
            }

            if model.phase == .compiling {
                ProgressView(value: model.progress)
                Text("\(Int(model.progress * 100))%").font(.caption).foregroundStyle(.secondary)
            }
            if let saved = model.savedURL {
                HStack(spacing: 10) {
                    Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                        .buttonStyle(.bordered)
                }
                .font(.callout)
            }
            Spacer(minLength: 0)
        }
    }

    private func compile(_ quality: RenderQuality) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        let base = (media.originalName as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base)-compilation.mp4"
        guard panel.runModal() == .OK, let out = panel.url else { return }
        model.compile(to: out, quality: quality)
    }
}

// MARK: - Candidate card

private struct CandidateCard: View {
    let media: Media
    let candidate: Candidate
    @ObservedObject var model: HighlightsModel

    private var accepted: Bool { candidate.status == .accepted }
    private var rejected: Bool { candidate.status == .rejected }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.title.isEmpty ? "Clip" : candidate.title)
                        .font(.subheadline).bold()
                    Text(candidate.reason).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(candidate.score * 100))")
                    .font(.caption).monospaced()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.blue.opacity(0.2), in: Capsule())
            }

            ClipPlayerView(url: media.url, start: candidate.start, end: candidate.end)
                .frame(height: 200)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 6) {
                nudge("start", -1); nudge("start", -0.5)
                Text(Timecode.format(candidate.start)).font(.caption).monospaced().frame(width: 52)
                nudge("start", 0.5); nudge("start", 1)
                Spacer()
                Text(Timecode.format(candidate.end - candidate.start))
                    .font(.caption).monospaced().foregroundStyle(.blue)
                Spacer()
                nudge("end", -1); nudge("end", -0.5)
                Text(Timecode.format(candidate.end)).font(.caption).monospaced().frame(width: 52)
                nudge("end", 0.5); nudge("end", 1)
            }

            HStack(spacing: 8) {
                Button(action: { model.setStatus(candidate.id, accepted ? .pending : .accepted) }) {
                    Label("Accept", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(accepted ? .green : .gray)

                Button(action: { model.setStatus(candidate.id, rejected ? .pending : .rejected) }) {
                    Label("Reject", systemImage: "xmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(rejected ? .red : .gray)

                if accepted {
                    Button { model.move(candidate.id, up: true) } label: { Image(systemName: "chevron.up") }
                    Button { model.move(candidate.id, up: false) } label: { Image(systemName: "chevron.down") }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(accepted ? Color.green.opacity(0.6) : Color.primary.opacity(0.1), lineWidth: 2)
        )
        .opacity(rejected ? 0.55 : 1)
    }

    private func nudge(_ field: String, _ delta: Double) -> some View {
        Button {
            model.nudge(candidate.id, field: field == "start" ? .start : .end, delta: delta)
        } label: {
            Text(delta > 0 ? "+\(fmt(delta))" : "\(fmt(delta))")
                .font(.caption2).monospaced()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func fmt(_ d: Double) -> String {
        d == d.rounded() ? String(format: "%.0f", d) : String(format: "%.1f", d)
    }
}
