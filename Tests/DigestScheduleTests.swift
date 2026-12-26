import XCTest
@testable import DayEchoCore

final class DigestScheduleTests: XCTestCase {
    private func archive(days: [String]) throws -> Archive {
        Archive(clips: try days.map {
            Clip(id: UUID().uuidString, start: try XCTUnwrap(Clock.parse($0 + " 12:10")),
                 duration: 0, origin: "手记", hasAudio: false, text: "示例")
        })
    }

    func testRecentMeansCalendarDaysEvenIfThereWereNoRecentEntries() throws {
        let now = try XCTUnwrap(Clock.parse("2026-12-26 21:31"))
        let old = try archive(days: ["2020-04-11", "2026-08-08", "2026-12-23"])
        XCTAssertEqual(Array(old.pendingDigests(now: now).suffix(3)), [])
    }

    func testRelaunchDoesNotGraduallySendOlderHistory() throws {
        let days = (1...9).map { "2026-12-0" + String($0) }
        var book = try archive(days: days)
        let now = try XCTUnwrap(Clock.parse("2026-12-09 21:31"))
        var sent = [String]()
        for _ in 0..<4 {
            for day in book.pendingDigests(now: now).suffix(3) {
                sent.append(day)
                book.entries[day] = JournalEntry(digest: Digest(journal: "日记", notes: [], tasks: [], plan: []),
                                                 ids: book.clips(on: day).map(\.id))
            }
        }
        XCTAssertEqual(sent, Array(days.suffix(3)))
        XCTAssertEqual(DigestRequest(day: days[0], clips: book.clips).clips.count, 1)
    }
}

extension DigestScheduleTests {
    func testExactMinuteMidnightAndNewYear() throws {
        let days = ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01"]
        let book = try archive(days: days)
        let before = try XCTUnwrap(Clock.parse("2026-12-31 22:14"))
        let start = try XCTUnwrap(Clock.parse("2026-12-31 22:15"))
        let next = try XCTUnwrap(Clock.parse("2027-01-01 00:00"))
        let schedule = DigestSchedule(minute: 22 * 60 + 15, scope: .recent)
        XCTAssertEqual(schedule.time, "22:15")
        XCTAssertEqual(schedule.nextStart(after: before), start)
        XCTAssertEqual(Clock.format(schedule.nextStart(after: start), "yyyy-MM-dd HH:mm"), "2027-01-01 22:15")
        XCTAssertEqual(book.pendingDigests(now: start.addingTimeInterval(-0.01), schedule: schedule), Array(days[0...2]))
        XCTAssertEqual(book.pendingDigests(now: start, schedule: schedule), Array(days[1...3]))
        XCTAssertEqual(book.pendingDigests(now: next, schedule: schedule), Array(days[1...3]))
        let today = DigestSchedule(minute: schedule.minute, scope: .today)
        XCTAssertEqual(book.pendingDigests(now: before, schedule: today), [])
        XCTAssertEqual(book.pendingDigests(now: start, schedule: today), ["2026-12-31"])
        XCTAssertEqual(book.pendingDigests(now: next, schedule: today), [])
        XCTAssertFalse(today.allows("2026-12-31", now: next))
        XCTAssertTrue(schedule.allows("2026-12-31", now: next))
        XCTAssertFalse(schedule.allows("invalid", now: start))
    }

    func testTimePreferenceIsLocalAndInvalidScopeDoesNotBroadenSharing() throws {
        let name = "DayEcho.ScheduleTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(DigestSchedule.read(in: defaults), .standard)
        for value in [0, 1, 42, 1080, 1439] {
            let setting = DigestSchedule(minute: value, scope: .today)
            setting.save(in: defaults)
            XCTAssertEqual(setting, DigestSchedule.read(in: defaults))
        }
        defaults.set(["minute": 1440, "scope": "unknown"], forKey: "digestSchedule")
        XCTAssertEqual(DigestSchedule.read(in: defaults).scope, .today)
        XCTAssertEqual(DigestSchedule.read(in: defaults).time, "21:30")
        XCTAssertFalse(defaults.bool(forKey:"evening"))
    }

    func testDaylightSavingGapAndRepeatedHour() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let spring = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 9)))
        let fall = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 9)))
        let gap = DigestSchedule(minute: 150, scope: .recent)
        let cutoff = gap.cutoff(on: spring, calendar: cal)
        XCTAssertEqual(cal.component(.hour, from: cutoff), 3)
        XCTAssertEqual(cal.component(.minute, from: cutoff), 0)
        let repeated = DigestSchedule(minute: 90, scope: .recent)
        let first = repeated.cutoff(on: fall, calendar: cal)
        XCTAssertEqual(first.timeIntervalSince(cal.startOfDay(for: fall)), 5400)
        XCTAssertEqual(repeated.window(at: first, calendar: cal), repeated.window(at: first.addingTimeInterval(3600), calendar: cal))
        for (instant, hours) in [(spring, 71.0), (fall, 73.0)] {
            let range = try XCTUnwrap(gap.window(at: instant, calendar: cal))
            XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), hours * 3600)
        }
    }
}
