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

    func testExplicitBookmarkUsesOnlyTheExistingReserveThenReturnsToSpeechFiltering() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        XCTAssertTrue(gate.retainBookmark().isEmpty)
        for i in 0..<10 { XCTAssertTrue(gate.push(i, duration: 1).isEmpty) }
        XCTAssertEqual(encoded(gate.retainBookmark()), ["6@6", "7@7", "8@8", "9@9"])
        XCTAssertTrue(gate.detect(end: 8, confidence: 1).isEmpty)
        for i in 10..<15 { XCTAssertEqual(encoded(gate.push(i, duration: 1)), ["\(i)@\(i)"]) }
        XCTAssertEqual(encoded(gate.push(15, duration: 1)), ["close"])
        XCTAssertEqual(gate.saved, 9)
        XCTAssertTrue(gate.finish().isEmpty)
        XCTAssertTrue(gate.retainBookmark().isEmpty)
    }

    func testBookmarkDuringSpeechExtendsTheTailWithoutDuplicatingSamplesOrOverrunningStop() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        for i in 0..<3 { _ = gate.push(i, duration: 1) }
        XCTAssertEqual(encoded(gate.detect(end: 3, confidence: 1)), ["1@1", "2@2"])
        for i in 3..<7 { _ = gate.push(i, duration: 1) }
        XCTAssertTrue(gate.retainBookmark().isEmpty)
        for i in 7..<10 { XCTAssertEqual(encoded(gate.push(i, duration: 1)), ["\(i)@\(i)"]) }
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.saved, 9)
        XCTAssertEqual(gate.elapsed, 10)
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

    func testDelayedClassifierKeepsWindowWithoutSavingUnrelatedSilence() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        for i in 0..<16 { _ = gate.push(i, duration: 0.5) }
        // Speech was in [4, 5). A three-second delay must not lose the beginning.
        XCTAssertEqual(gate.bufferedFrom, 4)
        XCTAssertTrue(gate.detect(end: 4.99, confidence: 0.95).isEmpty)
        let saved = encoded(gate.detect(end: 5, confidence: 0.95))
        XCTAssertEqual(saved, ["8@4", "9@4", "10@5", "11@5", "12@6", "13@6", "14@7", "15@7"])
        XCTAssertTrue(gate.detect(end: 5, confidence: 0.95).isEmpty)
        for i in 16..<20 { _ = gate.push(i, duration: 0.5) }
        XCTAssertEqual(encoded(gate.push(20, duration: 0.5)), ["close"])
        XCTAssertEqual(gate.saved, 6)
        XCTAssertTrue(gate.finish().isEmpty)
    }

    func testPromptClassificationsStillSaveOnlyNormalPreroll() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        for i in 0..<720 { _ = gate.push(i, duration: 0.5) }
        XCTAssertEqual(gate.bufferedFrom, 356)
        XCTAssertTrue(gate.detect(end: 359.5, confidence: 0.349).isEmpty)
        XCTAssertEqual(encoded(gate.detect(end: 359.5, confidence: 0.35)),
                       ["716@358", "717@358", "718@359", "719@359"])
        XCTAssertEqual(gate.saved, 2)
        XCTAssertNil(gate.bufferedFrom)
    }

    func testPacketClockTracksTheAnalyzersFrameClockAtTheDelayLimit() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        let count = 30_000, packet = 4096, rate = 48_000.0
        for i in 0..<count { _ = gate.push(i, duration: Double(packet) / rate) }
        let now = Double(count * packet) / rate
        XCTAssertEqual(gate.elapsed, now, accuracy: 1e-10)
        XCTAssertTrue(gate.detect(end: now - 3 - 1 / rate, confidence: 1).isEmpty)
        let audio = gate.detect(end: now - 3, confidence: 1)
        guard case let .write(_, at: start) = audio.first else { return XCTFail("Lost the last window") }
        XCTAssertLessThanOrEqual(start, now - 4)
        XCTAssertGreaterThan(start, now - 4 - Double(packet) / rate)
    }

    func testWindowStartsMidPacketAndCannotReopenClosedTail() {
        var gate = SpeechGate<Int>(continuous: false, analysisWindow: 1)
        for i in 0..<8 { _ = gate.push(i, duration: 1) }
        XCTAssertEqual(encoded(gate.detect(end: 5.75, confidence: 0.7)), ["4@4", "5@5", "6@6", "7@7"])
        for i in 8..<13 { _ = gate.push(i, duration: 1) }
        XCTAssertTrue(gate.detect(end: 5.75, confidence: 1).isEmpty)
        XCTAssertTrue(gate.finish().isEmpty)
        XCTAssertEqual(gate.saved, 7)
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

    func testGateLeavesPacketsIntactForTheEncoderAtTheFileBoundary() {
        var gate = SpeechGate<Int>(continuous: true)
        XCTAssertEqual(encoded(gate.push(0, duration: 299)), ["0@0"])
        XCTAssertEqual(encoded(gate.push(1, duration: 2)), ["1@299"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["2@301"])
        XCTAssertEqual(encoded(gate.finish()), ["close"])
        XCTAssertEqual(gate.saved, gate.elapsed)
        XCTAssertEqual(gate.saved, 302)
    }

    func testSpeechGateDoesNotJoinSeparateUtterances() {
        var gate = SpeechGate<Int>(continuous: false, preRoll: 1, tail: 2)
        _ = gate.push(0, duration: 1)
        XCTAssertEqual(encoded(gate.detect(end: 1, confidence: 1)), ["0@0"])
        XCTAssertEqual(encoded(gate.push(1, duration: 1)), ["1@1"])
        XCTAssertEqual(encoded(gate.push(2, duration: 1)), ["2@2"])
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
            XCTAssertEqual(first.fileFrames, first.frames)
            XCTAssertEqual(first.packetCount(after: first.frames - 22, available: 4096), 22)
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
        XCTAssertEqual(day.fileFrames, 14_400_000)
        XCTAssertEqual(day.packetCount(after: 0, available: 4096), 4096)
        XCTAssertEqual(day.packetCount(after: day.fileFrames - 22, available: 4096), 22)
        XCTAssertEqual(day.packetCount(after: day.fileFrames, available: 4096), 0)
        XCTAssertEqual(day.packetCount(after: -1, available: 4096), 0)
        XCTAssertNil(RecordingDay(start: Date(), rate: .greatestFiniteMagnitude))
    }

    func testTimedClassesHaveNoExtraTailFileForUnalignedPackets() throws {
        let start = Calendar(identifier: .gregorian).startOfDay(for: Date()).addingTimeInterval(3600)
        for rate in [16_000, 44_100, 48_000] {
            let day = try XCTUnwrap(RecordingDay(start: start, rate: Double(rate)))
            for packet in [1024, 4096, 8192] {
                for minutes in [45, 90, 120] {
                    var written: Int64 = 0
                    var files = 0
                    var remaining = rate * minutes * 60
                    while remaining > 0 {
                        var available = min(packet, remaining)
                        remaining -= available
                        while available > 0 {
                            let count = day.packetCount(after: written, available: available)
                            guard count > 0, count <= available else { return XCTFail("Invalid packet split") }
                            available -= count
                            written += Int64(count)
                            if written == Int64(rate * 300) {
                                files += 1
                                written = 0
                            }
                        }
                    }
                    XCTAssertEqual(files, minutes / 5)
                    XCTAssertEqual(written, 0)
                }
            }
        }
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
