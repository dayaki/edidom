import SwiftUI

/// Renders a pixel-faithful still (media × layout × style at a time) off the
/// main actor and displays it, with a small in-memory cache so re-selecting the
/// same combo is instant. This is the instant "what does it look like" preview.
struct StillImageView: View {
    let media: Media
    let time: Double
    let layout: LayoutDef
    let style: StyleDef
    var maxDim: Int = 640

    @State private var image: NSImage?
    @State private var failed = false

    private var key: String {
        "\(media.path)|\(String(format: "%.2f", time))|\(layout.id)|\(style.id)|\(maxDim)"
    }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                VStack(spacing: 6) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    Text("preview unavailable").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        if let cached = StillCache.shared.image(for: key) {
            image = cached
            failed = false
            return
        }
        image = nil
        failed = false
        do {
            let rendered = try await StillRenderer.still(
                source: media.url, time: time, layout: layout, style: style, maxDim: maxDim
            )
            StillCache.shared.set(rendered, for: key)
            if !Task.isCancelled { image = rendered }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// Tiny NSImage cache keyed by (media, time, layout, style).
final class StillCache {
    static let shared = StillCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for key: String) -> NSImage? { cache.object(forKey: key as NSString) }
    func set(_ image: NSImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
}
