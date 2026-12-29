#if !os(watchOS)
import Foundation

/// Presentation only. A filter never changes the journal's input or transfer consent.
struct DayTimeline {
    enum Period: String, CaseIterable {
        case day = "全天", night = "凌晨", morning = "上午", afternoon = "下午", evening = "晚上"

        init(hour: Int) {
            switch hour {
            case 0..<6: self = .night
            case 6..<12: self = .morning
            case 12..<18: self = .afternoon
            default: self = .evening
            }
        }
    }

    let rows: [Clip]
    private let folded: [Clip]
    var cardCount: Int { folded.count }
    private(set) var recordings: [String: PlaybackSeries] = [:]
    private let periods: [Period]
    private var totals: [Period: [RecordFilter: Int]] = [:]
    let waitingForMac: [Clip]
    let failedTranscripts: [Clip]

    /// Archive.clips(on:) already returns oldest first, including clips that share a timestamp.
    init(rows: [Clip], calendar: Calendar = .current) {
        self.rows = rows
        if let first = rows.first, rows.contains(where: { $0.previousClipID != nil }),
           let day = calendar.dateInterval(of: .day, for: first.start),
           Set(rows.map(\.id)).count == rows.count, let links = PlaybackSeries.Links(rows, day: day) {
            var covered = Set<String>()
            // Rows arrive sorted by start. Every successor is strictly later than its parent.
            for row in rows where !covered.contains(row.id) {
                guard let series = PlaybackSeries(startingAt: row.id, links: links) else { continue }
                recordings[row.id] = series
                covered.formUnion(series.rows.dropFirst().map(\.id))
            }
            folded = rows.filter { !covered.contains($0.id) }
        } else {
            folded = rows
        }
        waitingForMac = rows.filter(\.awaitingMac)
        failedTranscripts = rows.filter(\.failedTranscript)
        periods = rows.map { Period(hour: calendar.component(.hour, from: $0.start)) }
        for (row, period) in zip(rows, periods) {
            for kind in RecordFilter.allCases where kind.contains(row) {
                totals[.day, default: [:]][kind, default: 0] += 1
                totals[period, default: [:]][kind, default: 0] += 1
            }
        }
    }

    func count(_ period: Period = .day, _ kind: RecordFilter = .all) -> Int {
        totals[period]?[kind] ?? 0
    }

    func visible(period: Period, filter: RecordFilter, newestFirst: Bool, foldRecordings: Bool = false) -> [Clip] {
        let result: [Clip]
        if period == .day && filter == .all {
            result = foldRecordings ? folded : rows
        } else {
            result = zip(rows, periods).compactMap { row, part in
                (period == .day || part == period) && filter.contains(row) ? row : nil
            }
        }
        return newestFirst ? Array(result.reversed()) : result
    }
}
#endif
