import XCTest
@testable import DayEchoCore

final class SpeechGateTests: XCTestCase {
    private func encoded(_ actions: [SpeechGate<Int>.Action]) -> [String] {
        actions.map {
            switch $0 {
            case let .write(sample, at: start): return "\(sample)@\(Int(start))"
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
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["close", "2@2"])
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.saved, gate.elapsed)
        XCTAssertEqual(gate.saved, 3)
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

    func testNoPrerollStillAllowsFutureSpeech() {
        var gate = SpeechGate<Int>(continuous: false, preRoll: 0, tail: 1)
        XCTAssertTrue(gate.push(0, duration: 1).isEmpty)
        XCTAssertTrue(gate.detect(end: 1, confidence: 0.8).isEmpty)
        XCTAssertEqual(encoded(gate.push(1, duration: 1)), ["1@1"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["close"])
        XCTAssertTrue(gate.finish().isEmpty)
    }
}
