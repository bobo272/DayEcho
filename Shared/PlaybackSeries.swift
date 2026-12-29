#if !os(watchOS)
import Foundation

/// Only explicit links from the Watch can join files. Time is a check, never the source of a link.
struct PlaybackSeries {
    let rows: [Clip]
    var ids: [String] { rows.map(\.id) }

    init?(around id: String, in clips: [Clip], calendar: Calendar = .current) {
        guard let target = clips.first(where: { $0.id == id }), target.origin == "Apple Watch", target.hasAudio,
              target.start.timeIntervalSince1970.isFinite,
              let day = calendar.dateInterval(of: .day, for: target.start) else { return nil }
        guard let links = Links(clips, day: day), var first = links.byID[id] else { return nil }
        while let key = first.previousClipID?.uuidString, let prior = links.byID[key],
              links.successor(prior)?.id == first.id { first = prior }
        var chain = [first]
        while let last = chain.last, let next = links.successor(last) { chain.append(next) }
        guard chain.count > 1 else { return nil }
        rows = chain
    }

    struct Links {
        private(set) var byID = [String: Clip]()
        private var children = [String: [String]]()

        init?(_ clips: [Clip], day: DateInterval) {
            for row in clips where row.start >= day.start && row.start < day.end &&
                row.origin == "Apple Watch" && row.hasAudio && row.duration > 0 && row.duration <= 300.35 {
                guard byID.updateValue(row, forKey: row.id) == nil else { return nil }
                if let previous = row.previousClipID {
                    children[previous.uuidString, default: []].append(row.id)
                }
            }
        }

        func successor(_ row: Clip) -> Clip? {
            guard let choices = children[row.id], choices.count == 1,
                  let next = byID[choices[0]], next.start > row.start,
                  abs(next.start.timeIntervalSince(row.start) - row.duration) <= 0.35 else { return nil }
            return next
        }
    }

    /// A late delivery cannot silently extend a queue that was enabled earlier.
    func next(after id: String, approved: [String]) -> Clip? {
        guard let index = approved.firstIndex(of: id), approved.indices.contains(index + 1),
              let live = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(live + 1),
              approved[index + 1] == rows[live + 1].id else { return nil }
        return rows[live + 1]
    }
}
#endif
