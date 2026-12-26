#if !os(watchOS)
import Foundation

/// A late transcription must neither erase typing nor be silently overwritten.
struct TextCorrection {
    private(set) var original: String
    var text: String

    init(_ original: String = "") {
        self.original = original
        text = original
    }

    static func differs(_ lhs: String, _ rhs: String) -> Bool {
        lhs != rhs && lhs.trimmingCharacters(in: .whitespacesAndNewlines) != rhs.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func needsReview(_ latest: String) -> Bool {
        Self.differs(original, latest) && Self.differs(text, latest)
    }

    mutating func receive(_ latest: String) {
        guard !Self.differs(text, original) || !Self.differs(text, latest) else { return }
        self = Self(latest)
    }

    mutating func reviewed(_ latest: String) {
        original = latest
    }
}
#endif
