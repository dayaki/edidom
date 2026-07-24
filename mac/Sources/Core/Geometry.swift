import CoreGraphics
import CoreMedia
import Foundation

/// Dimension math shared by the exporter and the still generator.
enum Geometry {
    static func even(_ n: Int) -> Int {
        let m = max(2, n)
        return m - (m % 2)
    }

    /// Output dimensions for a layout given the source display size.
    static func targetDims(_ layout: LayoutDef, _ srcW: Int, _ srcH: Int) -> (Int, Int) {
        switch layout.aspect {
        case .fixed(let w, let h): return (even(w), even(h))
        case .source: return (even(srcW), even(srcH))
        }
    }

    /// Scale (w,h) down so the longest side <= maxDim, keeping aspect, even dims.
    static func scaleWithin(_ w: Int, _ h: Int, _ maxDim: Int) -> (Int, Int) {
        let longest = max(w, h)
        if longest <= maxDim { return (even(w), even(h)) }
        let r = Double(maxDim) / Double(longest)
        return (even(Int((Double(w) * r).rounded())), even(Int((Double(h) * r).rounded())))
    }

    /// Display size = coded size with the track's preferredTransform applied
    /// (so rotated iPhone footage reports portrait, not landscape).
    static func displaySize(natural: CGSize, transform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    /// Map a CMFormatDescription media subtype (a FourCC) to a friendly codec name.
    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [
            UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff), UInt8(code & 0xff),
        ]
        let raw = (String(bytes: bytes, encoding: .ascii) ?? "").trimmingCharacters(in: .whitespaces)
        switch raw {
        case "avc1", "avc3": return "h264"
        case "hvc1", "hev1": return "hevc"
        case "ap4h", "apcn", "apch", "apcs", "apco", "ap4x": return "prores"
        case "mp4v": return "mpeg4"
        default: return raw
        }
    }
}
