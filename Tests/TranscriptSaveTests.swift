import XCTest
@testable import DayEchoCore

final class TranscriptSaveTests: XCTestCase {
    let now = Clock.parse("2026-12-26 19:30")!
    var audio: Clip { Clip(id: UUID().uuidString, start: now, duration: 48, origin: "Apple Watch") }

    func testPreparedIndexReopensWithMarksAndLatestPlaybackPosition() throws {
        var row = audio
        row.marks = [7, 28]
        row.duration = 180
        row.resumeSeconds = 16
        var result = row
        result.text = "课堂笔记"
        result.cues = [.init(milliseconds: 1250, utf8Offset: 0)]
        let source = Archive(clips: [row], deleted: [UUID().uuidString])
        let prepared = try XCTUnwrap(JournalIndex.TranscriptSave(result, original: row, in: source,
                                                                revision: 9, consent: nil))
        XCTAssertFalse(prepared.stillCurrent(revision: 10, consent: nil))
        XCTAssertTrue(prepared.stillCurrent(revision: 9, consent: nil))
        let data = try JSONDecoder().decode(Archive.self, from: prepared.data)
        XCTAssertEqual(data.clips, [result])
        XCTAssertEqual(data.deleted, source.deleted)
        XCTAssertTrue(source.clips[0].awaitingTranscript)
    }

    func testLateResultCannotReplaceCorrectionOrRemovedAudio() throws {
        let row = audio
        var result = row, edited = row, stripped = row
        result.text = "自动转写"
        edited.text = "手动校对"
        stripped.hasAudio = false
        for current in [Archive(), Archive(clips: [edited]), Archive(clips: [stripped])] {
            XCTAssertNil(try JournalIndex.TranscriptSave(result, original: row, in: current,
                                                          revision: 1, consent: nil))
        }
    }

    func testQueuedApprovalIsRecheckedBeforeWriting() throws {
        let consent = UUID()
        let note = Clip(id: UUID().uuidString, start: now, duration: 0, origin: "手记", hasAudio: false, text: "天文")
        var row = audio
        row.excludedFromSummary = true
        let request = DigestRequest(day: note.day, clips: [note])
        let queue = try XCTUnwrap(QueuedSummary(request, consent: consent, now: now))
        let archive = Archive(clips: [note, row], queuedSummaries: [note.day:queue])
        var result = row
        result.text = "仅保存在手机"
        let save = try XCTUnwrap(JournalIndex.TranscriptSave(result, original: row, in: archive,
                                                            revision: 4, consent: consent, now: now))
        XCTAssertEqual(save.archive.queuedSummaries?[note.day], queue)
        XCTAssertTrue(save.stillCurrent(revision: 4, consent: consent, now: now))
        XCTAssertFalse(save.stillCurrent(revision: 4, consent: nil, now: now))
        XCTAssertFalse(save.stillCurrent(revision: 4, consent: UUID(), now: now))
        XCTAssertFalse(save.stillCurrent(revision: 4, consent: consent, now: queue.expires))
    }

    func testNewParticipatingTextInvalidatesAnEarlierReview() throws {
        let consent = UUID(), row = audio
        let note = Clip(id: UUID().uuidString, start: now, duration: 0, origin: "手记", hasAudio: false, text: "地理")
        let queue = try XCTUnwrap(QueuedSummary(.init(day: note.day, clips: [note]), consent: consent, now: now))
        let archive = Archive(clips: [note, row], queuedSummaries: [note.day:queue])
        var result = row
        result.text = "新增片段"
        let save = try XCTUnwrap(JournalIndex.TranscriptSave(result, original: row, in: archive,
                                                            revision: 5, consent: consent, now: now))
        XCTAssertNil(save.archive.queuedSummaries)
        XCTAssertNil(try JSONDecoder().decode(Archive.self, from: save.data).queuedSummaries)
    }
}
