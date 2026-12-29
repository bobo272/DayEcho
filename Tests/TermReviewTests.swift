import XCTest
@testable import DayEchoCore

final class TermReviewTests: XCTestCase {
    private func lesson(_ parts: [[String]]) -> [Clip] {
        let ids = parts.map { _ in UUID() }
        let start = Clock.parse("2026-11-20 09:00")!
        return parts.enumerated().map { i, phrases in
            var transcript = IndexedTranscript()
            for (n, text) in phrases.enumerated() {
                transcript.append(text, at: 2 + Double(n * 10))
            }
            transcript.finish(duration: 300)
            return Clip(id: ids[i].uuidString, start: start.addingTimeInterval(Double(i * 300)), duration: 300,
                        origin: "Apple Watch", text: transcript.text, cues: transcript.cues.isEmpty ? nil : transcript.cues,
                        previousClipID: i > 0 ? ids[i - 1] : nil)
        }
    }

    func testOnlyCheckedOccurrencesChangeAndAllOriginalTimestampsSurvive() throws {
        var clips = lesson([["前地、前地和前地。", " 再看前地。", "\n不动。"], ["前地原理。"], ["前地。", "后来。"]])
        let ids = clips.map(\.id)
        let plan = try TermReview(" 前地 ", ids: Array(ids.prefix(2)), in: clips.reversed())
        XCTAssertEqual(plan.hits.map(\.part), [1, 1, 1, 1, 2])
        XCTAssertEqual(plan.hits.map(\.timed), [true, true, true, true, false])
        XCTAssertEqual(plan.hits[1].before, "前地、")
        XCTAssertEqual(plan.hits[1].after, "和前地。")
        clips[0].marks = [28]
        clips[0].resumeSeconds = 76
        clips[0].favorite = true
        clips[1].excludedFromSummary = true
        let digest = Digest(journal: "记录", notes: [], tasks: [], plan: [])
        let archive = Archive(clips: clips, entries: ["old": JournalEntry(digest: digest, ids: [ids[1]]),
                                                     "unrelated": JournalEntry(digest: digest, ids: [ids[2]])])
        let revised = try plan.applying([0, 2, 3, 4], replacement: "前递 (Forwarding)", to: archive)
        let first = revised.clips[0]
        XCTAssertEqual(first.text, "前递 (Forwarding)、前地和前递 (Forwarding)。 再看前递 (Forwarding)。\n不动。")
        XCTAssertEqual(first.passages().count, 3)
        XCTAssertEqual(first.cues?.map(\.milliseconds), clips[0].cues?.map(\.milliseconds))
        XCTAssertEqual(first.passages().last?.text, "不动。")
        XCTAssertEqual(first.marks, [28])
        XCTAssertEqual(first.resumeSeconds, 76)
        XCTAssertEqual(first.favorite, true)
        XCTAssertEqual(revised.clips[1].text, "前递 (Forwarding)原理。")
        XCTAssertNil(revised.clips[1].cues)
        XCTAssertEqual(revised.clips[1].excludedFromSummary, true)
        XCTAssertEqual(revised.clips[2], clips[2])
        XCTAssertTrue(revised.entries["old"]?.outdated == true)
        XCTAssertFalse(revised.entries["unrelated"]?.outdated == true)
        XCTAssertEqual(archive.clips, clips)
    }

    func testCannotConsumeTwoPassagesOrTwoFilesAndNeverFlattensDamagedCues() throws {
        var clips = lesson([["了解前", "地的机制。前"], ["地不能拼接。"], ["前地。", "前地。"]])
        clips[2].cues?[1] = .init(milliseconds: 10_000, utf8Offset: 1)
        let plan = try TermReview("前地", ids: clips.map(\.id), in: clips)
        XCTAssertTrue(plan.hits.isEmpty)
        XCTAssertThrowsError(try TermReview(" \n ", ids: clips.map(\.id), in: clips))
    }

    func testNoPartialWriteWhenAudioOrTextChangedAndNoActiveOrImplicitSelection() throws {
        let clips = lesson([["Cache 内存。", "下一级。"], ["Cache 替换。", "写回。"]])
        let plan = try TermReview("Cache", ids: clips.map(\.id), in: clips)
        let archive = Archive(clips: clips)
        for selected: Set<Int> in [[], [1, 2], [-1]] {
            XCTAssertThrowsError(try plan.applying(selected, replacement: "高速缓存", to: archive))
        }
        for replacement in ["Cache", "  ", "\n"] {
            XCTAssertThrowsError(try plan.applying([1], replacement: replacement, to: archive))
        }
        XCTAssertThrowsError(try plan.applying([0, 1], replacement: "缓存", to: archive, activeID: clips[1].id))
        for change in 0...4 {
            var changed = archive
            switch change {
            case 0: changed.clips[1].text += "新文字"
            case 1: changed.clips[1].cues = nil
            case 2: changed.clips[1].hasAudio = false
            case 3: changed.clips[1].previousClipID = nil
            default: changed.remove(clips[1].id)
            }
            XCTAssertThrowsError(try plan.applying([0, 1], replacement: "缓存", to: changed))
            XCTAssertEqual(changed.clips[0], clips[0])
        }
    }

    func testExactMatchRespectsCaseAndExtendedCharacters() throws {
        let clips = lesson([["Cache cache CAFE café cafe\u{301}", "👨‍👩‍👧‍👦 和 👨"], ["CAFÉ"]])
        func find(_ term: String) throws -> TermReview { try TermReview(term, ids: clips.map(\.id), in: clips) }
        for token in ["Cache", "👨", "café", "cafe\u{301}", "CAFE"] {
            XCTAssertEqual(try find(token).hits.count, 1, token)
        }
        XCTAssertTrue(try find("cafe").hits.isEmpty)
        let result = try find("👨").applying([0], replacement: "同学", to: Archive(clips: clips))
        XCTAssertEqual(result.clips[0].passages()[1].text, "👨‍👩‍👧‍👦 和 同学")
    }

    func testReplacementCannotJoinTheCharactersNextToTheChosenWord() throws {
        let clips = lesson([["aXb", "第二句"], ["👨X👩"]])
        let review = try TermReview("X", ids: clips.map(\.id), in: clips)
        let source = Archive(clips: clips)
        XCTAssertThrowsError(try review.applying([0], replacement: "\u{301}", to: source))
        XCTAssertThrowsError(try review.applying([1], replacement: "\u{200d}", to: source))
        XCTAssertEqual(try review.applying([0], replacement: "e\u{301}", to: source).clips[0].text,
                       "ae\u{301}b第二句")
    }
}
