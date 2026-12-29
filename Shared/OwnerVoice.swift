#if !os(watchOS)
import Foundation

/// One normalized WeSpeaker template. Do not add this to Clip or Archive.
struct OwnerVoice: Codable, Sendable {
    let vector: [Float]

    static func normalized(_ values: [Float]) -> [Float]? {
        let norm = sqrt(values.reduce(Float.zero) { $0 + $1 * $1 })
        guard values.count == 256, norm.isFinite, norm > 1e-6 else { return nil }
        return values.map { $0 / norm }
    }

    // Reject inconsistent enrollment windows instead of learning a second person's voice.
    init?(examples: [[Float]]) {
        let valid = examples.compactMap(Self.normalized)
        guard valid.count >= 2, valid.count == examples.count,
              let mean = Self.normalized(valid.reduce(Array(repeating: Float.zero, count: 256)) {
                  zip($0, $1).map(+)
              }) else { return nil }
        vector = mean
        guard valid.allSatisfy({ matches($0) }),
              valid.allSatisfy({ sample in
                  valid.allSatisfy { other in
                      zip(sample, other).reduce(Float.zero) { $0 + $1.0 * $1.1 } >= 0.35
                  }
              }) else { return nil }
    }

    enum Match { case possibleOwner, different, uncertain }

    private static func similarity(_ a: [Float], _ b: [Float]) -> Float? {
        guard let x = normalized(a), let y = normalized(b) else { return nil }
        return zip(x, y).reduce(Float.zero) { $0 + $1.0 * $1.1 }
    }

    /// Cosine similarity is not a probability. Ambiguous voices don't count as replies.
    func compare(_ embedding: [Float]) -> Match {
        guard let score = Self.similarity(vector, embedding) else { return .uncertain }
        if score >= 0.60 { return .possibleOwner }
        return score <= 0.40 ? .different : .uncertain
    }

    func matches(_ embedding: [Float]) -> Bool {
        compare(embedding) == .possibleOwner
    }

    /// Keep the original segmentation unless the two halves also disagree with each other.
    func separate(_ first: [Float], _ second: [Float]) -> Bool {
        guard let a = Self.similarity(vector, first), let b = Self.similarity(vector, second),
              max(a, b) >= 0.65, min(a, b) <= 0.40, let between = Self.similarity(first, second)
        else { return false }
        return between <= 0.60
    }

    /// Test at most one natural pause per window. Require usable speech on both sides.
    static func splitIndex(_ spans: [ConversationFocus.Span]) -> Int? {
        let total = spans.reduce(0.0) { $0 + ($1.end - $1.start) }
        var elapsed = 0.0, best = 0.0
        var split: Int?
        for i in spans.indices.dropFirst() {
            let previous = spans[i - 1]
            elapsed += previous.end - previous.start
            let gap = spans[i].start - previous.end
            guard elapsed >= 1.5, total - elapsed >= 1.5, gap >= 0.10 else { continue }
            // Prefer a longer pause, then more balanced samples.
            let score = min(gap, 1.2) + 0.15 * min(elapsed, total - elapsed) / total
            if score > best { best = score; split = i }
        }
        return split
    }
}
#endif
