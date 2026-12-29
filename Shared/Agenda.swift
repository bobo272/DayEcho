import Foundation

/// A local view of the existing journals, with no additional storage or calendar access.
struct Agenda {
    enum Group: Int, CaseIterable {
        case overdue, today, tomorrow, later, undated, completed
    }

    struct Row: Identifiable {
        enum Kind { case task(Digest.Todo), plan(Digest.Plan) }
        let day: String
        let origin: Date
        let index: Int
        let kind: Kind
        // Completed tasks are collapsed and sorted by source. Parse their dates only on display.
        let time: Date?
        var displayTime: Date? {
            if done, case .task(let task) = kind { return task.due.flatMap(Clock.parse) }
            return time
        }
        let done: Bool
        let outdated: Bool

        var isTask: Bool {
            if case .task = kind { return true }
            return false
        }
        var id: String { "\(day)-\(isTask ? "task" : "plan")-\(index)" }
    }

    private(set) var groups = [Group: [Row]]()
    private(set) var hiddenDays = 0

    /// Show one pending item per day. A saved calendar draft can have a different
    /// time in Calendar, so don't present its original time as an upcoming event.
    func upcoming(at now: Date) -> [Row] {
        func first(_ group: Group) -> Row? {
            groups[group]?.first {
                !$0.done && !$0.outdated && ($0.time ?? .distantPast) > now
            }
        }
        let near = [first(.today), first(.tomorrow)].compactMap { $0 }
        if near.isEmpty, let later = first(.later) { return [later] }
        return near
    }

    // Retain only timestamps still used by this sheet, never journal text or a disk index.
    private let zone = TimeZone.current
    private var dates = [String: Date]()

    init(_ archive: Archive, now: Date, reusing previous: Agenda? = nil) {
        let todayKey = Clock.day(now)
        guard let today = Clock.interval(todayKey),
              let tomorrow = Clock.interval(Clock.day(today.end)) else { return }
        let known = previous?.zone == zone ? previous?.dates : nil
        func parse(_ stamp: String) -> Date? {
            let value = dates[stamp] ?? known?[stamp] ?? Clock.parse(stamp)
            dates[stamp] = value
            return value
        }
        let excluded = Set(archive.clips.lazy.filter { !$0.participates }.map(\.id))
        func group(_ time: Date) -> Group {
            if time < today.end { return .today }
            return time < tomorrow.end ? .tomorrow : .later
        }
        for (day, entry) in archive.entries {
            if Task.isCancelled { return }
            guard let origin = parse(day + " 12:00") else { continue }
            guard excluded.isDisjoint(with: entry.ids) else {
                if !entry.digest.tasks.isEmpty || !entry.digest.plan.isEmpty { hiddenDays += 1 }
                continue
            }
            for (i, task) in entry.digest.tasks.enumerated() {
                let done = entry.completed.contains(i)
                let time = done ? nil : task.due.flatMap(parse)
                let section: Group
                if done { section = .completed }
                else if let time { section = time < now ? .overdue : group(time) }
                else { section = .undated }
                groups[section, default: []].append(Row(day: day, origin: origin, index: i, kind: .task(task),
                    time: time, done: done, outdated: entry.outdated == true))
            }
            for (i, plan) in entry.digest.plan.enumerated() {
                guard plan.start >= todayKey, let time = parse(plan.start), time >= today.start,
                      (1...480).contains(plan.minutes) else { continue }
                groups[group(time), default: []].append(Row(day: day, origin: origin, index: i, kind: .plan(plan),
                    time: time, done: entry.scheduled.contains(i), outdated: entry.outdated == true))
            }
        }
        for section in Group.allCases {
            groups[section]?.sort {
                if section == .completed, $0.day != $1.day { return $0.day > $1.day }
                if $0.time != $1.time { return ($0.time ?? .distantFuture) < ($1.time ?? .distantFuture) }
                if $0.day != $1.day { return $0.day > $1.day }
                if $0.isTask != $1.isTask { return $0.isTask }
                return $0.index < $1.index
            }
        }
    }
}
