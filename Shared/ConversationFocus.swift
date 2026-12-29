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
        // One anchor at the first turn, even if the exchange continues in the next file.
        var exchanges = [Span]()
        var bookmarks = [Span]()

        func isMarked(_ span: Span) -> Bool {
            bookmarks.contains { $0.start < span.end && $0.end > span.start }
        }
    }

    static func group(_ matches: [Span], duration: Double, different: [Span] = []) -> Result {
        // Clip before padding so a match entirely outside the recording adds no context.
        let valid = slices(matches, offset: 0, duration: duration).sorted { $0.start < $1.start }
        let owner = merged(valid, gap: 1)
        let context = owner.map { Span(start: max(0, $0.start - 30), end: min(duration, $0.end + 60)) }
        let others = slices(different, offset: 0, duration: duration)
        return Result(owner: owner, conversations: merged(context, gap: 0), exchanges: exchanges(valid, others))
    }

    /// Two changes of speaker within earshot. "Different" is a temporary signal,
    /// never an identity. A lone remark, overlap or long silence is not enough.
    private static func exchanges(_ mine: [Span], _ different: [Span]) -> [Span] {
        guard !mine.isEmpty && !different.isEmpty else { return [] }
        struct Turn {
            var start, end: Double
            let mine: Bool
            var voiced: Double

            init(_ span: Span, mine: Bool) {
                start = span.start
                end = span.end
                self.mine = mine
                voiced = end - start
            }
        }
        var turns = mine.map { Turn($0, mine: true) }
        turns += different.map { Turn($0, mine: false) }
        turns.sort { $0.start < $1.start }

        var runs = [Turn]()
        for turn in turns {
            if let last = runs.last, last.mine == turn.mine && turn.start - last.end <= 0.55 {
                runs[runs.count - 1].voiced += max(0, turn.end - max(last.end, turn.start))
                runs[runs.count - 1].end = max(last.end, turn.end)
            } else {
                runs.append(turn)
            }
        }
        var recent = [Turn](), candidates = [Span]()
        for turn in runs where turn.voiced >= 0.6 {
            if let last = recent.last {
                if turn.start < last.end || turn.start - last.end > 4 {
                    recent.removeAll(keepingCapacity: true)
                } else if turn.mine == last.mine {
                    recent[recent.count - 1].end = turn.end
                    continue
                }
            }
            recent.append(turn)
            guard recent.count == 3 else { continue }
            let first = recent.removeFirst()
            // Don't turn an entire lecture into a conversation because of one question.
            if turn.start - first.end <= 30 {
                candidates.append(Span(start: max(first.start, first.end - 8), end: min(turn.end, turn.start + 8)))
            }
        }
        return merged(candidates, gap: 0)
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
