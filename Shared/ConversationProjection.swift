#if !os(watchOS)
import Foundation

extension ConversationFocus {
    /// Bookmarks store the whole second containing the tap, including fractional speech starts.
    private static func marks(_ clip: Clip, offset: Double) -> [Span] {
        clip.markedSeconds.map {
            Span(start: offset + Double($0), end: offset + min(Double($0) + 1, clip.duration))
        }
    }

    /// Rows are in chronological order for one day. Only successful scans (including
    /// an empty match list) can contribute context to a neighboring file.
    static func project(rows: [Clip], hits: [String: [Span]], different: [String: [Span]] = [:]) -> [String: Result] {
        guard let date = rows.first?.start, date.timeIntervalSince1970.isFinite,
              let day = Calendar.current.dateInterval(of: .day, for: date),
              let links = PlaybackSeries.Links(rows, day: day) else { return [:] }
        var output = [String: Result]()
        for row in rows where output[row.id] == nil && hits[row.id] != nil {
            // Older, longer clips can be reviewed individually but cannot extend a playback chain.
            if links.byID[row.id] == nil, row.hasAudio, row.origin == "Apple Watch",
               row.start >= day.start, row.start < day.end, row.duration.isFinite, row.duration > 0 {
                output[row.id] = group(hits[row.id] ?? [], duration: row.duration, different: different[row.id] ?? [])
                output[row.id]?.bookmarks = marks(row, offset: 0)
                continue
            }
            var next = links.byID[row.id]
            var files = [(clip: Clip, offset: Double)]()
            var matches = [Span](), others = [Span]()
            var duration = 0.0
            while let clip = next, let local = hits[clip.id] {
                files.append((clip, duration))
                for span in slices(local, offset: 0, duration: clip.duration) {
                    matches.append(Span(start: duration + span.start, end: duration + span.end))
                }
                for span in slices(different[clip.id] ?? [], offset: 0, duration: clip.duration) {
                    others.append(Span(start: duration + span.start, end: duration + span.end))
                }
                duration += clip.duration
                next = links.successor(clip)
            }
            let result = group(matches, duration: duration, different: others)
            var owner = result.owner[...], context = result.conversations[...]
            var exchanges = result.exchanges[...]
            var bookmarks = files.flatMap { marks($0.clip, offset: $0.offset) }[...]
            for (clip, offset) in files {
                // The grouped spans are sorted and disjoint. Advance instead of
                // scanning the full recording again at each file boundary.
                func local(_ remaining: inout ArraySlice<Span>, through duration: Double) -> [Span] {
                    remaining = remaining.drop { $0.end <= offset }
                    let overlaps = remaining.prefix { $0.start < offset + duration }
                    return slices(Array(overlaps), offset: offset, duration: duration)
                }
                let here = exchanges.prefix { $0.start < offset + clip.duration }
                let anchors = here.map { Span(start: $0.start - offset, end: $0.end - offset) }
                exchanges = exchanges.dropFirst(here.count)
                // An exchange belongs to its first file, but its bookmark can be in the reply.
                let limit = max(clip.duration, anchors.last?.end ?? 0)
                output[clip.id] = Result(owner: local(&owner, through: clip.duration),
                                         conversations: local(&context, through: clip.duration), exchanges: anchors,
                                         bookmarks: local(&bookmarks, through: limit))
            }
        }
        return output
    }
}
#endif
