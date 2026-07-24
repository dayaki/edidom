import Foundation

/// A registered source video. Native app reads/plays/renders the file at `path`
/// directly (register-in-place), so there's no separate playback copy.
struct Media: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var originalName: String
    var path: String
    var duration: Double
    var width: Int      // display width (rotation applied)
    var height: Int     // display height
    var fps: Double
    var videoCodec: String
    var audioCodec: String
    var hasAudio: Bool
    var addedAt: Date = Date()

    var url: URL { URL(fileURLWithPath: path) }
}
