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
    private let periods: [Period]
    private var totals: [Period: [RecordFilter: Int]] = [:]
    let waitingForMac: [Clip]
    let failedTranscripts: [Clip]

    /// Archive.clips(on:) already returns oldest first, including clips that share a timestamp.
    init(rows: [Clip], calendar: Calendar = .current) {
        self.rows = rows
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

    func visible(period: Period, filter: RecordFilter, newestFirst: Bool) -> [Clip] {
        let result: [Clip]
        if period == .day && filter == .all {
            result = rows
        } else {
            result = zip(rows, periods).compactMap { row, part in
                (period == .day || part == period) && filter.contains(row) ? row : nil
            }
        }
        return newestFirst ? Array(result.reversed()) : result
    }
}
#endif
