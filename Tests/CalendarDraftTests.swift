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

    func testOtherDraftMustActuallyOverlapAndTheCurrentDraftNeverCounts() {
        var copy = archive
        XCTAssertNil(item.overlap(in: copy, at: item.start))
        for (time, expected) in [("09:30", false), ("09:31", true), ("10:00", true),
                                 ("10:29", true), ("10:30", false), ("25:30", false)] {
            let other = Digest.Plan(title: "组会", start: "2027-01-01 " + time, minutes: 30)
            copy.entries[day]?.digest.plan = [plan, other]
            let hit = item.overlap(in: copy, at: item.start)
            XCTAssertEqual(hit != nil, expected, time)
            if expected {
                XCTAssertEqual(hit?.title, "组会")
                XCTAssertEqual(hit?.duplicate, false)
            }
        }
        // Compare the proposed slot, including a move across New Year's Eve.
        let early = Digest.Plan(title: "跨年观测", start: "2027-01-01 00:05", minutes: 15)
        copy.entries[day]?.digest.plan = [plan, early]
        XCTAssertNil(item.overlap(in: copy, at: item.start))
        XCTAssertEqual(item.overlap(in: copy, at: now)?.title, early.title)
    }

    private func repeatedEvent() -> Archive {
        var copy = archive
        let earlier = Clip(id: "b", start: now.addingTimeInterval(-86400), duration: 0,
                           origin: "手记", hasAudio: false, text: "元旦十点一起核对星图。")
        copy.clips.append(earlier)
        var other = plan
        other.evidence = .init(sourceID: earlier.id, quote: "元旦十点一起核对星图")
        copy.entries["2026-12-30"] = JournalEntry(
            digest: .init(journal: "", notes: [], tasks: [], plan: [other]), ids: [earlier.id], scheduled: [0])
        return copy
    }

    func testPreviousSaveAndExactRepeatOutrankAnotherSuggestion() throws {
        var copy = repeatedEvent()
        let third = "2026-12-29"
        copy.entries[third] = copy.entries["2026-12-30"]
        copy.entries[third]?.scheduled = []
        let hit = try XCTUnwrap(item.overlap(in: copy, at: item.start))
        XCTAssertTrue(hit.saved && hit.duplicate)
        XCTAssertEqual(hit.day, "2026-12-30")
        copy.entries["2026-12-30"]?.digest.plan[0].minutes = 15
        let repeatOnly = try XCTUnwrap(item.overlap(in: copy, at: item.start))
        XCTAssertEqual(repeatOnly.day, third)
        XCTAssertTrue(repeatOnly.duplicate)
        XCTAssertFalse(repeatOnly.saved)
        XCTAssertNil(item.overlap(in: copy, at: item.start.addingTimeInterval(1800)))
        XCTAssertEqual(copy.entries[day]?.scheduled, [])
    }

    func testPrivateOutdatedMissingAndChangedEvidenceNeverSurfaceInWarnings() {
        let old = "2026-12-30"
        func hidden(_ update: (inout Archive) -> Void, line: UInt = #line) {
            var copy = repeatedEvent()
            update(&copy)
            XCTAssertNil(item.overlap(in: copy, at: item.start), line: line)
        }
        hidden { $0.entries[old]?.outdated = true }
        hidden { $0.entries[old]?.ids.append("missing") }
        hidden { $0.entries[old]?.ids = ["a"] }
        hidden { $0.clips[1].excludedFromSummary = true }
        hidden { $0.clips[1].text = "地点和时间待定。" }
        hidden { $0.clips.removeLast() }
        hidden { $0.entries[old]?.digest.plan[0].minutes = 0 }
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
