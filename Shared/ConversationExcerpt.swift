#if !os(watchOS)
import Foundation

/// A short, read-only audition. Time adjacency alone never permits playing another file.
struct ConversationExcerpt: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let id: String
        let start, end: Double
    }

    static let limit = 15.0
    let parts: [Part]

    init?(id: String, span: ConversationFocus.Span, in rows: [Clip], analyzed: Set<String>) {
        guard span.start.isFinite, span.start >= 0, span.end.isFinite, span.end > span.start,
              var clip = rows.first(where: { $0.id == id }), clip.hasAudio, clip.origin == "Apple Watch",
              clip.duration.isFinite, span.start < clip.duration, clip.start.timeIntervalSince1970.isFinite,
              let day = Calendar.current.dateInterval(of: .day, for: clip.start),
              let links = PlaybackSeries.Links(rows, day: day) else { return nil }
        var remaining = min(Self.limit, span.end - span.start)
        var start = span.start
        var selected = [Part]()
        while remaining > 0.000001 {
            guard analyzed.contains(clip.id), UUID(uuidString: clip.id) != nil else { return nil }
            let length = min(clip.duration - start, remaining)
            selected.append(Part(id: clip.id, start: start, end: start + length))
            remaining -= length
            if remaining > 0.000001 {
                guard links.byID[clip.id] != nil, let next = links.successor(clip) else { return nil }
                clip = next
                start = 0
            }
        }
        guard !selected.isEmpty else { return nil }
        parts = selected
    }
}
#endif
