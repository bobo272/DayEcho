#if !os(watchOS)
/// Times are seconds from the start of a single continuous recording.
enum ConversationFocus {
    struct Span: Codable, Equatable, Sendable {
        let start: Double
        let end: Double
    }

    struct Result: Equatable {
        let owner: [Span]
        let conversations: [Span]
    }

    static func group(_ matches: [Span], duration: Double) -> Result {
        // Clip before padding so a match entirely outside the recording adds no context.
        let valid = slices(matches, offset: 0, duration: duration).sorted { $0.start < $1.start }
        let owner = merged(valid, gap: 1)
        let context = owner.map { Span(start: max(0, $0.start - 30), end: min(duration, $0.end + 60)) }
        return Result(owner: owner, conversations: merged(context, gap: 0))
    }

    /// Intersect with one file and return local offsets, omitting zero-length boundary touches.
    static func slices(_ spans: [Span], offset: Double, duration: Double) -> [Span] {
        let limit = offset + duration
        guard offset >= 0, duration > 0, limit.isFinite, limit > offset else { return [] }
        return spans.compactMap { span in
            guard span.start.isFinite, span.end.isFinite, span.start < span.end,
                  span.start < limit, span.end > offset else { return nil }
            let start = max(0, span.start - offset)
            let end = span.end >= limit ? duration : min(duration, span.end - offset)
            return start < end ? Span(start: start, end: end) : nil
        }
    }

    private static func merged(_ sorted: [Span], gap: Double) -> [Span] {
        var result = [Span]()
        for span in sorted {
            if let last = result.last, span.start <= last.end + gap {
                result[result.count - 1] = Span(start: last.start, end: max(last.end, span.end))
            } else {
                result.append(span)
            }
        }
        return result
    }
}
#endif
