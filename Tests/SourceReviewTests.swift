import XCTest
@testable import DayEchoCore

final class SourceReviewTests: XCTestCase {
    private let day = "2026-05-18"

    private func row(_ time: String, _ text: String, excluded: Bool = false, date: String? = nil) -> Clip {
        Clip(id: UUID().uuidString, start: Clock.parse((date ?? day) + " " + time)!,
             duration: 63, origin: "Apple Watch", text: text, excludedFromSummary: excluded ? true : nil)
    }

    func testReadingUsesExactlyThePreparedLines() throws {
        let morning = row("09:12", "手写\n文字")
        let afternoon = row("13:17", "午后讨论")
        let rows = [afternoon, row("09:20", "  \n"), row("09:30", "私密", excluded: true), morning,
                    row("10:10", "另一天", date: "2026-05-19")]
        let review = SourceReview(input: DigestRequest(day: day, clips: rows))
        XCTAssertEqual(review.input.clips, [morning.input, afternoon.input])
        XCTAssertEqual(review.input, DigestRequest(day: day, clips: rows.reversed()))
        XCTAssertEqual(review.details().characters, 9)
        XCTAssertNil(review.details().limitIssue)
        XCTAssertEqual(review.matching("私密"), [])
        XCTAssertEqual(review.matching("另一天"), [])
        XCTAssertEqual(review.matching("  \n"), [0, 1])
    }

    func testSearchingTimeAndTextLeavesSubmissionAndExportUnchanged() throws {
        let review = SourceReview(input: DigestRequest(day: day, clips: [
            row("09:12", "整理 Galaxy 记录"), row("12:09", "复习 Galaxy 观测")
        ]))
        let before = try review.input.encodedBody()
        let export = review.input.plainText
        XCTAssertEqual(review.matching(" ０９：１２  galaxy "), [0])
        XCTAssertEqual(review.matching("Galaxy 观测"), [1])
        XCTAssertEqual(review.matching("2026-05-18"), [0, 1])
        XCTAssertEqual(review.matching("观测 记录"), [])
        XCTAssertEqual(review.matching("Apple Watch"), [])
        XCTAssertEqual(try review.input.encodedBody(), before)
        XCTAssertEqual(review.input.plainText, export)
    }

    func testFilteredLocalPreviewLeavesDailySelectionAlone() throws {
        let first = row("09:15", "月相")
        let last = row("09:59", "复习")
        let hidden = row("09:23", "私密", excluded: true)
        let pending = row("09:44", "  ")
        let other = row("10:00", "午饭")
        let all = DigestRequest(day: day, clips: [last, hidden, pending, first, other])
        let original = try all.encodedBody()
        let preview = try XCTUnwrap(SourceReview(matching: [last, pending, hidden, first], in: all))
        XCTAssertTrue(preview.isFilteredPreview)
        XCTAssertTrue(preview.isCurrent(all))
        XCTAssertEqual(preview.input.clips, [first.input, last.input])
        XCTAssertEqual(try LocalSummary.pages(preview.input), ["09:15  月相\n09:59  复习"])
        XCTAssertEqual(preview.matching("午饭"), [])
        XCTAssertEqual(try all.encodedBody(), original)
        XCTAssertFalse(SourceReview(input: all).isFilteredPreview)
        XCTAssertNil(SourceReview(matching: [hidden, pending], in: all))
    }

    func testFilteredPreviewCannotReuseStaleMatchesOrBecomeADailyRequest() throws {
        var clip = row("09:15", "café")
        let approved = DigestRequest(day: day, clips: [clip])
        let review = try XCTUnwrap(SourceReview(matching: [clip], in: approved))
        XCTAssertTrue(review.isFilteredPreview, "Even when every selected record matches")
        XCTAssertFalse(review.isCurrent(DigestRequest(day: "2026-05-19", clips: [clip])))
        clip.text = "cafe\u{301}"
        XCTAssertFalse(review.isCurrent(DigestRequest(day: day, clips: [clip])))
        XCTAssertNil(SourceReview(matching: [clip], in: approved))
        clip.excludedFromSummary = true
        XCTAssertFalse(review.isCurrent(DigestRequest(day: day, clips: [clip])))
        XCTAssertNil(SourceReview(matching: [row("10:30", "未授权")], in: approved))
    }

    func testChangeToReviewedTextOrInclusionInvalidatesTheScreen() {
        let rows = [row("13:00", "原文"), row("17:00", "")]
        let review = SourceReview(input: DigestRequest(day: day, clips: rows))
        XCTAssertNotEqual(review.input, DigestRequest(day: "2026-05-19", clips: rows))
        XCTAssertNotEqual(review.input, DigestRequest(day: day, clips: Array(rows.dropFirst())))
        var updated = rows
        updated[0].favorite = true
        XCTAssertEqual(review.input, DigestRequest(day: day, clips: updated))
        updated[0].excludedFromSummary = true
        XCTAssertNotEqual(review.input, DigestRequest(day: day, clips: updated))
        updated = rows
        updated[1].text = "转写好了"
        XCTAssertNotEqual(review.input, DigestRequest(day: day, clips: updated))
        updated = rows
        updated[0].text = "校对"
        XCTAssertNotEqual(review.input, DigestRequest(day: day, clips: updated))
    }

    func testCanonicallyEquivalentTextWithNewBytesRequiresFreshReview() throws {
        let rows = [row("18:00", "café")]
        let review = SourceReview(input: DigestRequest(day: day, clips: rows))
        var changed = rows
        changed[0].text = "cafe\u{301}"
        XCTAssertEqual(changed[0].text, rows[0].text)
        XCTAssertNotEqual(try review.input.encodedBody(), try DigestRequest(day: day, clips: changed).encodedBody())
        XCTAssertNotEqual(review.input, DigestRequest(day: day, clips: changed))
        XCTAssertNotEqual(review.input.clips, DigestRequest(day: day, clips: changed).clips)
    }

    func testLongDisplayPreservesNewlinesSpacesAndComposedCharacters() {
        let text = String(repeating: "校对文字 \n👩🏽‍🔬cafe\u{301}\r\n", count: 5_000) + "  末尾"
        let pages = SourceReview.reading(text).pages
        XCTAssertGreaterThan(pages.count, 50)
        XCTAssertTrue(pages.allSatisfy { !$0.isEmpty && $0.count <= 750 })
        XCTAssertTrue(pages.joined().utf8.elementsEqual(text.utf8))
        XCTAssertTrue(SourceReview.reading("").pages.isEmpty)
    }

    func testLocateKeepsTheHitAndItsContextOnOnePage() throws {
        for prefix in [0, 12, 16, 740, 748, 750, 755, 766, 1_900] {
            let original = String(repeating: "🌜", count: prefix) + "Café 望远镜" + String(repeating: "星", count: 901)
            let reading = SourceReview.reading(original, words: ["09:15", "cafe"])
            let start = try XCTUnwrap(reading.focus)
            XCTAssertTrue(reading.pages[start].hasPrefix(String(repeating: "🌜", count: min(16, prefix)) + "Café"))
            XCTAssertTrue(reading.pages.joined().utf8.elementsEqual(original.utf8))
            XCTAssertTrue(reading.pages.allSatisfy { !$0.isEmpty && $0.count <= 750 })
            XCTAssertNil(SourceReview.reading(original, words: ["09:15"]).focus)
        }
    }

    func testLimitsIncludeTheJSONEscapingCostWithoutLosingTheLocalText() {
        let long = String(repeating: "\"", count: 1_501_000)
        let review = SourceReview(input: DigestRequest(day: day, clips: [row("16:05", long)]))
        let details = review.details()
        XCTAssertEqual(details.characters, long.count)
        XCTAssertEqual(details.limitIssue, DigestRequest.TooLarge.bytes.localizedDescription)
        XCTAssertEqual(review.input.clips[0].text, long)
    }
}
