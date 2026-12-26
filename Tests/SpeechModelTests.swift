import XCTest
@testable import DayEchoCore

final class SpeechModelTests: XCTestCase {
    private let start = Clock.parse("2026-12-26 10:00")!
    private func row(_ id: String) -> Clip {
        Clip(id: id, start: start, duration: 120, origin: "Watch")
    }

    func testReusesInstalledModelAndPrefersSpeechWhenBothReady() {
        let states: [SpeechModel.Availability] = [.unavailable, .downloadable, .downloading, .installed]
        for primary in states {
            let fallback = SpeechModel.choose(speech: primary, dictation: .installed)
            XCTAssertTrue(fallback.ready)
            XCTAssertEqual(fallback.engine, primary == .installed ? .speech : .dictation)
            XCTAssertEqual(SpeechModel.choose(speech: .installed, dictation: primary).engine, .speech)
            XCTAssertEqual(SpeechModel.choose(speech: primary, dictation: primary).engine, .speech)
        }
        XCTAssertEqual(SpeechModel.choose(speech: .unavailable, dictation: .downloadable).engine, .dictation)
        XCTAssertEqual(SpeechModel.choose(speech: .downloadable, dictation: .downloading).availability, .downloading)
        XCTAssertFalse(SpeechModel.choose(speech: .unavailable, dictation: .unavailable).ready)
    }

    func testTwoIndependentQueuesPreserveConsent() {
        var online = row("cloud")
        online.cloudAllowed = true
        var imported = row("local-only")
        imported.cloudAllowed = true
        imported.localOnly = true
        let first = row("device")
        let archive = Archive(clips: [first, imported, online])
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: false, waitingForModel: true)?.id, "cloud")
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: true)?.id, "device")
        XCTAssertNil(archive.nextTranscription(uploading: false, waitingForMac: false, waitingForModel: true))
        XCTAssertNil(archive.nextTranscription(uploading: true, waitingForMac: true, waitingForModel: true))
        XCTAssertTrue(imported.waitingLocally(uploading: true))
        XCTAssertTrue(first.waitingLocally(uploading: true))
        XCTAssertFalse(online.waitingLocally(uploading: true))
    }

    func testReadyModelOnlyClearsOldLocalErrors() {
        var rows = (0..<9).map { row(String($0)) }
        for i in rows.indices { rows[i].problem = "请先下载普通话语音模型" }
        rows[0].problem = "此设备暂不支持本地普通话转写"
        rows[1].problem = "普通话模型正在下载，稍后重试"
        rows[1].localOnly = true
        rows[3].text = "保留我的校对"
        rows[4].hasAudio = false
        rows[5].cloudAllowed = true
        rows[6].pendingNetwork = true
        rows[7].problem = "未识别出清晰的人声，请回听原录音"
        rows[8].problem = "文件无法读取"
        var archive = Archive(clips: rows)
        XCTAssertEqual(archive.resumeLocalModelFailures(), 3)
        XCTAssertEqual(archive.resumeLocalModelFailures(), 0)
        XCTAssertEqual(archive.clips.filter { $0.waitingLocally(uploading:true) }.map(\.id), ["0","1","2"])
        XCTAssertEqual(archive.clips[1].localOnly, true)
        XCTAssertEqual(archive.clips[3].text, "保留我的校对")
        XCTAssertEqual(archive.clips.suffix(6).map(\.problem), rows.suffix(6).map(\.problem))
    }

    func testWaitingOnModelDoesNotPublishPartialJournal() {
        var note = row("note")
        note.text = "课堂笔记"
        let waiting = row("waiting")
        let archive = Archive(clips: [note,waiting])
        XCTAssertTrue(archive.pendingDigests(now:start.addingTimeInterval(86400)).isEmpty)
        XCTAssertEqual(DigestRequest(day:note.day,clips:archive.clips).clips.map(\.id), ["note"])
    }
}
