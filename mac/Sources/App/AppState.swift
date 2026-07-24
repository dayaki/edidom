import Foundation
import SwiftUI

/// App-wide state for the fully-native app: the persisted media library, the
/// selected media, and the layout/style registries. No backend, no HTTP.
@MainActor
final class AppState: ObservableObject {
    @Published var media: [Media] = []
    @Published var selectedMedia: Media?

    let layouts = Registries.layouts
    let styles = Registries.styles

    init() {
        loadLibrary()
    }

    // MARK: Library persistence (JSON in Application Support)

    func loadLibrary() {
        guard let data = try? Data(contentsOf: AppPaths.libraryFile) else { return }
        if let items = try? JSONDecoder().decode([Media].self, from: data) {
            // Drop entries whose source file has since moved/been deleted.
            media = items.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    private func saveLibrary() {
        if let data = try? JSONEncoder().encode(media) {
            try? data.write(to: AppPaths.libraryFile)
        }
    }

    /// Probe + register a file (register-in-place). Returns the Media; skips
    /// duplicates by path.
    @discardableResult
    func register(url: URL) async throws -> Media {
        if let existing = media.first(where: { $0.path == url.path }) {
            return existing
        }
        let item = try await MediaProbe.probe(url: url)
        media.insert(item, at: 0)
        saveLibrary()
        return item
    }

    func remove(_ item: Media) {
        media.removeAll { $0.id == item.id }
        if selectedMedia?.id == item.id { selectedMedia = nil }
        saveLibrary()
    }
}
