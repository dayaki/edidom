import Foundation

// MARK: - Transcript

struct TranscriptSegment: Codable, Hashable, Identifiable {
    var id: Int { idx }
    let idx: Int
    let start: Double
    let end: Double
    let text: String
}

// MARK: - Candidates

enum CandidateStatus: String, Codable, Hashable {
    case pending, accepted, rejected
}

struct Candidate: Identifiable, Hashable {
    let id = UUID()
    var start: Double
    var end: Double
    var score: Double
    var title: String
    var reason: String
    var status: CandidateStatus = .pending
    var order: Int = 0
}

// MARK: - Detection presets (native port of presets/*.yaml)

struct DetectionPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let prompt: String
    let minSeconds: Double
    let maxSeconds: Double
    let maxCandidates: Int
    let preRoll: Double
    let postRoll: Double
}

enum Presets {
    static let all: [DetectionPreset] = [
        DetectionPreset(
            id: "viral",
            name: "Viral / Short-form Moments",
            description: "Hooks, punchlines, hot takes, and emotional peaks with strong short-form potential.",
            prompt: """
            Find moments with the strongest potential to perform as standalone short-form
            clips (Reels / Shorts / TikTok). Prioritize:
            - A strong hook in the first few seconds (a bold claim, a question, a surprising statement).
            - Self-contained payoff — the clip makes sense without the surrounding context.
            - High emotional energy: humor, awe, controversy, a vulnerable admission, or a
              satisfying "aha" moment.
            - Quotable, punchy language a viewer would want to share or repeat.
            Avoid slow setups, rambling tangents, and moments that only land with prior context.
            """,
            minSeconds: 15, maxSeconds: 60, maxCandidates: 15, preRoll: 0.4, postRoll: 0.6
        ),
        DetectionPreset(
            id: "worship",
            name: "Prayer / Worship Moments",
            description: "Prayer, worship, and spiritually significant moments in a church service.",
            prompt: """
            This is a recording of a church service or sermon. Find the moments most worth
            clipping for a congregation or social channel. Prioritize:
            - Prayers: the pastor or congregation praying, altar calls, invitations to pray.
            - Worship and praise: sung worship, declarations of praise, congregational response.
            - Spiritually weighty teaching: a clear, quotable point of encouragement,
              conviction, or a scripture brought to life.
            - Emotional or communal peaks: testimony, breakthrough, corporate agreement ("Amen").
            Each clip should begin and end on a complete thought or a natural pause. Prefer
            moments that stand on their own and would edify someone watching in isolation.
            """,
            minSeconds: 30, maxSeconds: 120, maxCandidates: 12, preRoll: 1.0, postRoll: 1.5
        ),
    ]

    static func preset(_ id: String) -> DetectionPreset {
        all.first { $0.id == id } ?? all[0]
    }
}
