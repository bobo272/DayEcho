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
        self.init(startingAt: first.id, links: links)
    }

    /// Walk forward from an already identified head. A day can share one link index.
    init?(startingAt id: String, links: Links) {
        guard let first = links.byID[id] else { return nil }
        var chain = [first]
        while let last = chain.last, let next = links.successor(last) { chain.append(next) }
        guard chain.count > 1 else { return nil }
        rows = chain
    }

    var duration: TimeInterval { rows.reduce(0) { $0 + $1.duration } }
    var markCount: Int { rows.reduce(0) { $0 + $1.markedSeconds.count } }

    /// A priority request only covers pending files visible at the time of the tap.
    func pending(excluding activeID: String?) -> Set<String> {
        Set(rows.lazy.filter { $0.id != activeID && $0.awaitingTranscript }.map(\.id))
    }

    struct Mark: Identifiable, Equatable, Sendable {
        let clip: String
        let part: Int
        let point: Int
        let elapsed: Int
        let excerpt: String?
        let excluded: Bool
        var id: String { "\(clip)/\(point)" }
    }

    /// Only build snippets on opening the recording. The elapsed time is for display.
    /// Playback always uses the original file ID and the local mark.
    func marks() -> [Mark] {
        var result = [Mark]()
        var elapsed: TimeInterval = 0
        for (index, row) in rows.enumerated() {
            if Task.isCancelled { return [] }
            defer { elapsed += row.duration }
            let points = row.markedSeconds
            guard !points.isEmpty else { continue }
            let passages = row.passages()
            for point in points {
                result.append(.init(clip: row.id, part: index + 1, point: point,
                                    elapsed: Int(elapsed + Double(point)), excerpt: passages.nearMark(point),
                                    excluded: !row.participates))
            }
        }
        return result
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
