#if !os(watchOS)
import Foundation

extension ConversationFocus {
    /// Rows are in chronological order for one day. Only successful scans (including
    /// an empty match list) can contribute context to a neighboring file.
    static func project(rows: [Clip], hits: [String: [Span]]) -> [String: Result] {
        guard let date = rows.first?.start, date.timeIntervalSince1970.isFinite,
              let day = Calendar.current.dateInterval(of: .day, for: date),
              let links = PlaybackSeries.Links(rows, day: day) else { return [:] }
        var output = [String: Result]()
        for row in rows where output[row.id] == nil && hits[row.id] != nil {
            // Older, longer clips can be reviewed individually but cannot extend a playback chain.
            if links.byID[row.id] == nil, row.hasAudio, row.origin == "Apple Watch",
               row.start >= day.start, row.start < day.end, row.duration.isFinite, row.duration > 0 {
                output[row.id] = group(hits[row.id] ?? [], duration: row.duration)
                continue
            }
            var next = links.byID[row.id]
            var files = [(clip: Clip, offset: Double)]()
            var matches = [Span]()
            var duration = 0.0
            while let clip = next, let local = hits[clip.id] {
                files.append((clip, duration))
                for span in slices(local, offset: 0, duration: clip.duration) {
                    matches.append(Span(start: duration + span.start, end: duration + span.end))
                }
                duration += clip.duration
                next = links.successor(clip)
            }
            let result = group(matches, duration: duration)
            var owner = result.owner[...], context = result.conversations[...]
            for (clip, offset) in files {
                // The grouped spans are sorted and disjoint. Advance instead of
                // scanning the full recording again at each file boundary.
                func local(_ remaining: inout ArraySlice<Span>) -> [Span] {
                    remaining = remaining.drop { $0.end <= offset }
                    let overlaps = remaining.prefix { $0.start < offset + clip.duration }
                    return slices(Array(overlaps), offset: offset, duration: clip.duration)
                }
                output[clip.id] = Result(owner: local(&owner), conversations: local(&context))
            }
        }
        return output
    }
}
#endif
