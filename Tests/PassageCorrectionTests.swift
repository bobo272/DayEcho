import XCTest
@testable import DayEchoCore

final class PassageCorrectionTests: XCTestCase {
    private func sample(_ parts: [String] = ["月相。", " 月相。", "\n下一课。"]) -> Clip {
        var cues = [TranscriptCue](), text = ""
        for (number, part) in parts.enumerated() {
            cues.append(.init(milliseconds: 200 + number * 10_000, utf8Offset: text.utf8.count))
            text += part
        }
        return Clip(id: UUID().uuidString, start: Date(), duration: 300, origin: "Apple Watch",
                    text: text, cues: cues, marks: [14])
    }

    func testOnlyTheSelectedOccurrenceChangesAcrossSaveAndReopen() throws {
        let clip = sample()
        let passage = clip.passages()[1]
        let edit = PassageCorrection(source: clip, passage: passage)
        var live = clip
        live.favorite = true
        live.marks = [14, 36]
        live.resumeSeconds = 41
        live.cloudAllowed = false
        live.excludedFromSummary = true
        let changed = try edit.replacing(with: "  月食 🌕 e\u{301}。  \n", in: live)
        let actual = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(actual.text, "月相。 月食 🌕 e\u{301}。\n下一课。")
        XCTAssertEqual(actual.passages().map(\.text), ["月相。", "月食 🌕 e\u{301}。", "下一课。"])
        XCTAssertEqual(actual.cues?.map(\.milliseconds), clip.cues?.map(\.milliseconds))
        XCTAssertEqual(actual.cues?.last?.utf8Offset, "月相。 月食 🌕 e\u{301}。".utf8.count)
        live.text = actual.text
        live.cues = actual.cues
        XCTAssertEqual(actual, live)
    }

    func testFirstLastAndSuccessiveShorterEditsRetainTimesAndWhitespace() throws {
        var clip = sample(["   开始吧。\n", "\t重点。  ", "\n最后一句。 "])
        let timings = clip.cues?.map(\.milliseconds)
        for (index, replacement) in [(2, "好"), (0, "甲"), (1, "👨‍👩‍👧‍👦"), (0, "记录如下")] {
            let previous = clip
            let edit = PassageCorrection(source: clip, passage: clip.passages()[index])
            clip = try edit.replacing(with: replacement, in: clip)
            XCTAssertEqual(clip.cues?.map(\.milliseconds), timings)
            XCTAssertThrowsError(try edit.replacing(with: "又一次", in: clip))
            XCTAssertNotEqual(clip.text, previous.text)
        }
        XCTAssertEqual(clip.text, "   记录如下\n\t👨‍👩‍👧‍👦  \n好 ")
    }

    func testStaleOrRetimedPassagesCannotOverwriteNewerText() {
        let clip = sample(["Café", "今天", "明天"])
        let edit = PassageCorrection(source: clip, passage: clip.passages()[1])
        for kind in 0...6 {
            var newer = clip
            switch kind {
            case 0: newer.text = "Cafe\u{301}今天明天"
            case 1: newer.hasAudio = false
            case 2: newer.duration += 1
            case 3: newer.id = UUID().uuidString
            case 4: newer.cues?[1] = .init(milliseconds: 5_000, utf8Offset: 5)
            case 5: newer.start.addTimeInterval(1)
            default: newer.text += "新结果"
            }
            XCTAssertThrowsError(try edit.replacing(with: "后天", in: newer))
        }
    }

    func testRejectsEmptyInvalidCombinedAndGraphemeBreakingEdits() throws {
        let clip = sample(["甲", "乙", "丙"])
        let combined = try XCTUnwrap(clip.passages().matching("乙丙").first)
        XCTAssertThrowsError(try PassageCorrection(source: clip, passage: combined).replacing(with: "错", in: clip))
        let middle = PassageCorrection(source: clip, passage: clip.passages()[1])
        for text in ["", " \t\n", " 乙 ", "\u{301}合并"] {
            XCTAssertThrowsError(try middle.replacing(with: text, in: clip))
        }
        var invalid = clip
        invalid.cues?[1] = .init(milliseconds: 4_200, utf8Offset: .max)
        let broken = PassageCorrection(source: invalid, passage: clip.passages()[1])
        XCTAssertThrowsError(try broken.replacing(with: "日食", in: invalid))
    }

    func testInvalidatesOnlyDependentJournalsAndRejectsLateTranscription() throws {
        let clip = sample()
        let edit = PassageCorrection(source: clip, passage: clip.passages()[1])
        let digest = Digest(journal: "原来的日志", notes: [], tasks: [], plan: [])
        var store = Archive(clips: [clip], entries: ["before": JournalEntry(digest: digest, ids: ["other"]),
                                                     "today": JournalEntry(digest: digest, ids: [clip.id])])
        try store.apply(edit, text: "月食。")
        XCTAssertEqual(store.entries["today"]?.outdated, true)
        XCTAssertNil(store.entries["before"]?.outdated)
        XCTAssertFalse(store.applyTranscript(clip, original: clip))
        XCTAssertEqual(store.clips.first?.passages()[1].text, "月食。")
        let snapshot = store.clips
        XCTAssertThrowsError(try store.apply(edit, text: "覆盖。"))
        XCTAssertEqual(store.clips, snapshot)
        store.clips.removeAll()
        XCTAssertThrowsError(try store.apply(edit, text: "覆盖。"))
    }
}
