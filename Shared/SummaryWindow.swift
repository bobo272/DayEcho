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

/// Only matching IDs cross back to the UI. A changed query, date, zone or archive
/// must hide all bulk actions on the previous result, even before the next task runs.
struct ScopeSearch: Equatable, Sendable {
    let day: String
    let query: String
    let revision: UInt
    var zone = TimeZone.current

    struct Result: Sendable {
        fileprivate let request: ScopeSearch
        fileprivate let ids: Set<String>
    }

    func find(in rows: [Clip]) -> Result? {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(SearchTerm.init)
        var ids = Set<String>()
        for (i, row) in rows.enumerated() {
            if i % 32 == 0, Task.isCancelled { return nil }
            if terms.allSatisfy({ $0.matches(row) }) { ids.insert(row.id) }
        }
        return Result(request: self, ids: ids)
    }

    /// nil means still searching. An empty array means no matches.
    func matches(_ rows: [Clip], using result: Result?) -> [Clip]? {
        if query.isEmpty { return rows }
        guard let result, result.request == self else { return nil }
        return rows.filter { result.ids.contains($0.id) }
    }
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
