import Foundation
import SwiftUI

/// State + actions for the Highlights workflow of a single media item:
/// transcribe → detect → review (accept/reject/nudge/reorder) → compile.
@MainActor
final class HighlightsModel: ObservableObject {
    enum Phase: Equatable {
        case idle, transcribing, detecting, compiling
    }

    let media: Media

    @Published var phase: Phase = .idle
    @Published var progress = 0.0
    @Published var transcriptReady = false
    @Published var segments: [TranscriptSegment] = []
    @Published var candidates: [Candidate] = []
    @Published var error: String?
    @Published var savedURL: URL?

    @Published var presetID = "viral"
    @Published var layoutID = "vertical_blur"
    @Published var styleID = "clean"

    private var task: Task<Void, Never>?

    init(media: Media) {
        self.media = media
        loadCachedTranscript()
    }

    var acceptedCount: Int { candidates.filter { $0.status == .accepted }.count }

    func acceptedOrdered() -> [Candidate] {
        candidates.filter { $0.status == .accepted }.sorted { $0.order < $1.order }
    }

    // MARK: Transcript cache

    private var transcriptCacheURL: URL {
        AppPaths.cacheFile("transcript-\(media.id.uuidString).json")
    }

    private func loadCachedTranscript() {
        guard let data = try? Data(contentsOf: transcriptCacheURL),
              let segs = try? JSONDecoder().decode([TranscriptSegment].self, from: data),
              !segs.isEmpty
        else { return }
        segments = segs
        transcriptReady = true
    }

    private func cacheTranscript() {
        if let data = try? JSONEncoder().encode(segments) {
            try? data.write(to: transcriptCacheURL)
        }
    }

    // MARK: Actions

    func transcribe() {
        phase = .transcribing
        progress = 0
        error = nil
        task = Task {
            do {
                let segs = try await Transcription.transcribe(url: media.url) { p in
                    self.progress = p
                }
                segments = segs
                transcriptReady = true
                cacheTranscript()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            phase = .idle
        }
    }

    func detect(apiKey: String, model: String) {
        guard transcriptReady else { return }
        phase = .detecting
        progress = 0
        error = nil
        candidates = []
        savedURL = nil
        task = Task {
            do {
                let preset = Presets.preset(presetID)
                candidates = try await Detection.detect(
                    segments: segments, preset: preset, duration: media.duration,
                    apiKey: apiKey, model: model
                )
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            phase = .idle
        }
    }

    func setStatus(_ id: UUID, _ status: CandidateStatus) {
        guard let i = candidates.firstIndex(where: { $0.id == id }) else { return }
        if status == .accepted && candidates[i].status != .accepted {
            candidates[i].order = (candidates.map(\.order).max() ?? -1) + 1
        }
        candidates[i].status = status
    }

    func nudge(_ id: UUID, field: NudgeField, delta: Double) {
        guard let i = candidates.firstIndex(where: { $0.id == id }) else { return }
        switch field {
        case .start:
            let v = max(0, min(media.duration, candidates[i].start + delta))
            if v < candidates[i].end - 0.1 { candidates[i].start = v }
        case .end:
            let v = max(0, min(media.duration, candidates[i].end + delta))
            if v > candidates[i].start + 0.1 { candidates[i].end = v }
        }
    }

    enum NudgeField { case start, end }

    func move(_ id: UUID, up: Bool) {
        var accepted = acceptedOrdered()
        guard let idx = accepted.firstIndex(where: { $0.id == id }) else { return }
        let swap = up ? idx - 1 : idx + 1
        guard accepted.indices.contains(swap) else { return }
        accepted.swapAt(idx, swap)
        for (order, c) in accepted.enumerated() {
            if let i = candidates.firstIndex(where: { $0.id == c.id }) {
                candidates[i].order = order
            }
        }
    }

    func compile(to outURL: URL, quality: RenderQuality) {
        let clips = acceptedOrdered().map { ($0.start, $0.end) }
        guard !clips.isEmpty else { return }
        phase = .compiling
        progress = 0
        error = nil
        savedURL = nil
        task = Task {
            do {
                try await VideoRenderer.render(
                    source: media.url, ranges: clips,
                    layout: Registries.layout(layoutID), style: Registries.style(styleID),
                    quality: quality, to: outURL, onProgress: { self.progress = $0 }
                )
                savedURL = outURL
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            phase = .idle
        }
    }

    func cancel() {
        task?.cancel()
    }
}
