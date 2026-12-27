import XCTest
@testable import DayEchoCore

final class TranscriptRetryTests: XCTestCase {
    let date = Clock.parse("2026-12-27 09:31")!
    let approval = UUID()
    func failed(_ seconds: TimeInterval = 0) -> Clip {
        Clip(id: UUID().uuidString, start: date.addingTimeInterval(seconds),
             duration: 83, origin: "Watch", problem: "未能转写")
    }

    func testReviewIsLimitedToVisibleItemsAndOrderedByLocalDay() throws {
        let early = failed(), late = failed(3600), previous = failed(-86_400)
        let single = try XCTUnwrap(TranscriptRetry([late, early], approval: nil))
        XCTAssertEqual(single.initial, [early.id, late.id])
        XCTAssertEqual(single.days.first?.rows.map(\.id), [early.id, late.id])
        let all = try XCTUnwrap(TranscriptRetry([previous, late, early], approval: nil))
        XCTAssertTrue(all.initial.isEmpty)
        XCTAssertEqual(all.days.map(\.id), [early.day, previous.day])
        var archive = Archive(clips: [early, late, previous, failed()])
        try single.apply(to: &archive, selected: [late.id], useCloud: false, approval: approval, activeID: early.id)
        XCTAssertEqual(archive.clips.map(\.failedTranscript), [true,false,true,true])
        XCTAssertEqual(archive.clips[1].cloudAllowed, false)
        XCTAssertThrowsError(try single.apply(to: &archive, selected: [previous.id], useCloud: false,
                                              approval: nil, activeID: nil))
    }

    func testExplicitCloudConfirmationStillHonorsDeviceOnlyAndLength() throws {
        let eligible = failed()
        var restricted = failed(5), long = failed(8)
        restricted.localOnly = true
        long.duration = 901
        var archive = Archive(clips: [restricted, eligible, long])
        let review = try XCTUnwrap(TranscriptRetry(archive.clips, approval: approval))
        XCTAssertEqual(review.onlineItems(in: review.initial).map(\.id), [eligible.id])
        try review.apply(to: &archive, selected: review.initial, useCloud: true, approval: approval, activeID: nil)
        XCTAssertTrue(archive.clips.allSatisfy(\.awaitingTranscript))
        XCTAssertEqual(archive.clips.map { $0.canUpload(enabled: true) }, [false,true,false])
        XCTAssertEqual(archive.clips[0].localOnly, true)
    }

    func testChangingPermissionOrStartingWorkRejectsWholeSelection() throws {
        let items = [failed(), failed(4)]
        let review = try XCTUnwrap(TranscriptRetry(items, approval: approval))
        var archive = Archive(clips: items)
        for grant in [nil, UUID()] {
            XCTAssertThrowsError(try review.apply(to: &archive, selected: review.initial, useCloud: true,
                                                  approval: grant, activeID: nil))
        }
        XCTAssertThrowsError(try review.apply(to: &archive, selected: review.initial, useCloud: false,
                                              approval: nil, activeID: items[0].id))
        XCTAssertThrowsError(try review.apply(to: &archive, selected: [], useCloud: false,
                                              approval: nil, activeID: nil))
        XCTAssertEqual(archive.clips, items)
    }

    func testStaleSelectionCannotRevertManualChangesOrRestartAnotherClip() throws {
        let rows = [failed(), failed(100)]
        let review = try XCTUnwrap(TranscriptRetry(rows, approval: approval))
        var edited = rows[1], local = rows[1], started = rows[1], changed = rows[1]
        edited.text = "人工校对"
        local.localOnly = true
        started.problem = nil
        changed.problem = "另一项错误"
        for clips in [[rows[0]], [rows[0],edited], [rows[0],local], [rows[0],started], [rows[0],changed]] {
            var archive = Archive(clips: clips)
            XCTAssertThrowsError(try review.apply(to: &archive, selected: review.initial, useCloud: true,
                                                  approval: approval, activeID: nil))
            XCTAssertEqual(archive.clips, clips)
        }
    }

    func testMoveWaitingAudioToDeviceWithoutChangingOtherRecordings() throws {
        var waiting = failed()
        waiting.cloudAllowed = true
        waiting.problem = nil
        waiting.pendingNetwork = true
        XCTAssertTrue(waiting.awaitingMac)
        let review = try XCTUnwrap(TranscriptRetry([waiting], approval: nil))
        var archive = Archive(clips: [waiting, failed(60)])
        archive.clips[0].favorite = true
        archive.clips[0].excludedFromSummary = true
        archive.clips[0].marks = [9]
        XCTAssertThrowsError(try review.apply(to: &archive, selected: review.initial, useCloud: true,
                                              approval: approval, activeID: nil))
        try review.apply(to: &archive, selected: review.initial, useCloud: false, approval: approval, activeID: nil)
        let saved = archive.clips[0]
        XCTAssertTrue(saved.waitingLocally(uploading: true))
        XCTAssertFalse(saved.awaitingMac)
        XCTAssertFalse(saved.participates)
        XCTAssertEqual(saved.favorite, true)
        XCTAssertEqual(saved.marks, [9])
        XCTAssertNil(saved.pendingNetwork)
        XCTAssertTrue(archive.clips[1].failedTranscript)
    }

    func testOnlyValidAudioCanBeReviewed() {
        var done = failed(), deleted = failed(), invalid = failed()
        done.text = "ready"
        deleted.hasAudio = false
        invalid.duration = 0
        XCTAssertNil(TranscriptRetry([], approval: nil))
        let row = failed()
        XCTAssertNil(TranscriptRetry([row, row], approval: nil))
        for bad in [done,deleted,invalid] {
            XCTAssertNil(TranscriptRetry([bad], approval: nil))
        }
    }
}
