import XCTest
@testable import DayEchoCore

final class CalendarDraftTests: XCTestCase {
    private let day = "2026-12-31"
    private let now = Clock.parse("2026-12-31 23:59")!
    private let plan = Digest.Plan(title: "核对星图", start: "2027-01-01 10:00", minutes: 30)
    private var archive: Archive {
        let clip = Clip(id: "a", start: now, duration: 0, origin: "手记", hasAudio: false, text: "星图")
        let entry = JournalEntry(digest: .init(journal: "", notes: [], tasks: [], plan: [plan]), ids: [clip.id])
        return Archive(clips: [clip], entries: [day: entry])
    }
    private var item: Appointment { .init(id: 0, day: day, plan: plan, start: Clock.parse(plan.start)!) }

    func testDraftStatusAndExactStartBoundary() {
        func state(_ p: Digest.Plan, at time: Date, saved: Bool = false, stale: Bool = false) -> CalendarDraft {
            .init(p, start: Clock.parse(p.start), saved: saved, outdated: stale, now: time)
        }
        XCTAssertEqual(state(plan, at: now), .upcoming)
        XCTAssertEqual(state(plan, at: item.start), .expired)
        XCTAssertEqual(state(plan, at: item.start.addingTimeInterval(61)), .expired)
        XCTAssertEqual(state(plan, at: now, stale: true), .needsReview)
        XCTAssertEqual(state(plan, at: now, saved: true, stale: true), .saved)
        XCTAssertEqual(state(plan, at: item.start, saved: true), .saved)
        for invalid in [Digest.Plan(title: "", start: plan.start, minutes: 20),
                        Digest.Plan(title: "   \n", start: plan.start, minutes: 20),
                        Digest.Plan(title: "x", start: plan.start, minutes: 0),
                        Digest.Plan(title: "x", start: plan.start, minutes: 481),
                        Digest.Plan(title: "x", start: "2027-02-29 12:00", minutes: 5)] {
            XCTAssertEqual(state(invalid, at: now), .invalid)
        }
    }

    func testChangingTimeDoesNotMutateDraftOrSaveIt() {
        let original = archive
        let later = item.start.addingTimeInterval(8)
        XCTAssertTrue(item.canPresent(in: original, at: item.start, now: now))
        XCTAssertFalse(item.canPresent(in: original, at: item.start, now: later))
        XCTAssertFalse(item.canPresent(in: original, at: later, now: later))
        XCTAssertTrue(item.canPresent(in: original, at: Appointment.suggestion(after: later), now: later))
        XCTAssertEqual(original.entries[day]?.digest.plan, [plan])
        XCTAssertEqual(original.entries[day]?.scheduled, [])
    }

    func testSuggestionsRollIntoTomorrowAndNeverStartNow() {
        let midnight = Clock.parse("2027-01-01 00:00")!
        XCTAssertEqual(Appointment.suggestion(after: now), midnight)
        XCTAssertEqual(Appointment.suggestion(after: midnight), Clock.parse("2027-01-01 00:15"))
        XCTAssertEqual(Appointment.suggestion(after: midnight.addingTimeInterval(899.9)),
                       Clock.parse("2027-01-01 00:15"))
    }

    func testChangedPrivateRemovedAndSavedSourcesDoNotReachEditor() {
        func rejected(_ change: (inout Archive) -> Void, line: UInt = #line) {
            var current = archive
            change(&current)
            XCTAssertFalse(item.canPresent(in: current, at: item.start, now: now), line: line)
        }
        rejected { $0.entries[day]?.scheduled.insert(0) }
        rejected { $0.entries[day]?.outdated = true }
        rejected { $0.entries[day]?.digest.plan[0].minutes = 50 }
        rejected { $0.entries[day]?.digest.plan.removeAll() }
        rejected { $0.entries[day] = nil }
        rejected { $0.entries[day]?.ids = [] }
        rejected { $0.entries[day]?.ids.append("missing") }
        rejected { $0.clips[0].excludedFromSummary = true }
        rejected { $0.clips = [] }
        var onlyNew = archive
        onlyNew.clips.append(.init(id: "other", start: now, duration: 0, origin: "手记", excludedFromSummary: true))
        XCTAssertTrue(item.canPresent(in: onlyNew, at: item.start, now: now))
        let moved = Appointment(id: 0, day: day, plan: plan, start: item.start.addingTimeInterval(3600))
        XCTAssertFalse(moved.canPresent(in: archive, at: moved.start, now: now))
    }
}
