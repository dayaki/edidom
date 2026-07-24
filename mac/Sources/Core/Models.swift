import Foundation

/// A registered source video (mirrors the backend `MediaFile` serialization).
struct Media: Codable, Identifiable, Hashable {
    let id: Int
    let original_name: String
    let playability: String
    let duration: Double
    let width: Int
    let height: Int
    let fps: Double
    let video_codec: String
    let audio_codec: String
    let container: String
    let has_audio: Bool
    let created_at: String
}

/// A layout or style registry entry (`GET /api/layouts`, `/api/styles`).
struct Registry: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
}

/// A render/transcode/detection job (`GET /api/jobs/{id}`). Extra JSON fields
/// (params, created_at) are ignored by the decoder.
struct RenderJob: Codable, Identifiable {
    let id: Int
    let kind: String
    let status: String
    let progress: Double
    let output_path: String?
    let error: String?

    var isTerminal: Bool { ["done", "error", "cancelled"].contains(status) }
}

/// Response from `POST /api/renders`.
struct RenderResponse: Codable {
    let job_id: Int
    let width: Int
    let height: Int
}

/// Request body for `POST /api/renders`.
struct RenderRequest: Encodable {
    let media_id: Int
    let start: Double
    let end: Double
    let layout: String
    let style: String
    let quality: String  // "preview" | "final"
}

/// Response from `GET /api/health`.
struct Health: Codable {
    let ok: Bool
    let anthropic_key: Bool
}
