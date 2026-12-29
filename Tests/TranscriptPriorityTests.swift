import XCTest
@testable import DayEchoCore

final class TranscriptPriorityTests: XCTestCase {
    private func row(_ n: Int, cloud: Bool = false) -> Clip {
        Clip(id: UUID().uuidString, start: Clock.parse("2026-12-01 10:00")!.addingTimeInterval(Double(n * 300)),
             duration: 300, origin: "Apple Watch", cloudAllowed: cloud)
    }

    func testSkipsActiveFailedAndReadySegmentsAndDoesNotExtendToLateArrivals() throws {
        var clips = (0..<6).map { row($0) }
        for i in 1..<clips.count { clips[i].previousClipID = UUID(uuidString: clips[i - 1].id) }
        clips[1].text = "已完成"
        clips[2].problem = "上次请求中断"
        let received = Array(clips.dropLast())
        let series = try XCTUnwrap(PlaybackSeries(around: clips[0].id, in: received))
        let preference = series.pending(excluding: clips[0].id)
        XCTAssertEqual(preference, [clips[3].id, clips[4].id])
        let extended = try XCTUnwrap(PlaybackSeries(around: clips[0].id, in: clips))
        XCTAssertFalse(preference.contains(clips[5].id))
        XCTAssertTrue(extended.pending(excluding: clips[0].id).contains(clips[5].id))
    }

    func testRecordingOrderWinsWithinPriorityAndOrdinaryQueueOrderResumes() {
        let a = row(1), b = row(2), other = row(4), next = row(0)
        let ids: Set<String> = [b.id, a.id]
        var archive = Archive(clips: [other, b, next, a])
        func first(_ preference: Set<String>) -> String? {
            archive.nextTranscription(uploading: false, waitingForMac: false, preferred: preference)?.id
        }
        XCTAssertEqual(first([]), other.id)
        XCTAssertEqual(first(ids), a.id)
        XCTAssertEqual(first([]), other.id)
        archive.clips[3].text = "完成"
        XCTAssertEqual(first(ids), b.id)
        archive.clips[1].problem = "失败后需要手动重试"
        XCTAssertEqual(first(ids), other.id)
        XCTAssertEqual(archive.clips.map(\.id), [other.id, b.id, next.id, a.id])
        archive.remove(b.id)
        XCTAssertEqual(first(ids), other.id)
    }

    func testWaitingForOneRouteNeverBlocksTheOtherOrChangesConsent() {
        let cloud = row(1, cloud: true)
        var local = row(2, cloud: true)
        local.localOnly = true
        let archive = Archive(clips: [local, cloud])
        let ids: Set<String> = [local.id, cloud.id]
        func pick(_ mac: Bool, _ model: Bool) -> Clip? {
            archive.nextTranscription(uploading: true, waitingForMac: mac, waitingForModel: model, preferred: ids)
        }
        XCTAssertEqual(pick(false, false), cloud)
        XCTAssertEqual(pick(true, false), local)
        XCTAssertEqual(pick(false, true), cloud)
        XCTAssertNil(pick(true, true))
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: true, preferred: [cloud.id]), local)
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: false, waitingForModel: true,
                                                 preferred: [local.id]), cloud)
        XCTAssertEqual(archive.clips, [local, cloud])
    }

    func testRemovedAudioAndLateCorrectionsCannotBeResurrectedByPriority() {
        var removed = row(0), corrected = row(1)
        removed.hasAudio = false
        corrected.text = "手动校对"
        let archive = Archive(clips: [removed, corrected])
        XCTAssertNil(archive.nextTranscription(uploading: true, waitingForMac: false, preferred: [removed.id, corrected.id]))
    }
}
