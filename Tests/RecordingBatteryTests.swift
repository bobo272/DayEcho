import XCTest
@testable import DayEchoCore

final class RecordingBatteryTests: XCTestCase {
    let now = Clock.parse("2026-12-30 18:00")!

    func recording(_ minutes: Double, drop: Int = 6, continuous: Bool = false) -> RecordingSession {
        RecordingSession(startedAt: now.addingTimeInterval(-14400), elapsed: minutes * 60,
            saved: 60, continuous: continuous, startPercent: 76, endPercent: 76 - drop,
            reason: "到时停止", batteryOnly: true)
    }

    func testComparesActualDropsAndOnlySummarizesThreeOrMoreInTheSameMode() {
        var rows = [recording(40, drop: 9), recording(50, drop: 3), recording(45, drop: 12, continuous: true)]
        func result() -> RecordingBattery { RecordingBattery(rows, around: .shortClass, now: now) }
        XCTAssertEqual(result().minutes, 40...50)
        XCTAssertEqual(result().speech.samples.count, 2)
        XCTAssertNil(result().speech.medianDrop)
        var manual = recording(44, drop: 4)
        manual.saved = 0
        manual.reason = "手动结束"
        rows += [manual, manual, recording(39.99), recording(50.01), recording(90)]
        XCTAssertEqual(result().speech.samples.count, 3)
        XCTAssertEqual(result().speech.medianDrop, 4)
        XCTAssertEqual(result().continuous.samples.first?.drop, 12)
        XCTAssertNil(result().continuous.medianDrop)
        rows.append(recording(46, drop: 7))
        XCTAssertEqual(result().speech.medianDrop, 5.5)
    }

    func testUnverifiedChargeStateStopsAndIncompleteOrRisingLevelsDoNotCount() {
        var rows = (0..<10).map { _ in recording(90) }
        rows[0].startPercent = nil
        rows[1].endPercent = nil
        rows[2].batteryOnly = nil
        rows[3].batteryOnly = false
        rows[4].endPercent = 88
        rows[5].reason = "低电量保护"
        rows[6].reason = "系统中断"
        rows[7].endPercent = -1
        rows[8].saved = rows[8].elapsed + 15
        rows[9].endPercent = 76
        let view = RecordingBattery(rows, around: .longClass, now: now)
        XCTAssertEqual(view.stopped, 2)
        XCTAssertEqual(view.missingReadings, 5)
        XCTAssertEqual(view.speech.samples.map(\.drop), [0])
    }

    func testThirtyDaysOfCompletedSessionsAndNoShorterThanThirtyMinutes() {
        var rows = [recording(30), recording(30), recording(30), recording(29.99), recording(35)]
        rows[0].startedAt = Clock.parse("2026-12-01 00:00")!
        rows[1].startedAt = rows[0].startedAt.addingTimeInterval(-1)
        rows[2].startedAt = now.addingTimeInterval(-59)
        let view = RecordingBattery(rows, around: .halfHour, now: now)
        XCTAssertEqual(view.minutes, 30...35)
        XCTAssertEqual(view.speech.samples.map(\.id), [rows[4].id, rows[0].id])
        XCTAssertTrue(RecordingBattery(rows, around: .manual, now: now).speech.samples.isEmpty)
    }
}
