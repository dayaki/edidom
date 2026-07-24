import Foundation

/// Where the native app keeps its data (no more repo-relative `data/`).
enum AppPaths {
    static let appSupport: URL = {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("edidom", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    /// Regenerable artifacts: preview clips, still thumbnails.
    static let cache: URL = {
        let dir = appSupport.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let libraryFile = appSupport.appendingPathComponent("library.json")

    static func cacheFile(_ name: String) -> URL {
        cache.appendingPathComponent(name)
    }
}

enum RenderError: LocalizedError {
    case noVideoTrack
    case unsupportedFormat
    case exportInit
    case exportFailed(String)
    case stillFailed

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "No video track found in this file."
        case .unsupportedFormat:
            return "This format isn't supported natively. Try an .mp4 or .mov (H.264/HEVC/ProRes)."
        case .exportInit: return "Could not initialize the video exporter."
        case .exportFailed(let m): return "Render failed: \(m)"
        case .stillFailed: return "Could not generate the still preview."
        }
    }
}
