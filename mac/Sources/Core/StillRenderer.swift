import AVFoundation
import AppKit
import CoreImage
import Foundation

/// One frame at a given time, run through the same pipeline as the video
/// exporter — so the still preview is faithful to the eventual render.
enum StillRenderer {
    static func still(
        source: URL,
        time: Double,
        layout: LayoutDef,
        style: StyleDef,
        maxDim: Int = 640
    ) async throws -> NSImage {
        let asset = AVURLAsset(url: source)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError.noVideoTrack
        }
        let natural = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let display = Geometry.displaySize(natural: natural, transform: transform)

        let (fw, fh) = Geometry.targetDims(layout, Int(display.width.rounded()), Int(display.height.rounded()))
        let (ow, oh) = Geometry.scaleWithin(fw, fh, maxDim)
        let outSize = CGSize(width: ow, height: oh)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true  // frame comes back upright
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let clamped = max(0, min(time, max(0, duration - 0.05)))
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        let (cgImage, _) = try await generator.image(at: cmTime)

        // appliesPreferredTrackTransform gives an upright CGImage already.
        let upright = CIImage(cgImage: cgImage)
        let wmImage = style.watermark.flatMap {
            WatermarkRenderer.ciImage(for: $0, canvasHeight: outSize.height)
        }
        let output = RenderPipeline.render(
            source: upright, size: outSize, mode: layout.mode, grade: style.grade,
            watermark: wmImage, watermarkPosition: style.watermark?.position ?? .bottomRight
        )

        guard let outCG = VideoRenderer.ciContext.createCGImage(
            output, from: CGRect(origin: .zero, size: outSize)
        ) else {
            throw RenderError.stillFailed
        }
        return NSImage(cgImage: outCG, size: outSize)
    }
}
