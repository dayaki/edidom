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

/// Renders a trimmed clip through a layout + style to a file, entirely with
/// AVFoundation + Core Image (no ffmpeg). Trim → composition, look → per-frame
/// Core Image via AVVideoComposition, encode → AVAssetExportSession (VideoToolbox).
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

    @MainActor
    static func export(
        source: URL,
        start: Double,
        end: Double,
        layout: LayoutDef,
        style: StyleDef,
        quality: RenderQuality,
        to outURL: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError.noVideoTrack
        }
        let natural = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let display = Geometry.displaySize(natural: natural, transform: transform)
        let outSize = renderSize(layout: layout, display: display, quality: quality)

        // Trim into a composition (timeline resets to 0).
        let composition = AVMutableComposition()
        let startTime = CMTime(seconds: max(0, start), preferredTimescale: 600)
        let endTime = CMTime(seconds: max(start + 0.05, end), preferredTimescale: 600)
        let range = CMTimeRange(start: startTime, end: endTime)

        guard let compV = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw RenderError.exportInit }
        try compV.insertTimeRange(range, of: vTrack, at: .zero)

        if let aTrack = try await asset.loadTracks(withMediaType: .audio).first {
            if let compA = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
            ) {
                try? compA.insertTimeRange(range, of: aTrack, at: .zero)
            }
        }

        // Per-frame Core Image pipeline.
        let wmImage = style.watermark.flatMap {
            WatermarkRenderer.ciImage(for: $0, canvasHeight: outSize.height)
        }
        let wmPosition = style.watermark?.position ?? .bottomRight
        let mode = layout.mode
        let grade = style.grade
        let ctx = ciContext

        let videoComposition = AVMutableVideoComposition(
            asset: composition
        ) { request in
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
        videoComposition.renderSize = outSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)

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

        // AVAssetExportSession isn't Sendable, but cancelExport()/progress/status
        // are safe to touch from any thread; box it so the cancellation handler
        // and progress loop can hold it without a data race.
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
