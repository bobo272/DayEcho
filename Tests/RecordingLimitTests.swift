import XCTest
@testable import DayEchoCore

final class RecordingLimitTests: XCTestCase {
    func testUncappedRecordingPreservesLargeSampleClock() throws {
        let window = try XCTUnwrap(RecordingWindow(.manual, rate: 48_000))
        XCTAssertNil(window.end)
        XCTAssertNil(RecordingLimit.manual.remaining(at: 300))
        XCTAssertEqual(window.packet(after: 4_147_200_000, available: 4_096), 4_096)
        XCTAssertEqual(window.packet(after: -1, available: 4_096), 0)
    }

    func testEveryPresetStopsOnTheLastPermittedFrame() throws {
        for choice in RecordingLimit.allCases where choice != .manual {
            for rate in [8_000, 16_000, 24_000, 44_100, 48_000, 96_000] {
                let window = try XCTUnwrap(RecordingWindow(choice, rate: Double(rate)))
                let end = Int64(choice.rawValue * 60) * Int64(rate)
                XCTAssertEqual(window.end, end)
                XCTAssertEqual(window.packet(after: end - 4096, available: 4096), 4096)
                XCTAssertEqual(window.packet(after: end - 103, available: 4096), 103)
                XCTAssertEqual(window.packet(after: end - 1, available: .max), 1)
                XCTAssertEqual(window.packet(after: end, available: 4096), 0)
                XCTAssertEqual(window.packet(after: .max, available: .max), 0)
            }
        }
    }

    func testSilenceCountsAndCountdownNeverBecomesNegative() {
        let cap = RecordingLimit.shortClass
        XCTAssertEqual(cap.remaining(at: 0), 2700)
        XCTAssertEqual(cap.remaining(at: 2699.3), 1)
        XCTAssertEqual(cap.remaining(at: 2700), 0)
        XCTAssertEqual(cap.remaining(at: 2811), 0)
        XCTAssertNil(cap.remaining(at: .nan))
        XCTAssertNil(cap.remaining(at: -10))
        for value in [-1.0, .nan, .infinity, 0, 1e-9, Double.greatestFiniteMagnitude] {
            XCTAssertNil(RecordingWindow(.twoHours, rate: value))
        }
    }
}
