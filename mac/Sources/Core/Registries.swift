import Foundation

// MARK: - Layouts (geometry)

enum Aspect: Hashable {
    case fixed(w: Int, h: Int)
    case source
}

enum LayoutMode: Hashable {
    case blurredPad   // fill+blur background, fitted foreground centered (Reels/Shorts)
    case centerCrop   // fill the frame by cropping the center
    case passthrough  // keep source geometry
}

struct LayoutDef: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let aspect: Aspect
    let mode: LayoutMode
}

// MARK: - Styles (color grade + watermark)

/// A color grade expressed in Core Image terms. Defaults are a no-op.
struct Grade: Hashable {
    var saturation: Double = 1.0
    var contrast: Double = 1.0
    var brightness: Double = 0.0
    var gamma: Double = 1.0
    var mono: Bool = false
    var sharpen: Double = 0.0    // 0 = off; ~0.4–1.0 typical
    var warmth: Double = 0.0     // 0 = neutral; >0 warmer highlights
}

enum WatermarkPosition: Hashable {
    case topLeft, topRight, bottomLeft, bottomRight, center, bottomCenter, topCenter
}

struct WatermarkDef: Hashable {
    var text: String
    var position: WatermarkPosition = .bottomRight
    var fontSizeFrac: Double = 0.045
    var opacity: Double = 0.92
    var box: Bool = true
}

struct StyleDef: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let grade: Grade
    let watermark: WatermarkDef?
}

// MARK: - Registries (native replacement for the YAML files)

enum Registries {
    static let layouts: [LayoutDef] = [
        LayoutDef(
            id: "vertical_blur", name: "9:16 Blurred Pad",
            description: "Full frame letterboxed over a blurred, zoomed copy of itself. The classic Reels/Shorts look.",
            aspect: .fixed(w: 1080, h: 1920), mode: .blurredPad
        ),
        LayoutDef(
            id: "vertical_crop", name: "9:16 Center Crop",
            description: "Vertical frame filled by cropping into the center. Punchier for talking-head content.",
            aspect: .fixed(w: 1080, h: 1920), mode: .centerCrop
        ),
        LayoutDef(
            id: "square", name: "1:1 Square",
            description: "Square center-crop, feed-style.",
            aspect: .fixed(w: 1080, h: 1080), mode: .centerCrop
        ),
        LayoutDef(
            id: "original", name: "Original",
            description: "Keep the source geometry unchanged. Style and watermark still apply.",
            aspect: .source, mode: .passthrough
        ),
    ]

    static let styles: [StyleDef] = [
        StyleDef(
            id: "clean", name: "Clean",
            description: "No grade, no overlay. The original colors, just reframed.",
            grade: Grade(), watermark: nil
        ),
        StyleDef(
            id: "warm", name: "Warm Cinematic",
            description: "Warm, gently lifted grade with a touch more contrast and saturation.",
            grade: Grade(saturation: 1.12, contrast: 1.08, gamma: 1.02, warmth: 0.28), watermark: nil
        ),
        StyleDef(
            id: "mono", name: "Mono",
            description: "Desaturated black-and-white with lifted contrast for a moody, timeless feel.",
            grade: Grade(contrast: 1.15, gamma: 1.03, mono: true), watermark: nil
        ),
        StyleDef(
            id: "punch", name: "Punchy Viral",
            description: "High-contrast, vivid, slightly sharpened — the attention-grab short-form look.",
            grade: Grade(saturation: 1.28, contrast: 1.18, brightness: 0.02, sharpen: 0.8), watermark: nil
        ),
        StyleDef(
            id: "branded", name: "Branded (Warm + Watermark)",
            description: "Warm grade plus a text watermark in the corner.",
            grade: Grade(saturation: 1.10, contrast: 1.06, warmth: 0.18),
            watermark: WatermarkDef(text: "@edidom")
        ),
    ]

    static func layout(_ id: String) -> LayoutDef {
        layouts.first { $0.id == id } ?? layouts[0]
    }
    static func style(_ id: String) -> StyleDef {
        styles.first { $0.id == id } ?? styles[0]
    }
}
