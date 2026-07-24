import AVFoundation
import Foundation

/// Native replacement for ffprobe + the ingest classifier. Uses AVFoundation to
/// read metadata and to decide whether the app can handle the file at all.
enum MediaProbe {
    static func probe(url: URL) async throws -> Media {
        let asset = AVURLAsset(url: url)

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let video = videoTracks.first else { throw RenderError.noVideoTrack }

        // If AVFoundation can't play it (e.g. mkv/webm), we can't render it either.
        let playable = try await asset.load(.isPlayable)
        if !playable { throw RenderError.unsupportedFormat }

        let natural = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let display = Geometry.displaySize(natural: natural, transform: transform)

        let durationTime = try await asset.load(.duration)
        let duration = durationTime.seconds.isFinite ? durationTime.seconds : 0
        let fps = try await video.load(.nominalFrameRate)
        let videoCodec = try await codecString(video)

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let hasAudio = !audioTracks.isEmpty
        let audioCodec = hasAudio ? (try await codecString(audioTracks[0])) : ""

        return Media(
            originalName: url.lastPathComponent,
            path: url.path,
            duration: duration,
            width: Int(display.width.rounded()),
            height: Int(display.height.rounded()),
            fps: Double(fps),
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            hasAudio: hasAudio
        )
    }

    private static func codecString(_ track: AVAssetTrack) async throws -> String {
        let formats = try await track.load(.formatDescriptions)
        guard let f = formats.first else { return "" }
        return Geometry.fourCC(CMFormatDescriptionGetMediaSubType(f))
    }
}
