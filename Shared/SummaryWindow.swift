#if !os(watchOS)
import Foundation

/// Filter by the start of a recording. The exclusive upper bound keeps adjacent
/// classes separate, even when a clip starts exactly on the hour.
struct SummaryWindow: Equatable {
    let start: Date
    let end: Date
    let day: DateInterval

    init?(from start: Date, until end: Date, in day: DateInterval) {
        guard start >= day.start, start < day.end, end > start, end <= day.end else { return nil }
        self.start = start
        self.end = end
        self.day = day
    }

    init?(from start: Date, minutes: Int, in day: DateInterval) {
        guard minutes > 0 else { return nil }
        self.init(from: start, until: min(day.end, start.addingTimeInterval(Double(minutes) * 60)), in: day)
    }

    var label: String {
        let limit = end == day.end ? "24:00" : Clock.time(end)
        return Clock.time(start) + " – " + limit
    }

    func contains(_ clip: Clip) -> Bool { start <= clip.start && clip.start < end }
}

/// A bulk decision is valid only for the list displayed when the user made it.
/// Keeping matches is subtractive. An earlier exclusion cannot turn into an opt-in.
struct ScopeDecision {
    enum Kind { case include, keep }
    let kind: Kind
    let ids: Set<String>
    let kept: Int
    private let snapshot: [Clip]

    init?(_ kind: Kind, matches: [Clip], in rows: [Clip]) {
        guard !matches.isEmpty else { return nil }
        let visible = Set(matches.map(\.id))
        let current = Set(rows.lazy.filter(\.participates).map(\.id))
        let all = Set(rows.map(\.id))
        guard visible.count == matches.count, all.count == rows.count, visible.isSubset(of: all) else { return nil }
        let retained = current.intersection(visible)
        switch kind {
        case .keep:
            guard !retained.isEmpty else { return nil }
            ids = current.subtracting(visible)
        case .include:
            ids = visible.subtracting(current)
        }
        guard !ids.isEmpty else { return nil }
        self.kind = kind
        kept = retained.count
        snapshot = rows
    }

    /// Only the exact inverse of keeping matches can be offered for confirmation.
    /// A new transfer, correction or privacy change invalidates that offer.
    var restoration: ScopeDecision? {
        guard kind == .keep else { return nil }
        var expected = snapshot
        for i in expected.indices where ids.contains(expected[i].id) {
            expected[i].excludedFromSummary = true
        }
        return ScopeDecision(.include, matches: expected.filter { ids.contains($0.id) }, in: expected)
    }

    func stillCurrent(_ rows: [Clip]) -> Bool {
        rows == snapshot && zip(rows, snapshot).allSatisfy { $0.text.utf8.elementsEqual($1.text.utf8) }
    }
}
#endif
