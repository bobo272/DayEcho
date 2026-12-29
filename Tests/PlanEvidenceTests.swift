import XCTest
@testable import DayEchoCore

final class PlanEvidenceTests: XCTestCase {
    typealias Plan = Digest.Plan
    let day = "2026-12-31"
    let id = UUID().uuidString
    let quote = "下周三下午四点试灯"
    var clip: Clip {
        Clip(id: id, start: Clock.parse(day + " 09:00")!, duration: 120, origin: "Apple Watch",
             text: "请确认\(quote)，地点在东门。下午四点试灯。")
    }
    func event(_ start: String, _ minutes: Int = 30) -> Plan {
        Plan(title: "试灯", start: start, minutes: minutes, evidence: .init(sourceID: id, quote: quote))
    }
    func digest(_ plans: [Plan]) -> Digest {
        Digest(journal: "布展", notes: [], tasks: [], plan: plans)
    }
    func vetted(_ plans: [Plan], clips: [Clip]? = nil) -> [Plan] {
        digest(plans).vetted(against: DigestRequest(day: day, clips: clips ?? [clip])).plan
    }

    func testCitedEventsMayStartTodayOrLaterAndFinishExactlyAtMidnight() {
        let today = event(day + " 11:00")
        let future = event("2027-01-06 23:30")
        XCTAssertEqual(vetted([future, event("2026-12-30 11:00"), event("2027-01-01 23:31"),
                               today, event("2027-01-06 23:35"), future, event("2027-02-29 09:00")]),
                       [today, future])
    }

    func testUncitedLegacyPlansStillRequireTomorrow() throws {
        let json = #"{"title":"讨论","start":"2027-01-01 09:00","minutes":30}"#
        let legacy = try JSONDecoder().decode(Plan.self, from: Data(json.utf8))
        XCTAssertNil(legacy.evidence)
        var wrong = legacy
        for time in [day + " 12:00", "2027-01-03 13:00", "2027-01-01 23:45"] {
            wrong.start = time
            XCTAssertEqual(vetted([legacy, wrong]), [legacy])
        }
    }

    func testEvidenceHasPriorityAndInvalidQuotesDoNotBlockSuggestions() {
        let fixed = event("2027-01-01 09:30")
        let clash = Plan(title: "散步", start: "2027-01-01 09:00", minutes: 40)
        let gap = Plan(title: "看书", start: "2027-01-01 09:10", minutes: 20)
        var invalid = event("2027-01-01 09:15")
        invalid.evidence?.quote = "虚构的依据"
        let after = Plan(title: "复习", start: "2027-01-01 10:00", minutes: 30)
        XCTAssertEqual(vetted([after, clash, gap, invalid, fixed, event("2027-01-01 09:45")]), [gap, fixed, after])
    }

    func testQuoteMustAppearInItsApprovedSource() {
        let plan = event("2027-01-01 10:00")
        var other = clip
        other.id = UUID().uuidString
        var original = clip
        original.text = "没有约定"
        XCTAssertTrue(vetted([plan], clips: [other, original]).isEmpty)
        original = clip
        original.excludedFromSummary = true
        XCTAssertTrue(vetted([plan], clips: [other, original]).isEmpty)
        original.excludedFromSummary = false
        original.start = Clock.parse("2027-01-01 10:00")!
        XCTAssertTrue(vetted([plan], clips: [other, original]).isEmpty)
    }

    func testExactUTF8AndScalarLength() {
        func matches(_ quote: String, in text: String? = nil) -> Bool {
            Plan.Evidence(sourceID: id, quote: quote).matches(text ?? quote)
        }
        XCTAssertFalse(matches("咖啡馆é", in: "咖啡馆e\u{301}"))
        XCTAssertTrue(matches("a\u{301}bc"))
        XCTAssertTrue(matches(String(repeating: "💡", count: 160)))
        for invalid in ["abc", " 约好时间", "约好时间\n", String(repeating: "💡", count: 161)] {
            XCTAssertFalse(matches(invalid))
        }
    }

    func testLocationNeedsConsentAndTheExactCurrentQuote() throws {
        let time = "2027-01-06 16:00"
        var plan = event(time)
        plan.evidence?.location = "东门"
        // The place appears elsewhere in this recording, but not in the cited words.
        XCTAssertEqual(vetted([plan]), [event(time)])
        plan.evidence?.quote = quote + "，地点在东门"
        XCTAssertEqual(vetted([plan]), [plan])
        var archive = Archive(clips: [clip], entries: [day: JournalEntry(digest: digest([plan]), ids: [id])])
        var request = Appointment(id: 0, day: day, plan: plan, start: try XCTUnwrap(Clock.parse(time)))
        XCTAssertNil(request.calendarLocation)
        request.includeLocation = true
        XCTAssertEqual(request.calendarLocation, "东门")
        XCTAssertTrue(request.canPresent(in: archive, at: request.start, now: clip.start))
        archive.clips[0].text = quote
        XCTAssertFalse(request.canPresent(in: archive, at: request.start, now: clip.start))
        XCTAssertNil(PlanSource(plan, day: day, in: archive))
        let fresh = Appointment(id: 0, day: day, plan: plan, start: request.start)
        XCTAssertNil(fresh.calendarLocation)
        XCTAssertEqual(try JSONDecoder().decode(Plan.self, from: JSONEncoder().encode(plan)), plan)
        XCTAssertTrue(plan.sameEvent(as: event(time)))
    }

    func testInvalidLocationsNeverBecomeCalendarFields() {
        func place(_ value: String, context: String? = nil) -> String? {
            Plan.Evidence(sourceID: id, quote: "明天八点到" + (context ?? value) + "上课",
                          location: value).quotedLocation
        }
        for venue in ["图书馆", "A 座 201-2", "活动中心（东门）", "第2教室"] {
            XCTAssertEqual(place(venue), venue)
        }
        for invalid in ["", "A", " -- ", "··", " 图书馆", "http://example.org", "A\nB", "A\u{202e}B",
                        String(repeating: "甲", count: 61)] {
            XCTAssertNil(place(invalid))
        }
        XCTAssertNil(place("Café", context: "Cafe\u{301}"))
        XCTAssertNil(place("Cafe", context: "Cafe\u{301}"))
    }

    func testCalendarProgressIgnoresCitationChangesOnly() {
        let plan = event("2027-01-06 16:00")
        let saved = JournalEntry(digest: digest([plan]), ids: [id], scheduled: [0])
        var updated = plan
        updated.evidence?.quote = "下午四点试灯"
        var current = JournalEntry(digest: digest([event(day + " 10:00"), updated]), ids: [id])
        current.restoreProgress(from: saved)
        XCTAssertEqual(current.scheduled, [1])
        current.scheduled = []
        XCTAssertTrue(current.markScheduled(plan))
        XCTAssertEqual(current.scheduled, [1])
        updated.minutes += 1
        XCTAssertFalse(current.markScheduled(updated))
    }

    func testReplayUsesStartOfThePassageContainingTheQuoteEvenAcrossCues() throws {
        let event = event("2027-01-06 16:00")
        let entry = JournalEntry(digest: digest([event]), ids: [id])
        var record = clip
        record.cues = [.init(milliseconds: 0, utf8Offset: 0),
                       .init(milliseconds: 12500, utf8Offset: "请确".utf8.count),
                       .init(milliseconds: 24000, utf8Offset: "请确认下周三".utf8.count)]
        var archive = Archive(clips: [record], entries: [day: entry])
        func resolve() throws -> PlanSource { try XCTUnwrap(PlanSource(event, day: day, in: archive)) }
        XCTAssertEqual(try resolve().offset, 12.5)
        archive.clips[0].text += quote
        XCTAssertNil(try resolve().offset)
        archive.clips[0].text = record.text
        archive.clips[0].cues?[1] = .init(milliseconds: 12500, utf8Offset: 1)
        XCTAssertNil(try resolve().offset)
        archive.clips[0].hasAudio = false
        XCTAssertEqual(try resolve().quote, quote)
        archive.clips[0].excludedFromSummary = true
        XCTAssertNil(PlanSource(event, day: day, in: archive))
        archive.clips[0].excludedFromSummary = nil
        archive.entries[day]?.outdated = true
        XCTAssertNil(PlanSource(event, day: day, in: archive))
    }

    func testBackupValidatesEvidenceAndKeepsOnlyCurrentQuotes() throws {
        let plan = event("2027-01-06 16:00")
        let entry = JournalEntry(digest: digest([plan]), ids: [id], scheduled: [0])
        var archive = Archive(clips: [clip], entries: [day: entry])
        var local = Archive()
        try local.restore(TextBackup(archive).preview(in: local, revision: 1), revision: 1)
        XCTAssertEqual(local.entries[day], entry)
        archive.entries[day]?.digest.plan[0].evidence?.sourceID = UUID().uuidString
        XCTAssertThrowsError(try TextBackup(archive))
        archive.entries[day] = entry
        archive.clips[0].text = "校对后的内容"
        XCTAssertThrowsError(try TextBackup(archive))
        archive.entries[day]?.outdated = true
        let stale = try XCTUnwrap(TextBackup(archive).entries[day])
        XCTAssertNil(stale.digest.plan[0].evidence)
        XCTAssertEqual(stale.scheduled, [0])
        XCTAssertTrue(stale.outdated == true)
    }

    func testCalendarRechecksTheQuoteAndSharingOmitsIt() throws {
        let plan = event("2027-01-06 16:00")
        let entry = JournalEntry(digest: digest([plan]), ids: [id])
        let share = JournalShare(day: day, entry: entry, demo: false, initial: .plan(0))
        for output in [share.markdown([.plan(0)]), share.plainText([.plan(0)])] {
            let text = try XCTUnwrap(output)
            XCTAssertTrue(text.contains(plan.start))
            XCTAssertFalse(text.contains(quote))
            XCTAssertFalse(text.contains(id))
        }
        let start = try XCTUnwrap(Clock.parse(plan.start))
        var archive = Archive(clips: [clip], entries: [day: entry])
        let appointment = Appointment(id: 0, day: day, plan: plan, start: start)
        XCTAssertTrue(appointment.canPresent(in: archive, at: start, now: clip.start))
        archive.clips[0].text = "活动已取消"
        XCTAssertFalse(appointment.canPresent(in: archive, at: start, now: clip.start))
    }
}
