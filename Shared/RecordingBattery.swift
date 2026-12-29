#if !os(watchOS)
import Foundation

/// Compare observed battery changes over similar durations. Never extrapolate a runtime.
struct RecordingBattery {
    struct Sample: Identifiable {
        let id: UUID
        let date: Date
        let duration: TimeInterval
        let start, end: Int
        var drop: Int { start - end }
    }

    struct Group {
        fileprivate(set) var samples = [Sample]()
        var medianDrop: Double? {
            guard samples.count >= 3 else { return nil }
            let sorted = samples.map(\.drop).sorted()
            let middle = sorted.count / 2
            return Double(sorted[(sorted.count - 1) / 2] + sorted[middle]) / 2
        }
    }

    let minutes: ClosedRange<Int>
    private(set) var speech = Group(), continuous = Group()
    private(set) var stopped = 0, missingReadings = 0

    init(_ reports: [RecordingSession], around limit: RecordingLimit, now: Date = .now,
         calendar: Calendar = .current) {
        let goal = limit.rawValue
        minutes = limit == .manual ? 0...0 : max(30, goal - 5)...(goal + 5)
        guard limit != .manual,
              let first = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) else { return }
        let durations = Double(minutes.lowerBound * 60)...Double(minutes.upperBound * 60)
        var seen = Set<UUID>()
        for row in reports.sorted(by: { $0.startedAt > $1.startedAt }) {
            guard row.valid, row.startedAt >= first, row.startedAt.addingTimeInterval(row.elapsed) <= now,
                  durations.contains(row.elapsed), seen.insert(row.id).inserted else { continue }
            guard row.reason == "手动结束" || row.reason == "到时停止" else { stopped += 1; continue }
            guard row.batteryOnly == true, let start = row.startPercent, let end = row.endPercent,
                  start >= end else { missingReadings += 1; continue }
            let sample = Sample(id: row.id, date: row.startedAt, duration: row.elapsed, start: start, end: end)
            if row.continuous { continuous.samples.append(sample) } else { speech.samples.append(sample) }
        }
    }
}
#endif
