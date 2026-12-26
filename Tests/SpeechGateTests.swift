import XCTest
@testable import DayEchoCore

final class SpeechGateTests: XCTestCase {
    private func encoded(_ actions: [SpeechGate<Int>.Action]) -> [String] {
        actions.map {
            switch $0 {
            case let .write(sample, at: start): return "\(sample)@\(Int(start))"
            case .split: return "split"
            case .close: return "close"
            }
        }
    }

    func testQuietBuffersNeverReachFileOnStop() {
        var gate = SpeechGate<Int>(continuous: false)
        for i in 0..<100 { XCTAssertTrue(gate.push(i, duration: 1).isEmpty) }
        XCTAssertTrue(gate.detect(end: 100, confidence: 0.15).isEmpty)
        XCTAssertTrue(gate.detect(end: 6, confidence: 1).isEmpty)
        XCTAssertTrue(gate.finish().isEmpty)
        XCTAssertEqual(gate.saved, 0)
        XCTAssertEqual(gate.elapsed, 100)
    }

    func testFinalWindowCanKeepAShortWordWithoutExtendingTheRecording() {
        var gate = SpeechGate<Int>(continuous: false)
        XCTAssertFalse(gate.hasPendingAudio)
        XCTAssertTrue(gate.push(5, duration: 0.285).isEmpty)
        XCTAssertTrue(gate.hasPendingAudio)
        XCTAssertEqual(encoded(gate.detect(end: 1, confidence: 0.7)), ["5@0"])
        XCTAssertFalse(gate.hasPendingAudio)
        XCTAssertTrue(gate.detect(end: 1.25, confidence: 0.8).isEmpty)
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.elapsed, 0.285, accuracy: 0.00001)
        XCTAssertEqual(gate.saved, gate.elapsed)
    }

    func testFinalWindowOnlyNeededForBufferedAudio() {
        var all = SpeechGate<Int>(continuous: true)
        _ = all.push(0, duration: 0.25)
        XCTAssertFalse(all.hasPendingAudio)
        var quiet = SpeechGate<Int>(continuous: false)
        _ = quiet.push(0, duration: 0.25)
        XCTAssertTrue(quiet.detect(end: 1, confidence: 0.1).isEmpty)
        XCTAssertTrue(quiet.finish().isEmpty)
        XCTAssertEqual(quiet.saved, 0)
        XCTAssertFalse(quiet.hasPendingAudio)
    }

    func testDelayedTriggerIncludesPrerollOnlyOnceAndKeepsTail() {
        var gate = SpeechGate<Int>(continuous: false, tail: 2)
        for i in 0..<5 { _ = gate.push(i, duration: 1) }
        XCTAssertEqual(encoded(gate.detect(end: 5, confidence: 0.7)), ["3@3", "4@4"])
        XCTAssertTrue(gate.detect(end: 5, confidence: 0.9).isEmpty)
        XCTAssertEqual(encoded(gate.push(5, duration: 1)), ["5@5"])
        XCTAssertEqual(encoded(gate.push(6, duration: 1)), ["6@6"])
        XCTAssertEqual(encoded(gate.push(7, duration: 1)), ["close"])
        XCTAssertEqual(encoded(gate.detect(end: 8, confidence: 0.8)), ["7@7"])
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.saved, 5)
        XCTAssertTrue(gate.finish().isEmpty)
    }

    func testContinuousRolloverKeepsEverySampleAndStartOffset() {
        var gate = SpeechGate<Int>(continuous: true, clipLimit: 2)
        XCTAssertEqual(encoded(gate.push(0, duration: 1)), ["0@0"])
        XCTAssertEqual(encoded(gate.push(1, duration: 1)), ["1@1"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["split", "2@2"])
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.saved, gate.elapsed)
        XCTAssertEqual(gate.saved, 3)
    }

    func testSpeechRolloverDoesNotJoinSeparateUtterances() {
        var gate = SpeechGate<Int>(continuous: false, preRoll: 1, tail: 2, clipLimit: 2)
        _ = gate.push(0, duration: 1)
        XCTAssertEqual(encoded(gate.detect(end: 1, confidence: 1)), ["0@0"])
        XCTAssertEqual(encoded(gate.push(1, duration: 1)), ["1@1"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["split", "2@2"])
        XCTAssertEqual(encoded(gate.push(3, duration: 1)), ["close"])
        _ = gate.push(4, duration: 1)
        XCTAssertEqual(encoded(gate.detect(end: 5, confidence: 1)), ["4@4"])
    }

    func testEvictedClassificationCannotOpenANewSilentClip() {
        var gate = SpeechGate<Int>(continuous: false)
        for i in 0..<4 { _ = gate.push(i, duration: 1) }
        // [0, 2) has already been evicted. Only [2, 4) remains.
        XCTAssertTrue(gate.detect(end: 2, confidence: 1).isEmpty)
        XCTAssertTrue(gate.push(4, duration: 1).isEmpty)
        XCTAssertFalse(gate.writing)
        XCTAssertEqual(gate.saved, 0)
        XCTAssertEqual(encoded(gate.detect(end: 3.01, confidence: 0.35)), ["3@3", "4@4"])
    }

    func testInvalidClassificationsDoNotOpenTheMicrophoneBuffer() {
        var gate = SpeechGate<Int>(continuous: false)
        _ = gate.push(0, duration: 1)
        for end in [Double.nan, .infinity, -1, 0] {
            XCTAssertTrue(gate.detect(end: end, confidence: 1).isEmpty)
        }
        for score in [Double.nan, .infinity, 1.001, -1] {
            XCTAssertTrue(gate.detect(end: 1, confidence: score).isEmpty)
        }
        XCTAssertEqual(encoded(gate.detect(end: 1, confidence: 1)), ["0@0"])
    }

    func testMidnightAtFourSampleRatesAndFractionalFrames() throws {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        for rate in [16000.0, 24000.0, 44100.0, 48000.0] {
            let first = try XCTUnwrap(RecordingDay(start: midnight.addingTimeInterval(-0.45), rate: rate))
            XCTAssertEqual(first.frames, Int64((0.45 * rate).rounded()))
            let next = try XCTUnwrap(RecordingDay(start: midnight.addingTimeInterval(-0.1 / rate), rate: rate))
            XCTAssertEqual(next.start, midnight)
            XCTAssertGreaterThan(next.frames, Int64(rate * 3600))
        }
        XCTAssertNil(RecordingDay(start: midnight, rate: .nan))
        XCTAssertNil(RecordingDay(start: midnight, rate: 0))
    }

    func testLongDayNarrowsOnlyTheCurrentPacket() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = try XCTUnwrap(RecordingDay(start: Date(timeIntervalSince1970: 0), rate: 48000, calendar: calendar))
        XCTAssertEqual(day.frames, 4_147_200_000)
        XCTAssertEqual(day.packetCount(after: 0, available: 4096), 4096)
        XCTAssertEqual(day.packetCount(after: day.frames - 22, available: 4096), 22)
        XCTAssertEqual(day.packetCount(after: day.frames, available: 4096), 0)
        XCTAssertNil(RecordingDay(start: Date(), rate: .greatestFiniteMagnitude))
    }

    func testCalendarDayUsesActualLengthAcrossClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let limit = try XCTUnwrap(RecordingDay(start: date, rate: 16000, calendar: calendar))
            XCTAssertEqual(limit.frames, Int64(hours * 3600 * 16000))
        }
    }

    func testNoPrerollStillAllowsFutureSpeech() {
        var gate = SpeechGate<Int>(continuous: false, preRoll: 0, tail: 1)
        XCTAssertTrue(gate.push(0, duration: 1).isEmpty)
        XCTAssertTrue(gate.detect(end: 1, confidence: 0.8).isEmpty)
        XCTAssertEqual(encoded(gate.push(1, duration: 1)), ["1@1"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["close"])
        XCTAssertTrue(gate.finish().isEmpty)
    }
}
