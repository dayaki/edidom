import AVFoundation
import CoreImage
import Foundation

enum RenderQuality {
    case preview  // smaller render size, fast
    case final    // full layout dimensions
}

/// AVAssetExportSession is not Sendable; its cancel/progress/status members are
/// nonetheless thread-safe. This box lets us pass it into @Sendable closures.
private final class ExportBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
}

/// Renders clips through a layout + style to a file, entirely with AVFoundation
/// + Core Image (no ffmpeg). Trim/concat → composition, look → per-frame Core
/// Image via AVVideoComposition, encode → AVAssetExportSession (VideoToolbox).
enum VideoRenderer {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])
    static let previewMaxDim = 854

    static func renderSize(layout: LayoutDef, display: CGSize, quality: RenderQuality) -> CGSize {
        let (w, h) = Geometry.targetDims(layout, Int(display.width.rounded()), Int(display.height.rounded()))
        switch quality {
        case .final:
            return CGSize(width: w, height: h)
        case .preview:
            let (pw, ph) = Geometry.scaleWithin(w, h, previewMaxDim)
            return CGSize(width: pw, height: ph)
        }
    }

    /// Export a single trimmed clip.
    @MainActor
    static func export(
        source: URL, start: Double, end: Double,
        layout: LayoutDef, style: StyleDef, quality: RenderQuality,
        to outURL: URL, onProgress: @escaping (Double) -> Void
    ) async throws {
        try await render(
            source: source,
            ranges: [(max(0, start), max(start + 0.05, end))],
            layout: layout, style: style, quality: quality, to: outURL, onProgress: onProgress
        )
    }

    /// Render one or more source time ranges (in order) through layout+style into
    /// a single output. One range = a trimmed clip; many = a compilation.
    @MainActor
    static func render(
        source: URL, ranges: [(Double, Double)],
        layout: LayoutDef, style: StyleDef, quality: RenderQuality,
        to outURL: URL, onProgress: @escaping (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError.noVideoTrack
        }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let natural = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let display = Geometry.displaySize(natural: natural, transform: transform)
        let outSize = renderSize(layout: layout, display: display, quality: quality)

        let composition = AVMutableComposition()
        guard let compV = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw RenderError.exportInit }
        let compA = aTrack != nil
            ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        var cursor = CMTime.zero
        for (start, end) in ranges {
            let s = CMTime(seconds: max(0, start), preferredTimescale: 600)
            let e = CMTime(seconds: max(start + 0.05, end), preferredTimescale: 600)
            let range = CMTimeRange(start: s, end: e)
            try compV.insertTimeRange(range, of: vTrack, at: cursor)
            if let aTrack, let compA {
                try? compA.insertTimeRange(range, of: aTrack, at: cursor)
            }
            cursor = cursor + range.duration
        }

        let videoComposition = makeVideoComposition(
            for: composition, transform: transform, outSize: outSize, layout: layout, style: style
        )

        try await runExport(
            composition, videoComposition: videoComposition, quality: quality,
            to: outURL, onProgress: onProgress
        )
    }

    // MARK: Shared building blocks

    static func makeVideoComposition(
        for composition: AVMutableComposition, transform: CGAffineTransform,
        outSize: CGSize, layout: LayoutDef, style: StyleDef
    ) -> AVMutableVideoComposition {
        let wmImage = style.watermark.flatMap {
            WatermarkRenderer.ciImage(for: $0, canvasHeight: outSize.height)
        }
        let wmPosition = style.watermark?.position ?? .bottomRight
        let mode = layout.mode
        let grade = style.grade
        let ctx = ciContext

        let vc = AVMutableVideoComposition(asset: composition) { request in
            let upright = request.sourceImage.transformed(by: transform)
            let atOrigin = upright.transformed(
                by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY)
            )
            let output = RenderPipeline.render(
                source: atOrigin, size: outSize, mode: mode, grade: grade,
                watermark: wmImage, watermarkPosition: wmPosition
            )
            request.finish(with: output, context: ctx)
        }
        vc.renderSize = outSize
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        return vc
    }

    static func runExport(
        _ composition: AVMutableComposition, videoComposition: AVMutableVideoComposition,
        quality: RenderQuality, to outURL: URL, onProgress: @escaping (Double) -> Void
    ) async throws {
        let preset = quality == .preview
            ? AVAssetExportPresetMediumQuality
            : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
            throw RenderError.exportInit
        }
        session.videoComposition = videoComposition
        session.outputURL = outURL
        session.outputFileType = .mp4
        try? FileManager.default.removeItem(at: outURL)

        let box = ExportBox(session)
        try await withTaskCancellationHandler {
            let progressLoop = Task { @MainActor in
                while !Task.isCancelled {
                    onProgress(Double(box.session.progress))
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously { cont.resume() }
            }
            progressLoop.cancel()

            switch box.session.status {
            case .completed:
                onProgress(1.0)
            case .cancelled:
                throw CancellationError()
            default:
                throw RenderError.exportFailed(box.session.error?.localizedDescription ?? "unknown error")
            }
        } onCancel: {
            box.session.cancelExport()
        }
    }
}
