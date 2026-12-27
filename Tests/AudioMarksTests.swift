import XCTest
@testable import DayEchoCore

final class AudioMarksTests: XCTestCase {
    func testPendingStampsFollowTheWrittenPacketBoundaries() throws {
        var pending = AudioMarks.Pending()
        XCTAssertThrowsError(try pending.add(through: 0))
        XCTAssertThrowsError(try pending.add(through: -1))
        XCTAssertTrue(pending.isEmpty)
        try pending.add(through: 4_410)
        try pending.add(through: 4_411)
        XCTAssertThrowsError(try pending.add(through: 4_411)) { error in
            XCTAssertEqual(error.localizedDescription, AudioMarks.Issue.pending.localizedDescription)
        }
        XCTAssertEqual(pending.take(through: 4_409), [])
        XCTAssertEqual(pending.take(through: 4_410), [4_410])
        XCTAssertEqual(pending.take(through: 4_410), [])
        XCTAssertEqual(pending.take(through: 4_900), [4_411])
        XCTAssertTrue(pending.isEmpty)
    }

    func testPendingIsBoundedAndUses64BitFrameIndices() throws {
        var points = AudioMarks.Pending()
        let origin: Int64 = 48_000 * 60 * 60 * 23
        let stamps = (0..<AudioMarks.limit).map { origin + Int64($0) }
        for stamp in stamps { try points.add(through: stamp) }
        XCTAssertThrowsError(try points.add(through: origin + 80))
        XCTAssertEqual(points.take(through: .max), stamps)
        XCTAssertEqual(points.take(through: .max), [])
    }

    func testAnExpiredTapCannotMoveToLaterSpeech() throws {
        var gate = SpeechGate<Int>(continuous: false)
        var points = AudioMarks.Pending()
        XCTAssertNil(gate.bufferedFrom)
        for i in 0..<12 {
            XCTAssertTrue(gate.push(i, duration: 0.25).isEmpty)
            if i == 0 || i == 10 { try points.add(through: Int64(i + 1) * 4_000) }
        }
        let earliest = try XCTUnwrap(gate.bufferedFrom)
        XCTAssertEqual(earliest, 1)
        XCTAssertEqual(points.take(through: Int64(earliest * 16_000)), [4_000])
        XCTAssertFalse(gate.detect(end: 2.75, confidence: 0.9).isEmpty)
        XCTAssertEqual(points.take(through: 48_000), [44_000])
        XCTAssertTrue(points.isEmpty)
        XCTAssertNil(gate.bufferedFrom)
    }

    private func sample() -> Clip {
        Clip(id: UUID().uuidString, start: .now, duration: 300, origin: "Apple Watch", text: "星图", marks: [8, 75, 299])
    }

    func testUsesWholeSecondsWithinAFileEvenOnItsFinalSample() throws {
        XCTAssertEqual(try AudioMarks.adding(at: 0.01, to: nil, duration: 0.01), [0])
        XCTAssertEqual(try AudioMarks.adding(at: 3.2, to: [9, 1], duration: 15), [1, 3, 9])
        XCTAssertEqual(try AudioMarks.adding(at: 300, to: [], duration: 300), [299])
        XCTAssertEqual(AudioMarks.time(0), "00:00")
        XCTAssertEqual(AudioMarks.time(375), "06:15")
        XCTAssertEqual(AudioMarks.time(3661), "1:01:01")
        XCTAssertEqual(AudioMarks.playbackStart(2), 0)
        XCTAssertEqual(AudioMarks.playbackStart(75), 70)
        XCTAssertThrowsError(try AudioMarks.adding(at: 3.99, to: [3], duration: 12))
        for bad in [Double.nan, .infinity, -1, 100, Double.greatestFiniteMagnitude] {
            XCTAssertThrowsError(try AudioMarks.adding(at: bad, to: [], duration: 10))
        }
        XCTAssertThrowsError(try AudioMarks.adding(at: 0, to: [], duration: .nan))
        XCTAssertThrowsError(try AudioMarks.adding(at: 0, to: [], duration: 0))
    }

    func testMalformedAndOverCapacityPayloads() {
        XCTAssertEqual(AudioMarks.valid([-1, Int.max, 2, 5, 2, 3, 1], duration: 5), [1,2,3])
        XCTAssertEqual(AudioMarks.valid([4], duration: .infinity), [])
        XCTAssertEqual(AudioMarks.valid(Array(0...60), duration: 90), [])
        XCTAssertThrowsError(try AudioMarks.adding(at: 62, to: Array(0..<60), duration: 80))
    }

    func testLocalJournalOnlyAndIndependentOfFavoritesAndCorrectedText() throws {
        let clip = sample()
        var book = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(Archive(clips: [clip])))
        XCTAssertEqual(book.search("", filter: .marked).first?.markedSeconds, [8,75,299])
        XCTAssertEqual(book.search("星图", filter: .marked).count, 1)
        XCTAssertTrue(book.search("", filter: .favorites).isEmpty)
        let before = DigestRequest(day: clip.day, clips: book.clips)
        let backup = try JSONEncoder().encode(TextBackup(book))
        let request = try before.encodedBody()
        for data in [backup, request] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"marks\""))
        }
        book.clips[0].marks = [9]
        XCTAssertTrue(before.matches(book.clips))
        var result = clip
        result.text = "星图校对"
        XCTAssertTrue(book.applyTranscript(result, original: clip))
        XCTAssertEqual(book.clips.first?.markedSeconds, [9])
        book.clips[0].hasAudio = false
        XCTAssertTrue(book.search("", filter: .marked).isEmpty)
    }

    func testOldRecordingsRemainUnmarked() throws {
        var row = sample()
        row.marks = nil
        let data = try JSONEncoder().encode(row)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"marks\""))
        XCTAssertEqual(try JSONDecoder().decode(Clip.self, from: data).markedSeconds, [])
    }
}
