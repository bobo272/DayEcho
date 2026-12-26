import XCTest
@testable import DayEchoCore

final class DeferredUploadTests: XCTestCase {
    private func row() -> Clip {
        Clip(id: UUID().uuidString, start: .now, duration: 33, origin: "Apple Watch", cloudAllowed: true)
    }

    func testOnlyUnsentEligibleAudioCanBeDeferred() {
        var finished = row(), failed = row(), local = row(), revoked = row(), missing = row(), long = row()
        finished.text = "已完成"
        failed.problem = "提交后连接中断"
        local.localOnly = true
        revoked.cloudAllowed = nil
        missing.hasAudio = false
        long.duration = 901
        let excluded = [finished, failed, local, revoked, missing, long]
        var store = Archive(clips:[row()] + excluded)
        XCTAssertTrue(store.deferOnlineTranscripts())
        XCTAssertEqual(store.clips.first?.pendingNetwork, true)
        XCTAssertEqual(Array(store.clips.dropFirst()), excluded)
        XCTAssertEqual(store.nextTranscription(uploading: true, waitingForMac: true)?.id, local.id)
        XCTAssertFalse(store.deferOnlineTranscripts())
    }

    func testRepeatedNetworkFailureDoesNotRewriteWaitingBatch() throws {
        var store = Archive(clips: (0..<500).map { _ in row() })
        XCTAssertTrue(store.deferOnlineTranscripts())
        XCTAssertFalse(store.deferOnlineTranscripts())
        let data = try JSONEncoder().encode(store)
        var restored = try JSONDecoder().decode(Archive.self, from: data)
        XCTAssertFalse(restored.deferOnlineTranscripts())
        XCTAssertTrue(restored.clips.allSatisfy { $0.pendingNetwork == true && $0.awaitingTranscript })
        XCTAssertNil(restored.nextTranscription(uploading: true, waitingForMac: true))
        XCTAssertEqual(restored.nextTranscription(uploading: true, waitingForMac: false)?.id, store.clips.first?.id)
        restored.clips.append(row())
        XCTAssertTrue(restored.deferOnlineTranscripts())
        XCTAssertFalse(restored.deferOnlineTranscripts())
    }
}
