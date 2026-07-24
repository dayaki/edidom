import Foundation

/// Transcript-based highlight detection via a direct call to the Anthropic
/// Messages API (no SDK, no backend). Structured output is forced with a tool
/// so the model returns clean JSON. The model returns SEGMENT INDICES into the
/// numbered transcript (not raw timestamps); we map them to seconds and pad.
enum Detection {
    struct DetectionError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let systemPrompt = """
    You are a video editor's assistant that finds the best highlight clips in a \
    transcript. You will be given a numbered, timestamped transcript and a set of \
    criteria. Identify the strongest self-contained moments that match the criteria.

    Return candidates as ranges of SEGMENT INDICES from the numbered list — never \
    invent timestamps. Each candidate must start and end on a complete thought. \
    Rank by how well it matches the criteria (score 0.0-1.0, 1.0 = perfect). Give \
    each a short punchy title and a one-sentence reason it was flagged.
    """

    static func detect(
        segments: [TranscriptSegment], preset: DetectionPreset, duration: Double,
        apiKey: String, model: String
    ) async throws -> [Candidate] {
        guard !segments.isEmpty else { return [] }

        let toolSchema: [String: Any] = [
            "name": "emit_candidates",
            "description": "Return the ranked highlight candidates.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "candidates": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "start_idx": ["type": "integer"],
                                "end_idx": ["type": "integer"],
                                "score": ["type": "number"],
                                "title": ["type": "string"],
                                "reason": ["type": "string"],
                            ],
                            "required": ["start_idx", "end_idx", "score", "title", "reason"],
                        ],
                    ]
                ],
                "required": ["candidates"],
            ],
        ]

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 8000,
            "system": systemPrompt,
            "messages": [["role": "user", "content": userPrompt(preset, segments)]],
            "tools": [toolSchema],
            "tool_choice": ["type": "tool", "name": "emit_candidates"],
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 120

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DetectionError(message: "No response from Anthropic API.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DetectionError(message: errorMessage(data, status: http.statusCode))
        }

        let raw = try parseCandidates(data)
        return mapToCandidates(raw, segments: segments, preset: preset, duration: duration)
    }

    // MARK: Prompt

    private static func userPrompt(_ preset: DetectionPreset, _ segments: [TranscriptSegment]) -> String {
        let numbered = segments
            .map { "[\($0.idx)] (\(timecode($0.start))) \($0.text)" }
            .joined(separator: "\n")
        return """
        # Criteria
        \(preset.prompt)

        # Constraints
        - Target clip length: roughly \(Int(preset.minSeconds))-\(Int(preset.maxSeconds)) seconds.
        - Return at most \(preset.maxCandidates) candidates, best first.
        - start_idx and end_idx are indices into the transcript below (inclusive).

        # Transcript
        \(numbered)
        """
    }

    private static func timecode(_ s: Double) -> String {
        let total = Int(s)
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    // MARK: Response parsing

    private struct RawCandidate {
        let startIdx: Int, endIdx: Int, score: Double, title: String, reason: String
    }

    private static func parseCandidates(_ data: Data) throws -> [RawCandidate] {
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let content = root["content"] as? [[String: Any]]
        else { throw DetectionError(message: "Unexpected API response shape.") }

        guard
            let toolUse = content.first(where: { ($0["type"] as? String) == "tool_use" }),
            let input = toolUse["input"] as? [String: Any],
            let list = input["candidates"] as? [[String: Any]]
        else { throw DetectionError(message: "Model did not return structured candidates.") }

        return list.compactMap { item in
            guard
                let s = item["start_idx"] as? Int,
                let e = item["end_idx"] as? Int
            else { return nil }
            let score = (item["score"] as? Double) ?? (item["score"] as? Int).map(Double.init) ?? 0
            return RawCandidate(
                startIdx: s, endIdx: e, score: score,
                title: (item["title"] as? String) ?? "",
                reason: (item["reason"] as? String) ?? ""
            )
        }
    }

    private static func mapToCandidates(
        _ raw: [RawCandidate], segments: [TranscriptSegment],
        preset: DetectionPreset, duration: Double
    ) -> [Candidate] {
        let n = segments.count
        var out: [Candidate] = []
        for c in raw {
            let si = max(0, min(c.startIdx, n - 1))
            let ei = max(si, min(c.endIdx, n - 1))
            let start: Double = max(0, segments[si].start - preset.preRoll)
            let end: Double = min(duration, segments[ei].end + preset.postRoll)
            if end <= start { continue }
            let roundedStart: Double = (start * 1000).rounded() / 1000
            let roundedEnd: Double = (end * 1000).rounded() / 1000
            let clampedScore: Double = max(0, min(1, c.score))
            let title = String(c.title.prefix(200))
            let reason = String(c.reason.prefix(500))
            out.append(Candidate(
                start: roundedStart, end: roundedEnd, score: clampedScore,
                title: title, reason: reason
            ))
        }
        out.sort { $0.score > $1.score }
        for i in out.indices { out[i].order = i }
        return out
    }

    private static func errorMessage(_ data: Data, status: Int) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = root["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return "Anthropic API error (\(status)): \(msg)"
        }
        return "Anthropic API error (HTTP \(status))."
    }
}
