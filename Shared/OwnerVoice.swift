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

    /// Conservative initial cosine threshold, not a probability or identity check.
    func matches(_ embedding: [Float]) -> Bool {
        guard let voice = Self.normalized(vector), let sample = Self.normalized(embedding) else { return false }
        return zip(voice, sample).reduce(Float.zero) { $0 + $1.0 * $1.1 } >= 0.60
    }
}
#endif
