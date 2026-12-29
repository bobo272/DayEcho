import XCTest
@testable import DayEchoCore

final class AgendaTests: XCTestCase {
    let now = Clock.parse("2026-12-31 10:00")!
    private func entry(_ dates: [String?], plans: [String] = [], id: String = "a") -> JournalEntry {
        let tasks = dates.enumerated().map { Digest.Todo(title: "任务\($0.offset)", due: $0.element, sourceIDs: [id]) }
        let events = plans.map { Digest.Plan(title: "课程", start: $0, minutes: 30) }
        return JournalEntry(digest: .init(journal: "", notes: [], tasks: tasks, plan: events), ids: [id])
    }

    func testDueDateIsIndependentOfJournalDateAndRespectsMidnight() {
        let item = entry(["2026-12-31 10:00", "2027-01-01 00:00", "2027-01-02 00:00", nil,
                          "2026-12-30 15:00", "2026-12-31 09:59", "2026-12-31 23:59"])
        let archive = Archive(entries: ["2026-12-30": item])
        let groups = Agenda(archive, now: now).groups
        XCTAssertEqual(groups[.today]?.map(\.index), [0,6])
        XCTAssertEqual(groups[.overdue]?.map(\.index), [4,5])
        XCTAssertEqual(groups[.tomorrow]?.map(\.index), [1])
        XCTAssertEqual(groups[.later]?.map(\.index), [2])
        XCTAssertEqual(groups[.undated]?.map(\.index), [3])
        XCTAssertEqual(groups[.tomorrow]?.first?.origin, Clock.parse("2026-12-30 12:00"))
        let next = Agenda(archive, now: Clock.parse("2027-01-01 00:00")!).groups
        XCTAssertEqual(next[.today]?.map(\.index), [1])
        XCTAssertEqual(next[.tomorrow]?.map(\.index), [2])
        XCTAssertEqual(next[.overdue]?.map(\.index), [4,5,0,6])
    }

    func testTodayMixesDeadlinesAndDraftsWithDistinctKeysAndPreservesSavedFlag() throws {
        var item = entry(["2026-12-31 13:10"], plans: ["2026-12-31 11:00", "2026-12-31 13:10"])
        item.scheduled = [0]
        let old = entry([], plans: ["2026-12-30 18:00"])
        let archive = Archive(entries: ["2026-12-30": item, "2026-12-29": old])
        let rows = try XCTUnwrap(Agenda(archive, now: now).groups[.today])
        XCTAssertEqual(rows.map(\.isTask), [false,true,false])
        XCTAssertEqual(rows.map(\.done), [true,false,false])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        XCTAssertEqual(rows.map(\.day), Array(repeating: "2026-12-30", count: 3))
        XCTAssertTrue(Agenda(archive, now: Clock.parse("2027-01-01 01:00")!).groups[.today] == nil)
    }

    func testCompletedAndRestoredKeepTheirIdentity() {
        var journal = entry(["2026-12-29 09:00", nil])
        journal.completed = [0,1]
        var archive = Archive(entries: ["2026-12-29": journal])
        let groups = Agenda(archive, now: now).groups
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[.completed]?.map(\.index), [0,1])
        archive.entries["2026-12-29"]?.completed.remove(0)
        let updated = Agenda(archive, now: now).groups
        XCTAssertEqual(updated[.overdue]?.first?.id, groups[.completed]?.first?.id)
        XCTAssertEqual(updated[.completed]?.map(\.index), [1])
    }

    func testExcludedInputHidesOnlyItsOwnEntryAndOutdatedRowsAreFlagged() {
        let excluded = Clip(id: "a", start: now, duration: 0, origin: "手记", excludedFromSummary: true)
        var fresh = entry([nil], plans: ["2027-01-01 10:10"], id: "b")
        fresh.outdated = true
        let archive = Archive(clips: [excluded], entries: [
            "2026-12-30": entry([nil], plans: ["2026-12-31 13:00"]), "2026-12-31": fresh])
        let view = Agenda(archive, now: now)
        XCTAssertEqual(view.hiddenDays, 1)
        XCTAssertEqual(view.groups.count, 2)
        XCTAssertEqual(view.groups[.tomorrow]?.first?.outdated, true)
        XCTAssertEqual(view.groups[.undated]?.map(\.day), ["2026-12-31"])
    }

    func testRefreshFullyRebuildsChangedTasksAndReclassifiesUnchangedTimes() {
        var archive = Archive(entries: ["2026-12-30": entry(["2026-12-31 10:30", "2026-12-31 11:00", "2027-01-01 15:00"])])
        let previous = Agenda(archive, now: now)
        archive.entries["2026-12-30"]?.digest.tasks[1].due = "2027-01-02 12:00"
        archive.entries["2026-12-30"]?.completed = [2]
        let next = Agenda(archive, now: now.addingTimeInterval(3600), reusing: previous)
        XCTAssertEqual(next.groups[.overdue]?.map(\.index), [0])
        XCTAssertEqual(next.groups[.later]?.map(\.index), [1])
        XCTAssertEqual(next.groups[.completed]?.first?.displayTime, Clock.parse("2027-01-01 15:00"))
        XCTAssertTrue(Agenda(Archive(), now: now, reusing: next).groups.isEmpty)
    }

    func testMalformedDatesDoNotProduceInventedCalendarSlots() {
        var item = entry(["2027-02-29 13:00"], plans: ["2027-01-01", "2027-01-01 10:00"])
        item.digest.plan[1].minutes = -1
        let archive = Archive(entries: ["x": entry([nil]), "2026-12-31": item])
        let view = Agenda(archive, now: now)
        XCTAssertEqual(view.groups.count, 1)
        XCTAssertEqual(view.groups[.undated]?.count, 1)
    }

    func testUpcomingSkipsPastSavedAndOutdatedRowsAndUsesOnePerDay() {
        var item = entry(["2026-12-31 13:10", "2026-12-31 16:00", "2027-01-01 12:30"],
                         plans: ["2026-12-31 09:00", "2026-12-31 11:00", "2027-01-01 10:00"])
        item.scheduled = [1]
        var stale = entry(["2026-12-31 10:05"])
        stale.outdated = true
        let archive = Archive(entries: ["2026-12-30": item, "2026-12-29": stale])
        let rows = Agenda(archive, now: now).upcoming(at: now)
        XCTAssertEqual(rows.map(\.id), ["2026-12-30-task-0", "2026-12-30-plan-2"])
    }

    func testUpcomingCanShowLaterAppointmentButNeverAnExcludedSource() {
        let item = entry([nil], plans: ["2027-01-07 14:00"])
        var archive = Archive(clips: [Clip(id: "a", start: now, duration: 0, origin: "手记", text: "开会")],
                              entries: ["2026-12-31": item])
        XCTAssertEqual(Agenda(archive, now: now).upcoming(at: now).first?.time, Clock.parse("2027-01-07 14:00"))
        archive.clips[0].excludedFromSummary = true
        XCTAssertTrue(Agenda(archive, now: now).upcoming(at: now).isEmpty)
    }
}
