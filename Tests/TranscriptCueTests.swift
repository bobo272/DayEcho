import XCTest
@testable import DayEchoCore

final class TranscriptCueTests: XCTestCase {
    func clip(_ value: IndexedTranscript) -> Clip {
        Clip(id: UUID().uuidString, start: Clock.parse("2026-12-26 09:00")!, duration: 4000,
             origin: "Apple Watch", text: value.text, cues: value.cues)
    }

    func testSentenceBoundariesAndUnicodeRoundTrip() throws {
        var words = IndexedTranscript()
        words.append(" \n 月亮", at: 0.5)
        words.append("🌕。", at: 2.5)
        words.append("全食发生时，", at: 4.75)
        words.append("大气层散射。", at: 6)
        words.append("e\u{301} 与重音 ", at: 14)
        words.append("🇨🇳 记录结束 \n", at: 3682)
        words.finish(duration: 4000)
        let item = clip(words)
        XCTAssertEqual(item.text, "月亮🌕。全食发生时，大气层散射。e\u{301} 与重音 🇨🇳 记录结束")
        let reopened = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(reopened.passages().map(\.text), ["月亮🌕。","全食发生时，大气层散射。","e\u{301} 与重音","🇨🇳 记录结束"])
        XCTAssertEqual(reopened.passages().map(\.time), ["00:00","00:04","00:14","1:01:22"])
        XCTAssertEqual(reopened.passages()[1].start, 4.75)
    }

    func testInvalidTimesAndSingleSegmentKeepAllText() {
        var words = IndexedTranscript()
        words.append("你好",at:0.5)
        for time in [-1, .nan, .infinity, 0.5, 1, 9000] { words.append("。", at: time) }
        words.finish(duration: 30)
        XCTAssertEqual(words.text, "你好" + String(repeating: "。", count: 6))
        XCTAssertTrue(clip(words).passages().isEmpty)
        var missing = IndexedTranscript()
        missing.append("开始",at:.nan)
        missing.append("结束",at:18)
        missing.finish(duration: 32)
        XCTAssertTrue(missing.cues.isEmpty)
    }

    func testCorruptOffsetsCannotSplitGraphemesOrCrash() {
        var recording = clip(IndexedTranscript())
        recording.text = "🍎e\u{301}观测"
        let start = TranscriptCue(milliseconds: 25, utf8Offset: 0)
        for (ms, offset) in [(200, -1), (200, Int.max), (200, 5), (200, 1), (20, 4), (25, 4), (4_000_000, 4)] {
            recording.cues = [start,.init(milliseconds: ms, utf8Offset: offset)]
            XCTAssertTrue(recording.passages().isEmpty)
        }
        recording.cues = [start,.init(milliseconds: 10_000, utf8Offset: 4)]
        XCTAssertEqual(recording.passages().count, 2)
        recording.hasAudio = false
        XCTAssertTrue(recording.passages().isEmpty)
    }

    func testNoTimingsInSummaryOrBackup() throws {
        var value = IndexedTranscript()
        value.append("第一段。", at: 0.5)
        value.append("第二段。", at: 11)
        let row = clip(value)
        var original = row
        original.cues = nil
        original.text = ""
        var archive = Archive(clips:[original])
        XCTAssertTrue(archive.applyTranscript(row, original: original))
        XCTAssertEqual(archive.clips[0].passages().count, 2)
        let request = try DigestRequest(day:row.day, clips:[row]).encodedBody()
        let backup = try JSONEncoder().encode(TextBackup(archive))
        for data in [request, backup] {
            let json = String(decoding:data, as:UTF8.self)
            XCTAssertFalse(json.contains("cues"))
            XCTAssertFalse(json.contains("utf8Offset"))
            XCTAssertTrue(json.contains(row.text))
        }
    }

    func testPhraseSpanningTwoSegmentsStartsAtTheEarlierTime() {
        let rows = [TranscriptPassage(id: 0, start: 4, text: "接下来观察猎户"),
                    TranscriptPassage(id: 1, start: 125, text: "座大星云 M42。"),
                    TranscriptPassage(id: 2, start: 140, text: "在冬天观测。")]
        XCTAssertEqual(rows.matching("猎户座").map(\.start), [4])
        XCTAssertEqual(rows.matching("m42").map(\.start), [125])
        XCTAssertEqual(rows.matching("02:05 大星云").map(\.id), [1])
        XCTAssertTrue(rows.matching("土星").isEmpty)
        XCTAssertEqual(rows.matching(" "), rows)
    }

    func testBoundedMetadataOverAFullDay() {
        var value = IndexedTranscript()
        for t in 0..<86_400 { value.append("课", at: Double(t)) }
        value.finish(duration: 86_400)
        var row = clip(value)
        row.duration = 86_400
        let timed = row.passages()
        XCTAssertEqual(timed.count, 8640)
        XCTAssertEqual(timed.map(\.text).joined(), value.text)
    }
}
