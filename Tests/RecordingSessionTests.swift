import XCTest
@testable import DayEchoCore

final class RecordingSessionTests: XCTestCase {
    private let today = Clock.parse("2026-12-27 18:00")!
    private func sample(_ date: String = "2026-12-27 10:00", hours: Double = 1, end: Int = 80) -> RecordingSession {
        RecordingSession(startedAt: Clock.parse(date)!, elapsed: hours * 3600, saved: hours * 900,
                         continuous: false, startPercent: 90, endPercent: end, reason: "手动结束", batteryOnly: true)
    }

    func testOnlyKnownStopsAreReportedAndOldReportsUseElapsedIncludingSilence() throws {
        var row = sample()
        row.saved = 0
        for reason in ["手动结束", "到时停止", "不认识的原因"] {
            row.finish(reason, at: today)
            XCTAssertNil(row.interruptionDetectedAt)
            XCTAssertTrue(RecordingInterruption.on(row.day, in: [row], now: today).isEmpty)
        }
        row.reason = "系统中断"
        let data = try JSONEncoder().encode(row)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("interruptionDetectedAt"))
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: data)
        let notice = try XCTUnwrap(RecordingInterruption.on(row.day, in: [decoded], now: today).first)
        XCTAssertTrue(notice.estimated)
        XCTAssertEqual(Clock.time(notice.time), "11:00")
        XCTAssertNil(notice.nextStart)
    }

    func testReportsUseTheDetectionDayAndOnlyTheNextKnownStart() throws {
        var interrupted = sample("2026-12-26 23:55", hours: 0.1)
        let event = Clock.parse("2026-12-27 00:02")!
        interrupted.finish("音频断流", at: event)
        let following = sample("2026-12-27 00:04")
        let records = [sample(), following, interrupted]
        XCTAssertTrue(RecordingInterruption.on(interrupted.day, in: records, now: today).isEmpty)
        let result = try XCTUnwrap(RecordingInterruption.on(following.day, in: records, now: today).first)
        XCTAssertEqual(result.cause, .stream)
        XCTAssertFalse(result.estimated)
        XCTAssertEqual(result.time, event)
        XCTAssertEqual(result.nextStart, following.startedAt)
        let encoded = try JSONEncoder().encode(interrupted)
        XCTAssertEqual(try JSONDecoder().decode(RecordingSession.self, from: encoded), interrupted)
        interrupted.finish("录音异常", at: today)
        XCTAssertEqual(interrupted.interruptionDetectedAt, event)
    }

    func testInvalidAndOverlappingReportsCannotInventAnInterruptionInterval() throws {
        var stop = sample()
        stop.finish("低电量保护", at: stop.startedAt.addingTimeInterval(stop.elapsed))
        let overlap = sample("2026-12-27 10:59")
        var later = sample("2026-12-27 15:00")
        later.finish("录音异常", at: Clock.parse("2026-12-27 16:01")!)
        let result = RecordingInterruption.on(stop.day, in: [later, stop, overlap], now: today)
        XCTAssertEqual(result.map(\.cause), [.error, .battery])
        XCTAssertTrue(result.allSatisfy { $0.nextStart == nil })
        for time in [stop.startedAt.addingTimeInterval(-1), today.addingTimeInterval(1)] {
            stop.finish("手动结束")
            stop.finish("系统中断", at: time)
            XCTAssertTrue(RecordingInterruption.on(stop.day, in: [stop], now: today).isEmpty)
        }
        later.saved = later.elapsed + 1
        XCTAssertTrue(RecordingInterruption.on(later.day, in: [later], now: today).isEmpty)
    }

    func testWeightedRateOnlyIncludesVerifiedBatterySessions() {
        let first = sample("2026-12-21 00:00", hours: 2, end: 84)
        let next = sample(hours: 1, end: 81)
        let tooShort = sample(hours: 0.4)
        var plugged = sample()
        plugged.batteryOnly = false
        XCTAssertNil(plugged.drainPerHour)
        var oldBuild = sample()
        oldBuild.batteryOnly = nil
        var otherMode = sample()
        otherMode.continuous = true
        let list = [first, next, plugged, oldBuild, tooShort, otherMode,
                    sample("2026-12-20 23:59"), sample("2026-12-27 18:01"), sample(end: 92)]
        let result = RecordingOverview(list, continuous: false, now: today)
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.batterySamples, 2)
        XCTAssertEqual(result.dropPerHour, 5)
        XCTAssertEqual(RecordingOverview(list, continuous: true, now: today).count, 1)
        XCTAssertNil(RecordingOverview([oldBuild, plugged], continuous: false, now: today).dropPerHour)
        XCTAssertEqual(RecordingOverview([sample(end: 90)], continuous: false, now: today).dropPerHour, 0)
    }

    func testOutboxSurvivesRelaunchDoesNotDuplicateAndCapsHistory() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let outbox = SessionOutbox(file: file)
        let old = sample("2026-12-20 11:00")
        try outbox.append(old)
        try outbox.append(old)
        XCTAssertEqual(try SessionOutbox(file: file).load(), [old])
        try outbox.remove(UUID())
        XCTAssertEqual(try outbox.load().count, 1)
        var invalid = sample()
        invalid.saved = invalid.elapsed + 2
        try outbox.append(invalid)
        XCTAssertEqual(try outbox.load().count, 1)
        for i in 0..<60 {
            var row = sample()
            row.startedAt = today.addingTimeInterval(-Double(i))
            try outbox.append(row)
        }
        let restored = try SessionOutbox(file: file).load()
        XCTAssertEqual(restored.count, 60)
        XCTAssertFalse(restored.contains(old))
        try outbox.remove(restored[0].id)
        try outbox.remove(restored[0].id)
        XCTAssertEqual(try outbox.load().count, 59)
        try Data("damaged".utf8).write(to: file)
        XCTAssertThrowsError(try outbox.append(old))
        XCTAssertEqual(try Data(contentsOf:file), Data("damaged".utf8))
    }
}
