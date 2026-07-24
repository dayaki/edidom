import Foundation

/// Parse/format clip timecodes. Accepts `SS`, `MM:SS`, or `HH:MM:SS`
/// (seconds may be fractional, e.g. `1:03.5`); formats back to the most
/// compact of `M:SS` / `H:MM:SS`.
enum Timecode {
    static func parse(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch parts.count {
        case 1:
            return Double(parts[0])
        case 2:
            guard let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
            return m * 60 + sec
        case 3:
            guard let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2])
            else { return nil }
            return h * 3600 + m * 60 + sec
        default:
            return nil
        }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
