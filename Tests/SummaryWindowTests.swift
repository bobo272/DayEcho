import XCTest
@testable import DayEchoCore

final class SummaryWindowTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private var day: DateInterval { DateInterval(start: start, duration: 86_400) }

    private func row(_ t: TimeInterval, excluded: Bool = false, text: String = "笔记") -> Clip {
        Clip(id: UUID().uuidString, start: start.addingTimeInterval(t), duration: 300,
             origin: "Apple Watch", text: text, excludedFromSummary: excluded ? true : nil)
    }

    func testSearchRejectsStaleBulkActionsAndDistinguishesNoMatches() throws {
        let rows = [row(0, text: "天文课"), row(100, text: "复习"), row(200, excluded: true, text: "天文课")]
        let date = rows[0].day
        let first = ScopeSearch(day: date, query: "天文课", revision: 2)
        let result = try XCTUnwrap(first.find(in: rows))
        XCTAssertNil(first.matches(rows, using: nil))
        let visible = try XCTUnwrap(first.matches(rows, using: result))
        XCTAssertEqual(visible, [rows[0], rows[2]])
        XCTAssertEqual(ScopeDecision(.keep, matches: visible, in: rows)?.ids, [rows[1].id])
        let next = ScopeSearch(day: date, query: "流星雨", revision: 2)
        XCTAssertNil(next.matches(rows, using: result))
        XCTAssertEqual(next.matches(rows, using: next.find(in: rows)), [])
        XCTAssertNil(ScopeSearch(day: date, query: first.query, revision: 3).matches(rows, using: result))
        let anotherDay = Clock.day(start.addingTimeInterval(2 * 86_400))
        XCTAssertNil(ScopeSearch(day: anotherDay, query: first.query, revision: 2).matches(rows, using: result))
        var moved = first
        moved.zone = try XCTUnwrap(TimeZone(secondsFromGMT: first.zone.secondsFromGMT() == 0 ? 3600 : 0))
        XCTAssertNil(moved.matches(rows, using: result))
        XCTAssertEqual(ScopeSearch(day: date, query: "", revision: 3).matches(rows, using: result), rows)
    }

    func testScopeSearchPreservesChineseDatesAndCancellation() async throws {
        var feb = row(0, text: "天文课")
        feb.start = try XCTUnwrap(Clock.parse("2026-02-26 10:00"))
        var dec = row(1, text: "天文课")
        dec.start = try XCTUnwrap(Clock.parse("2026-12-26 10:00"))
        let search = ScopeSearch(day: feb.day, query: "２月２６日 天文课", revision: 1)
        let rows = [feb, dec]
        XCTAssertEqual(search.matches(rows, using: search.find(in: rows)), [feb])
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return search.find(in: rows)
        }.value
        XCTAssertNil(cancelled)
    }

    func testAdjacentLessonsUseStartTimeWithoutTrimming() throws {
        let one = try XCTUnwrap(SummaryWindow(from: start, minutes: 45, in: day))
        let two = try XCTUnwrap(SummaryWindow(from: one.end, minutes: 90, in: day))
        XCTAssertEqual(two.end.timeIntervalSince(start), 8_100)
        let clips = [row(-0.1), row(0), row(2_699.9), row(2_700), row(8_099), row(8_100)]
        XCTAssertEqual(clips.filter(one.contains), Array(clips[1...2]))
        XCTAssertEqual(clips.filter(two.contains), Array(clips[3...4]))
        XCTAssertEqual(clips[2].duration, 300)
    }

    func testDurationIsCappedEvenOnShortOrLongCalendarDays() throws {
        for hours in [23, 24, 25] {
            let bounds = DateInterval(start: start, duration: Double(hours) * 3_600)
            let input = bounds.end.addingTimeInterval(-420)
            let result = try XCTUnwrap(SummaryWindow(from: input, minutes: 45, in: bounds))
            XCTAssertEqual(result.end, bounds.end)
            XCTAssertTrue(result.label.hasSuffix("24:00"))
            XCTAssertFalse(result.contains(row(bounds.duration)))
            XCTAssertTrue(result.contains(row(bounds.duration - 1)))
        }
    }

    func testEmptyAndOutOfDayWindowsAreRejected() {
        XCTAssertNil(SummaryWindow(from: start, minutes: 0, in: day))
        XCTAssertNil(SummaryWindow(from: day.end, minutes: 45, in: day))
        XCTAssertNil(SummaryWindow(from: start.addingTimeInterval(-1), until: day.end, in: day))
        XCTAssertNil(SummaryWindow(from: start, until: day.end.addingTimeInterval(1), in: day))
        XCTAssertNil(SummaryWindow(from: start.addingTimeInterval(1), until: start, in: day))
    }

    func testKeepOnlyRemovesPreviouslySelectedRowsOutsideTheMatch() throws {
        let rows = [row(10), row(400, excluded: true), row(900), row(3_100), row(4_000, excluded: true)]
        let lesson = try XCTUnwrap(SummaryWindow(from: start, minutes: 45, in: day))
        let decision = try XCTUnwrap(ScopeDecision(.keep, matches: rows.filter(lesson.contains), in: rows))
        XCTAssertEqual(decision.kept, 2)
        XCTAssertEqual(decision.ids, [rows[3].id])
        XCTAssertTrue(decision.stillCurrent(rows))
        XCTAssertFalse(decision.stillCurrent(rows + [row(999)]))
        XCTAssertFalse(decision.stillCurrent(rows + [row(8_000)]))
    }

    func testRestoringRemovedRowsIsOptInAndCannotRestorePrivateNotes() throws {
        let rows = [row(10), row(110, excluded: true), row(210), row(12_000), row(23_000, excluded: true)]
        let keep = try XCTUnwrap(ScopeDecision(.keep, matches: Array(rows.prefix(3)), in: rows))
        let restore = try XCTUnwrap(keep.restoration)
        XCTAssertNil(restore.restoration)
        XCTAssertEqual(restore.ids, [rows[3].id])
        XCTAssertFalse(restore.stillCurrent(rows))
        var updated = rows
        updated[3].excludedFromSummary = true
        XCTAssertTrue(restore.stillCurrent(updated))
        XCTAssertFalse(restore.stillCurrent(updated + [row(140)]))
        updated[1].excludedFromSummary = nil
        XCTAssertFalse(restore.stillCurrent(updated))
        updated[1].excludedFromSummary = true
        updated[3].text = "刚刚校对"
        XCTAssertFalse(restore.stillCurrent(updated))
    }

    func testNeverSilentlySelectExcludedOrClearEveryRowOnEmptyResults() {
        let rows = [row(80, excluded: true), row(8_000)]
        XCTAssertNil(ScopeDecision(.keep, matches: [], in: rows))
        XCTAssertNil(ScopeDecision(.keep, matches: [rows[0]], in: rows))
        XCTAssertNil(ScopeDecision(.keep, matches: [rows[1]], in: rows))
        XCTAssertNil(ScopeDecision(.include, matches: [row(60)], in: rows))
        XCTAssertNil(ScopeDecision(.include, matches: [rows[0], rows[0]], in: rows))
        XCTAssertNil(ScopeDecision(.include, matches: [rows[0]], in: rows + [rows[1]]))
    }

    func testConfirmationBecomesStaleOnCorrectionDeletionOrNewPrivacyChoice() throws {
        let rows = [row(0, excluded: true, text: "café"), row(100)]
        let decision = try XCTUnwrap(ScopeDecision(.include, matches: rows, in: rows))
        XCTAssertEqual(decision.ids, [rows[0].id])
        var edited = rows
        edited[0].text = "cafe\u{301}"
        XCTAssertFalse(decision.stillCurrent(edited))
        edited = rows
        edited[0].text = "更正文字"
        XCTAssertFalse(decision.stillCurrent(edited))
        edited = rows
        edited[1].excludedFromSummary = true
        XCTAssertFalse(decision.stillCurrent(edited))
        XCTAssertFalse(decision.stillCurrent(Array(rows.dropFirst())))
    }
}
