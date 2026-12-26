import XCTest
@testable import DayEchoCore

final class RecordingSpaceTests: XCTestCase {
    func testDifferentStartAndStopReserves() {
        XCTAssertTrue(RecordingSpace.insufficient(0, recording: false))
        XCTAssertTrue(RecordingSpace.insufficient(23_999_999, recording: false))
        XCTAssertFalse(RecordingSpace.insufficient(24_000_000, recording: false))
        XCTAssertFalse(RecordingSpace.insufficient(20_000_000, recording: true))
        XCTAssertFalse(RecordingSpace.insufficient(16_000_000, recording: true))
        XCTAssertTrue(RecordingSpace.insufficient(15_999_999, recording: true))
        XCTAssertTrue(RecordingSpace.insufficient(0, recording: true))
    }

    func testUnknownAndLargeValuesDoNotTriggerFalseStops() {
        for recording in [false, true] {
            for free: Int64? in [nil, -1, 5_000_000_000, Int64.max] {
                XCTAssertFalse(RecordingSpace.insufficient(free, recording: recording))
            }
        }
    }
}
