import AppKit
import CoreImage
import Foundation

/// Renders a text watermark to a CIImage using AppKit text drawing (replaces
/// the Python/Pillow PNG). Result is composited over the frame by the pipeline.
enum WatermarkRenderer {
    private static var cache: [String: CIImage] = [:]

    static func ciImage(for wm: WatermarkDef, canvasHeight: CGFloat) -> CIImage? {
        guard !wm.text.isEmpty else { return nil }

        let fontSize = max(12, (canvasHeight * CGFloat(wm.fontSizeFrac)).rounded())
        let key = "\(wm.text)|\(fontSize)|\(wm.opacity)|\(wm.box)"
        if let hit = cache[key] { return hit }

        let font = NSFont.boldSystemFont(ofSize: fontSize)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(CGFloat(wm.opacity)),
        ]
        let text = NSAttributedString(string: wm.text, attributes: attrs)
        let textSize = text.size()
        let pad: CGFloat = wm.box ? max(6, fontSize * 0.35) : 0
        let w = ceil(textSize.width + pad * 2)
        let h = ceil(textSize.height + pad * 2)

        let image = NSImage(size: NSSize(width: w, height: h))
        image.lockFocus()
        if wm.box {
            NSColor.black.withAlphaComponent(0.3).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: w, height: h),
                xRadius: pad * 0.6, yRadius: pad * 0.6
            ).fill()
        }
        text.draw(at: NSPoint(x: pad, y: pad))
        image.unlockFocus()

        guard
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let cg = bitmap.cgImage
        else { return nil }

        let ci = CIImage(cgImage: cg)
        cache[key] = ci
        return ci
    }
}
