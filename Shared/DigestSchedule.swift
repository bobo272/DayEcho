import Foundation

/// A local wall-clock time. No fixed time zone or 24-hour offset survives a clock change.
struct DigestSchedule: Equatable {
    enum Scope: String, CaseIterable {
        case today, recent
        var title: String { self == .today ? "仅当天" : "最近三天" }
    }
    static let standard = DigestSchedule(minute: 21 * 60 + 30, scope: .recent)
    let minute: Int
    let scope: Scope

    init(minute: Int, scope: Scope) {
        self.minute = (0..<1440).contains(minute) ? minute : 21 * 60 + 30
        self.scope = scope
    }

    private static let key = "digestSchedule"
    static func read(in defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.dictionary(forKey: key) else { return .standard }
        let scope = (data["scope"] as? String).flatMap(Scope.init(rawValue:)) ?? .today
        return Self(minute: data["minute"] as? Int ?? standard.minute, scope: scope)
    }
    func save(in defaults: UserDefaults = .standard) {
        defaults.set(["minute": minute, "scope": scope.rawValue], forKey: Self.key)
    }

    var time: String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    func cutoff(on date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date,
                      matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        ?? .distantFuture
    }

    func nextStart(after now: Date, calendar: Calendar = .current) -> Date {
        let today = cutoff(on: now, calendar: calendar)
        if today > now { return today }
        guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        else { return .distantFuture }
        return cutoff(on: next, calendar: calendar)
    }

    /// The three most recent due calendar dates, even when some are empty or already processed.
    func window(at now: Date, calendar: Calendar = .current) -> Range<Date>? {
        let due = now >= cutoff(on: now, calendar: calendar)
        guard due || scope == .recent else { return nil }
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: due ? 1 : 0, to: today),
              let start = calendar.date(byAdding: .day, value: scope == .recent ? -3 : -1, to: end),
              start < end else { return nil }
        return start..<end
    }

    func allows(_ day: String, now: Date = .now) -> Bool {
        guard let date = Clock.parse(day + " 12:00") else { return false }
        return window(at: now)?.contains(date) == true
    }
}
