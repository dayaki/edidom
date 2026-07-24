import Foundation
import SwiftUI

/// App-wide state: backend connection, registries, media list, and the
/// currently selected media that the Editor / Highlights views act on.
@MainActor
final class AppState: ObservableObject {
    let api = APIClient()

    @Published var media: [Media] = []
    @Published var layouts: [Registry] = []
    @Published var styles: [Registry] = []
    @Published var selectedMedia: Media?

    @Published var backendConnected = false
    @Published var anthropicKey = false

    func loadInitial() async {
        await checkHealth()
        if backendConnected {
            await refreshRegistries()
            await refreshMedia()
        }
    }

    func checkHealth() async {
        do {
            let h = try await api.health()
            backendConnected = true
            anthropicKey = h.anthropic_key
        } catch {
            backendConnected = false
        }
    }

    func refreshMedia() async {
        do { media = try await api.listMedia() } catch { /* keep last known */ }
    }

    func refreshRegistries() async {
        do {
            layouts = try await api.layouts()
            styles = try await api.styles()
        } catch { /* keep last known */ }
    }

    /// Poll a job to completion on the main actor, reporting progress along the
    /// way. Runs entirely on `@MainActor` so callers can touch `@State` safely.
    func poll(_ id: Int, onProgress: (RenderJob) -> Void) async throws -> RenderJob {
        var job = try await api.getJob(id)
        while !job.isTerminal {
            onProgress(job)
            try await Task.sleep(nanoseconds: 400_000_000)
            job = try await api.getJob(id)
        }
        onProgress(job)
        return job
    }
}
