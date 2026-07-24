import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// The heart of rendering (native replacement for the ffmpeg filter graph).
///
/// Given an already-upright source frame, produce an output frame of exactly
/// `size`: layout geometry → color grade → watermark. Both the video exporter
/// and the still generator call this, so a still is faithful to the render.
enum RenderPipeline {
    static func render(
        source: CIImage,
        size: CGSize,
        mode: LayoutMode,
        grade: Grade,
        watermark: CIImage?,
        watermarkPosition: WatermarkPosition
    ) -> CIImage {
        let framed = geometry(source, size: size, mode: mode)
        var out = applyGrade(framed, grade: grade)
        if let wm = watermark {
            let margin = max(16, size.height * 0.03)
            out = overlay(wm, over: out, canvas: size, position: watermarkPosition, margin: margin)
        }
        return out.cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: Geometry

    private static func geometry(_ img: CIImage, size: CGSize, mode: LayoutMode) -> CIImage {
        switch mode {
        case .passthrough, .centerCrop:
            return fill(img, size: size)
        case .blurredPad:
            let bg = blurredBackground(img, size: size)
            let fg = fit(img, size: size)
            let dx = (size.width - fg.extent.width) / 2 - fg.extent.minX
            let dy = (size.height - fg.extent.height) / 2 - fg.extent.minY
            let centered = fg.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            return centered.composited(over: bg).cropped(to: CGRect(origin: .zero, size: size))
        }
    }

    /// Aspect-fill to `size` and center-crop; result extent = (0,0,size).
    private static func fill(_ img: CIImage, size: CGSize) -> CIImage {
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return img }
        let scale = max(size.width / e.width, size.height / e.height)
        let scaled = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let s = scaled.extent
        let x = s.minX + (s.width - size.width) / 2
        let y = s.minY + (s.height - size.height) / 2
        return scaled
            .cropped(to: CGRect(x: x, y: y, width: size.width, height: size.height))
            .transformed(by: CGAffineTransform(translationX: -x, y: -y))
    }

    /// Aspect-fit within `size`; result extent = (0,0, fittedW, fittedH).
    private static func fit(_ img: CIImage, size: CGSize) -> CIImage {
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return img }
        let scale = min(size.width / e.width, size.height / e.height)
        let scaled = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(
            by: CGAffineTransform(translationX: -scaled.extent.minX, y: -scaled.extent.minY)
        )
    }

    private static func blurredBackground(_ img: CIImage, size: CGSize) -> CIImage {
        let filled = fill(img, size: size)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = filled.clampedToExtent()
        blur.radius = Float(max(size.width, size.height) / 55.0)
        let blurred = (blur.outputImage ?? filled).cropped(to: CGRect(origin: .zero, size: size))
        // Slightly darken so the foreground reads clearly.
        let darken = CIFilter.colorControls()
        darken.inputImage = blurred
        darken.brightness = -0.05
        return (darken.outputImage ?? blurred).cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: Grade

    private static func applyGrade(_ img: CIImage, grade: Grade) -> CIImage {
        var cur = img

        let cc = CIFilter.colorControls()
        cc.inputImage = cur
        cc.saturation = grade.mono ? 0 : Float(grade.saturation)
        cc.contrast = Float(grade.contrast)
        cc.brightness = Float(grade.brightness)
        cur = cc.outputImage ?? cur

        if grade.gamma != 1.0 {
            let g = CIFilter.gammaAdjust()
            g.inputImage = cur
            g.power = Float(grade.gamma)
            cur = g.outputImage ?? cur
        }

        if grade.warmth != 0 {
            let t = CIFilter.temperatureAndTint()
            t.inputImage = cur
            t.neutral = CIVector(x: 6500, y: 0)
            // Higher target temperature = warmer (more orange).
            t.targetNeutral = CIVector(x: 6500 + grade.warmth * 1500, y: 0)
            cur = t.outputImage ?? cur
        }

        if grade.sharpen > 0 {
            let s = CIFilter.sharpenLuminance()
            s.inputImage = cur
            s.sharpness = Float(grade.sharpen)
            cur = s.outputImage ?? cur
        }

        return cur
    }

    // MARK: Watermark

    private static func overlay(
        _ wm: CIImage, over base: CIImage, canvas: CGSize,
        position: WatermarkPosition, margin: CGFloat
    ) -> CIImage {
        let w = wm.extent.width
        let h = wm.extent.height
        let (x, y) = origin(position, canvas: canvas, wm: CGSize(width: w, height: h), margin: margin)
        let placed = wm.transformed(
            by: CGAffineTransform(translationX: x - wm.extent.minX, y: y - wm.extent.minY)
        )
        return placed.composited(over: base)
    }

    /// Bottom-left origin (Core Image coordinate space).
    private static func origin(
        _ pos: WatermarkPosition, canvas: CGSize, wm: CGSize, margin m: CGFloat
    ) -> (CGFloat, CGFloat) {
        switch pos {
        case .topLeft: return (m, canvas.height - wm.height - m)
        case .topRight: return (canvas.width - wm.width - m, canvas.height - wm.height - m)
        case .bottomLeft: return (m, m)
        case .bottomRight: return (canvas.width - wm.width - m, m)
        case .center: return ((canvas.width - wm.width) / 2, (canvas.height - wm.height) / 2)
        case .bottomCenter: return ((canvas.width - wm.width) / 2, m)
        case .topCenter: return ((canvas.width - wm.width) / 2, canvas.height - wm.height - m)
        }
    }
}
