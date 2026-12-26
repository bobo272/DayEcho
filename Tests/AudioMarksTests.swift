import XCTest
@testable import DayEchoCore

final class AudioMarksTests: XCTestCase {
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
