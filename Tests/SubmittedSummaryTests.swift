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
        let input = DigestRequest(day: row.day, clips: [row])
        let submission = try XCTUnwrap(archive.prepareSubmission(
            input, body: input.encodedBody(), trigger: .automatic, autoJournal: true,
            queueConsent: nil, receipt: nil, now: sent
        ) { archive = $0 })
        archive = try XCTUnwrap(archive.undoRefusedSubmission(submission))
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
        let input = DigestRequest(day: row.day, clips: [row])
        let body = try input.encodedBody()
        let retry = try XCTUnwrap(archive.prepareSubmission(
            input, body: body, trigger: .manual, autoJournal: true,
            queueConsent: nil, receipt: nil, now: sent.addingTimeInterval(10)
        ) { archive = $0 })
        archive.clips[0].favorite = true
        let restored = try XCTUnwrap(archive.undoRefusedSubmission(retry))
        XCTAssertEqual(restored.unconfirmedSummaries?[row.day], original)
        XCTAssertTrue(restored.clips[0].favorite == true)
        XCTAssertNil(restored.automaticAttempts)
        let newer = archive.recordSubmission(row.day, body: body, now: sent.addingTimeInterval(30))
        XCTAssertNil(archive.undoRefusedSubmission(retry))
        XCTAssertEqual(archive.unconfirmedSummaries?[row.day], newer)
        archive.remove(row.id)
        XCTAssertNil(archive.undoRefusedSubmission(retry))
        XCTAssertNil(archive.unconfirmedSummaries)
    }

    func testQueueValidationAndSaveMustSucceedBeforeSubmission() throws {
        let row = note(), consent = UUID()
        let input = DigestRequest(day: row.day, clips: [row])
        let body = try input.encodedBody()
        let item = try XCTUnwrap(QueuedSummary(input, consent: consent, now: sent))
        let book = Archive(clips: [row], queuedSummaries: [row.day: item])
        for trigger in [SummaryTrigger.automatic, .manual] {
            XCTAssertNil(book.prepareSubmission(input, body: body, trigger: trigger, autoJournal: true,
                                                 queueConsent: consent, receipt: nil, now: sent) { _ in XCTFail() })
        }
        for (id, grant, now) in [(UUID(), consent, sent), (item.id, UUID(), sent), (item.id, consent, item.expires)] {
            XCTAssertNil(book.prepareSubmission(input, body: body, trigger: .queued(id), autoJournal: true,
                                                queueConsent: grant, receipt: nil, now: now) { _ in XCTFail() })
        }
        XCTAssertThrowsError(try book.prepareSubmission(input, body: body, trigger: .queued(item.id),
            autoJournal: true, queueConsent: consent, receipt: nil, now: sent) { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        XCTAssertEqual(book.queuedSummaries?[row.day], item)
        XCTAssertNil(book.automaticAttempts)
        XCTAssertNil(book.unconfirmedSummaries)
        var saved = book
        let submission = try XCTUnwrap(book.prepareSubmission(
            input, body: body, trigger: .queued(item.id), autoJournal: true,
            queueConsent: consent, receipt: nil, now: sent
        ) { saved = $0 })
        let refused = try XCTUnwrap(saved.undoRefusedSubmission(submission))
        XCTAssertNil(refused.queuedSummaries)
        XCTAssertNil(refused.unconfirmedSummaries)
        XCTAssertTrue(refused.attemptedToday(row.day, now: sent))
    }

    func testNoDailyGrantOnlyPersistsReceiptOrQueueConsumption() throws {
        let row = note(), consent = UUID()
        let input = DigestRequest(day: row.day, clips: [row])
        let body = try input.encodedBody()
        var book = Archive(clips: [row])
        XCTAssertNil(book.prepareSubmission(input, body: body, trigger: .automatic, autoJournal: false,
                                            queueConsent: nil, receipt: nil, now: sent) { _ in XCTFail() })
        let once = try XCTUnwrap(book.prepareSubmission(input, body: body, trigger: .manual, autoJournal: false,
            queueConsent: nil, receipt: nil, now: sent) { _ in XCTFail() })
        XCTAssertNil(book.undoRefusedSubmission(once))
        let item = try XCTUnwrap(QueuedSummary(input, consent: consent, now: sent))
        book.queuedSummaries = [row.day: item]
        let queued = try XCTUnwrap(book.prepareSubmission(input, body: body, trigger: .queued(item.id),
            autoJournal: false, queueConsent: consent, receipt: nil, now: sent) { book = $0 })
        XCTAssertNil(book.queuedSummaries)
        XCTAssertNil(book.unconfirmedSummaries)
        XCTAssertNil(book.undoRefusedSubmission(queued))
        let pair = Pairing(url: "https://127.0.0.1:8787", token: String(repeating: "a", count: 43),
                           pin: String(repeating: "d", count: 64))
        let receipt = SummaryReceipt(mac: pair, provider: "codex")
        XCTAssertNotNil(book.prepareSubmission(input, body: body, trigger: .manual, autoJournal: false,
            queueConsent: nil, receipt: receipt, now: sent) { book = $0 })
        XCTAssertEqual(book.unconfirmedSummaries?[row.day]?.receipt, receipt)
        XCTAssertNil(book.automaticAttempts)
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
