import XCTest
@testable import DayEchoCore

final class LocalSummaryTests: XCTestCase {
    private let day = "2026-12-27"
    private func note(_ text: String, at time: String = "2026-12-27 12:00") -> Clip {
        Clip(id: UUID().uuidString, start: Clock.parse(time)!, duration: 0, origin: "手记",
             hasAudio: false, text: text)
    }

    func testPreviewNeverDisplaysUnknownDiagnosticsOrMislabelsThemAsLengthErrors() {
        let diagnostic = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "私人原文 4712"])
        let failure = LocalSummary.Failure(sanitizing: diagnostic)
        XCTAssertEqual(failure, .interrupted)
        XCTAssertFalse(failure.localizedDescription.contains("4712"))
        XCTAssertFalse(failure.localizedDescription.contains("长度"))
        for safe in [LocalSummary.Failure.tooLong, .busy, .declined, .timeout, .notReady, .language] {
            XCTAssertEqual(LocalSummary.Failure(sanitizing: safe), safe)
            XCTAssertNotEqual(failure.localizedDescription, safe.localizedDescription)
        }
    }

    func testOnlySelectedReadyTextInTimeOrderWithoutIdentifiers() async throws {
        var privateNote = note("不参与")
        privateNote.excludedFromSummary = true
        let input = DigestRequest(day: day, clips: [
            note("下午", at: "2026-12-27 15:00"), note(" \n"), privateNote,
            note("昨天", at: "2026-12-26 12:00"), note("中午")
        ])
        let value = try await LocalSummary.generate(input) { prompt in
            XCTAssertEqual(prompt, "2026-12-27\n12:00  中午\n15:00  下午")
            return " 摘要\n"
        }
        XCTAssertEqual(value, "摘要")
    }

    func testLongClipPreservesWholeCharactersAndSummarizesEveryPart() async throws {
        let original = String(repeating: "课👩🏽‍🔬e\u{301}", count: 360)
        let input = DigestRequest(day: day, clips: [note(original)])
        var fragments = [String]()
        let summary = try await LocalSummary.generate(input) { prompt in
            let header = self.day + "\n12:00  "
            XCTAssertTrue(prompt.hasPrefix(header))
            let text = String(prompt.dropFirst(header.count))
            XCTAssertLessThanOrEqual(text.utf8.count + 7, LocalSummary.pageBytes)
            fragments.append(text)
            return "要点\(fragments.count)"
        }
        XCTAssertGreaterThan(fragments.count, 1)
        XCTAssertEqual(fragments.flatMap { Array($0) }, Array(original))
        XCTAssertTrue(fragments.joined().utf8.elementsEqual(original.utf8))
        XCTAssertEqual(summary, (1...fragments.count).map { "第 \($0) 段\n要点\($0)" }.joined(separator: "\n\n"))
    }

    func testInvalidOrOversizeSelectionNeverStartsGeneration() async throws {
        let full = String(repeating: "课", count: 990)
        let grapheme = "e" + String(repeating: "\u{301}", count: 1600)
        for clips in [[note(" ")], [note(grapheme)], Array(repeating: note(full), count: LocalSummary.maxPages + 1)] {
            do {
                _ = try await LocalSummary.generate(DigestRequest(day: day, clips: clips)) { _ in
                    XCTFail("No partial preview")
                    return "unexpected"
                }
                XCTFail("Expected a visible error")
            } catch is LocalSummary.Failure {}
        }
    }

    func testLongLecturePrefersSentenceBreaksAndKeepsFollowingTextAndTime() throws {
        let first = String(repeating: "观察月相", count: 200) + "。"
        let second = String(repeating: "复习记录", count: 120) + "！"
        let input = DigestRequest(day: day, clips: [note(first + second)])
        XCTAssertEqual(try LocalSummary.pages(input), ["12:00  " + first, "12:00  " + second])

        let separate = DigestRequest(day: day, clips: [note(first), note(second, at: day + " 12:05")])
        XCTAssertEqual(try LocalSummary.pages(separate), ["12:00  " + first, "12:05  " + second])
    }

    func testFiveMinuteClipsFitOneLectureWithoutLosingTimesOrText() throws {
        let clips = (0..<9).map { index in
            let time = String(format: "08:%02d", index * 5)
            let text = String(repeating: "第\(index)节，记录月相。", count: 126)
            return note(text, at: day + " " + time)
        }
        let input = DigestRequest(day: day, clips: clips)
        let pages = try LocalSummary.pages(input)
        XCTAssertLessThanOrEqual(pages.count, LocalSummary.maxPages)
        var original = [String: String]()
        for page in pages {
            XCTAssertLessThanOrEqual(page.utf8.count, LocalSummary.pageBytes)
            for row in page.split(separator: "\n") {
                XCTAssertTrue(row.dropFirst(5).hasPrefix("  "))
                original[String(row.prefix(5)), default: ""] += row.dropFirst(7)
            }
        }
        XCTAssertEqual(original.count, clips.count)
        for line in input.clips {
            XCTAssertTrue(try XCTUnwrap(original[line.time]).utf8.elementsEqual(line.text.utf8))
        }
    }

    func testRepackingMovesAnOversizedFirstGraphemeToTheNextPage() throws {
        let first = String(repeating: "a", count: 2981)
        let clips = (1...12).map { minute in
            note("👩🏽‍🔬" + String(repeating: "月", count: 510), at: day + String(format: " 12:%02d", minute))
        }
        let pages = try LocalSummary.pages(DigestRequest(day: day, clips: [note(first)] + clips))
        XCTAssertEqual(pages.first, "12:00  " + first)
        XCTAssertTrue(try XCTUnwrap(pages.dropFirst().first).hasPrefix("12:01  👩🏽‍🔬"))
    }

    @MainActor
    func testProgressIncludesEachPartAndDoesNotSkipLastRecord() async throws {
        var steps = [String]()
        let long = String(repeating: "课", count: 998)
        let input = DigestRequest(day: day, clips: [note(long), note("晚课", at: day + " 19:45")])
        let result = try await LocalSummary.generate(input, progress: { page, total in
            steps.append("\(page)/\(total)")
        }) { part in
            part.contains("19:45  晚课") ? "夜间观测" : "白天上课"
        }
        XCTAssertEqual(steps, ["1/2", "2/2"])
        XCTAssertTrue(result.hasSuffix("夜间观测"))
    }

    func testEmptySecondResponseDiscardsEarlierPartialSummary() async throws {
        let input = DigestRequest(day: day, clips: [note(String(repeating: "课", count: 2500))])
        var calls = 0
        do {
            _ = try await LocalSummary.generate(input) { _ in
                calls += 1
                return calls == 1 ? "开头" : "\n "
            }
            XCTFail("Partial preview escaped")
        } catch LocalSummary.Failure.noResult {}
        XCTAssertEqual(calls, 2)
    }

    func testCancellationDiscardsLateOutputAndStopsBeforeNextPage() async throws {
        let input = DigestRequest(day: day, clips: [note(String(repeating: "课", count: 2500))])
        let task = Task {
            try await LocalSummary.generate(input) { _ in
                XCTAssertFalse(Task.isCancelled)
                withUnsafeCurrentTask { $0?.cancel() }
                return "迟到的结果"
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testReviewedSelectionExpiresOnExclusionOrByteChange() {
        var clip = note("é")
        let input = DigestRequest(day: day, clips: [clip])
        XCTAssertTrue(input.matches([clip]))
        clip.text = "e\u{301}"
        XCTAssertFalse(input.matches([clip]))
        clip.text = "é"
        clip.excludedFromSummary = true
        XCTAssertFalse(input.matches([clip]))
    }
}
