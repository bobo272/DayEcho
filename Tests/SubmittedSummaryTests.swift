import XCTest
@testable import DayEchoCore

final class SubmittedSummaryTests: XCTestCase {
    let sent = Clock.parse("2026-12-26 23:59")!
    private func note() -> Clip {
        Clip(id: UUID().uuidString, start: sent, duration: 0, origin: "手记", hasAudio: false,
             text: "课程里的 \"clips\" 与 🌻")
    }
    private func submitting(_ clip: Clip) throws -> Archive {
        var book = Archive(clips: [clip])
        let request = DigestRequest(day: clip.day, clips: [clip])
        book.recordSubmission(clip.day, body: try request.encodedBody(), now: sent)
        return book
    }

    func testRelaunchAndNewCalendarDateNeverRepeatUnchangedRequest() throws {
        let row = note()
        let archive = try submitting(row)
        let loaded = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(archive))
        for delta: TimeInterval in [0, 120, 86_399, 86_400, 86_401] {
            let now = sent.addingTimeInterval(delta)
            XCTAssertTrue(loaded.pendingDigests(now: now).contains(row.day))
            XCTAssertFalse(loaded.canSummarizeAutomatically(row.day, schedule: .standard, now: now))
        }
        XCTAssertNil(loaded.automaticAttempts)
    }

    func testInitialBudgetRefusalKeepsDailyLimitButAllowsNextDayInScope() throws {
        let row = note()
        var archive = Archive(clips: [row])
        let body = try DigestRequest(day: row.day, clips: [row]).encodedBody()
        archive.markAutomaticAttempt(row.day, now: sent)
        let marker = archive.recordSubmission(row.day, body: body, now: sent)
        XCTAssertTrue(archive.undoRefusedSubmission(row.day, matching: marker, restoring: nil))
        let loaded = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(archive))
        XCTAssertNil(loaded.unconfirmedSummaries)
        XCTAssertTrue(loaded.attemptedToday(row.day, now: sent))
        XCTAssertFalse(loaded.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
        let tomorrow = sent.addingTimeInterval(120)
        XCTAssertTrue(loaded.canSummarizeAutomatically(row.day, schedule: .standard, now: tomorrow))
        let todayOnly = DigestSchedule(minute: 0, scope: .today)
        XCTAssertFalse(loaded.canSummarizeAutomatically(row.day, schedule: todayOnly, now: tomorrow))
    }

    func testRefusedRetryRestoresPriorHoldWithoutOverwritingNewerChanges() throws {
        let row = note()
        var archive = try submitting(row)
        let original = try XCTUnwrap(archive.unconfirmedSummaries?[row.day])
        let body = try DigestRequest(day: row.day, clips: [row]).encodedBody()
        let retry = archive.recordSubmission(row.day, body: body, now: sent.addingTimeInterval(10))
        XCTAssertTrue(archive.undoRefusedSubmission(row.day, matching: retry, restoring: original))
        XCTAssertEqual(archive.unconfirmedSummaries?[row.day], original)
        let newer = archive.recordSubmission(row.day, body: body, now: sent.addingTimeInterval(30))
        XCTAssertFalse(archive.undoRefusedSubmission(row.day, matching: retry, restoring: original))
        XCTAssertEqual(archive.unconfirmedSummaries?[row.day], newer)
        archive.remove(row.id)
        XCTAssertFalse(archive.undoRefusedSubmission(row.day, matching: newer, restoring: original))
        XCTAssertNil(archive.unconfirmedSummaries)
    }

    func testChangedContentNeedsTimeAndOngoingEligibility() throws {
        let row = note()
        var archive = try submitting(row)
        archive.clips[0].text = "校对后的文字"
        let later = sent.addingTimeInterval(86_400)
        XCTAssertFalse(archive.canSummarizeAutomatically(row.day, schedule: .standard,
                                                       now: later.addingTimeInterval(-0.01)))
        XCTAssertTrue(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: later))
        archive.clips[0].excludedFromSummary = true
        XCTAssertFalse(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: later))
    }

    func testAnExcludedNoteDoesNotChangeTheSubmittedContent() throws {
        let row = note()
        var archive = try submitting(row)
        var other = note()
        other.excludedFromSummary = true
        archive.clips.append(other)
        XCTAssertFalse(archive.canSummarizeAutomatically(row.day, schedule: .standard,
                                                        now: sent.addingTimeInterval(86_401)))
    }

    func testSavedManualResultLiftsOnlyItsOwnHold() throws {
        let row = note()
        var archive = try submitting(row)
        archive.recordSubmission("2026-12-25", body: Data("another".utf8), now: sent)
        archive.finishSubmission(row.day)
        XCTAssertEqual(archive.unconfirmedSummaries?.count, 1)
        XCTAssertTrue(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
        archive.finishSubmission("2026-12-25")
        XCTAssertNil(archive.unconfirmedSummaries)
        archive.markAutomaticAttempt(row.day, now: sent)
        archive.finishSubmission(row.day)
        XCTAssertFalse(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
    }

    func testNewPendingRecordingBlocksAnUnchangedTextSnapshot() throws {
        let row = note()
        var archive = Archive(clips: [row])
        let request = DigestRequest(day: row.day, clips: archive.clips)
        XCTAssertTrue(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
        archive.clips.append(Clip(id: UUID().uuidString, start: sent, duration: 84, origin: "Apple Watch"))
        XCTAssertTrue(request.matches(archive.clips))
        XCTAssertFalse(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
        archive.clips[1].excludedFromSummary = true
        XCTAssertTrue(archive.canSummarizeAutomatically(row.day, schedule: .standard, now: sent))
    }

    func testRemovingTheLastSourceRemovesItsLocalMarker() throws {
        let row = note()
        var archive = try submitting(row)
        let midnight = try XCTUnwrap(Clock.interval(row.day)?.end)
        archive.clips.append(Clip(id: UUID().uuidString, start: midnight, duration: 5, origin: "Apple Watch"))
        archive.remove(row.id)
        XCTAssertNil(archive.unconfirmedSummaries)
    }

    func testNoDuplicateTextOrAttemptMarkersInTextBackup() throws {
        let row = note()
        let archive = try submitting(row)
        let local = try JSONEncoder().encode(archive.unconfirmedSummaries)
        XCTAssertFalse(String(decoding: local, as: UTF8.self).contains("课程"))
        let backup = try JSONEncoder().encode(TextBackup(archive, now: sent))
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains("unconfirmedSummaries"))
    }
}
