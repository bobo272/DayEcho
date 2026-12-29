#if !os(watchOS)
import XCTest
@testable import DayEchoCore

final class ConversationFocusTests: XCTestCase {
    private func span(_ start: Double, _ end: Double) -> ConversationFocus.Span {
        .init(start: start, end: end)
    }

    func testBackAndForthKeepsExistingOwnerAndContext() {
        let mine = [span(7, 10), span(2, 4)]
        let other = [span(12, 14), span(5, 6)]
        let result = ConversationFocus.group(mine, duration: 90, different: other)
        let original = ConversationFocus.group(mine, duration: 90)
        XCTAssertEqual(result.owner, original.owner)
        XCTAssertEqual(result.conversations, original.conversations)
        XCTAssertEqual(result.exchanges, [span(2, 14)])
        XCTAssertEqual(ConversationFocus.group(other, duration: 90, different: mine).exchanges, result.exchanges)
    }

    func testDoesNotUpgradeAMonologueOverlapSingleReplyOrLongPause() {
        let mine = [span(0, 2), span(6, 8)]
        for other in [[], [span(3, 3.18)], [span(3, 3.12), span(3.62, 3.74)], [span(3, 3.4), span(3, 3.4)],
                      [span(1, 7)], [span(0, 9)], [span(9, 10)],
                      [span(-1, 0)], [span(40, 42)], [span(.nan, 2)], [span(3, .infinity)]] {
            XCTAssertTrue(ConversationFocus.group(mine, duration: 40, different: other).exchanges.isEmpty)
        }
        let late = ConversationFocus.group([span(0, 2), span(10, 12)], duration: 40, different: [span(3, 5)])
        XCTAssertTrue(late.exchanges.isEmpty)
    }

    func testLectureHasShortAnchorAndNoFalseExchangesSeveralMinutesApart() {
        let solo = [span(0, 120), span(124, 240)]
        let answer = [span(121, 123)]
        XCTAssertEqual(ConversationFocus.group(solo, duration: 240, different: answer).exchanges, [span(112, 132)])
        let far = ConversationFocus.group([span(0, 1), span(50, 55)], duration: 60, different: [span(2, 49)])
        XCTAssertTrue(far.exchanges.isEmpty)
    }

    func testDistinctExchangesDoNotCollapseIntoPaddedContext() {
        let result = ConversationFocus.group([span(1, 3), span(5, 8), span(50, 52), span(58, 62)],
                                             duration: 80, different: [span(3.5, 4.5), span(54, 57)])
        XCTAssertEqual(result.conversations, [span(0, 80)])
        XCTAssertEqual(result.exchanges, [span(1, 8), span(50, 62)])
    }

    func testUnorderedWindowsAndOneSecondGapMergeWithoutShorteningOwnerSpeech() {
        let matches = [span(53, 56), span(40, 50), span(42, 44), span(49, 52), span(40, 50), span(57.1, 58)]
        let result = ConversationFocus.group(matches, duration: 180)
        XCTAssertEqual(result.owner, [span(40, 56), span(57.1, 58)])
        XCTAssertEqual(result.conversations, [span(10, 118)])
    }

    func testTouchingContextMergesButActualBreakSeparatesConversations() {
        let result = ConversationFocus.group([span(-1, 10), span(100, 110), span(200.5, 225)], duration: 220)
        XCTAssertEqual(result.owner, [span(0, 10), span(100, 110), span(200.5, 220)])
        XCTAssertEqual(result.conversations, [span(0, 170), span(170.5, 220)])
    }

    func testInvalidOrOutOfRangeMatchesCannotCreateContext() {
        let invalid = [span(.nan, 4), span(1, .infinity), span(-.infinity, 5),
                       span(-4, 0), span(15, 20), span(7, 7), span(9, 6)]
        let empty = ConversationFocus.Result(owner: [], conversations: [])
        XCTAssertEqual(ConversationFocus.group(invalid, duration: 15), empty)
        XCTAssertEqual(ConversationFocus.group([], duration: 15), empty)
        for duration in [Double.nan, .infinity, -1, 0] {
            XCTAssertEqual(ConversationFocus.group([span(0, 1)], duration: duration), empty)
        }
    }

    func testQuestionAndReplySurviveAcrossFiveMinuteFileBoundary() {
        let result = ConversationFocus.group([span(298, 304)], duration: 600)
        XCTAssertEqual(ConversationFocus.slices(result.owner, offset: 0, duration: 300), [span(298, 300)])
        XCTAssertEqual(ConversationFocus.slices(result.owner, offset: 300, duration: 300), [span(0, 4)])
        XCTAssertEqual(ConversationFocus.slices(result.conversations, offset: 0, duration: 300), [span(268, 300)])
        XCTAssertEqual(ConversationFocus.slices(result.conversations, offset: 300, duration: 300), [span(0, 64)])
    }

    func testSlicesSkipBoundaryTouchesAndInvalidOffsets() {
        let spans = [span(1, 10), span(11, 14), span(17, 22), span(30, 32)]
        XCTAssertEqual(ConversationFocus.slices(spans, offset: 10, duration: 20), [span(1, 4), span(7, 12)])
        for offset in [Double.nan, .infinity, -1] {
            XCTAssertEqual(ConversationFocus.slices(spans, offset: offset, duration: 20), [])
        }
    }

    private func linkedFiles() -> [Clip] {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(3600)
        let ids = [UUID(), UUID(), UUID()]
        return ids.enumerated().map { i, id in
            Clip(id: id.uuidString, start: start.addingTimeInterval(Double(i) * 30),
                 duration: 30, origin: "Apple Watch", previousClipID: i > 0 ? ids[i - 1] : nil)
        }
    }

    func testProjectionKeepsNeighboringContextAndClipsOwnerToFile() {
        let rows = linkedFiles(), ids = rows.map(\.id)
        let result = ConversationFocus.project(rows: rows, hits: [
            ids[0]: [], ids[1]: [span(4, 6), span(31, 40)], ids[2]: []
        ])
        XCTAssertEqual(result[ids[0]], ConversationFocus.Result(owner: [], conversations: [span(4, 30)]))
        XCTAssertEqual(result[ids[1]], ConversationFocus.Result(owner: [span(4, 6)], conversations: [span(0, 30)]))
        XCTAssertEqual(result[ids[2]], ConversationFocus.Result(owner: [], conversations: [span(0, 30)]))
    }

    func testExchangeCrossingFileBoundaryAppearsOnceAtItsActualStart() {
        var rows = linkedFiles()
        let ids = rows.map(\.id)
        let hits = [ids[0]: [span(26, 28)], ids[1]: [span(2, 4)]]
        let others = [ids[0]: [span(29, 30)], ids[1]: [span(0, 1)]]
        let result = ConversationFocus.project(rows: rows, hits: hits, different: others)
        XCTAssertEqual(result[ids[0]]?.exchanges, [span(26, 34)])
        XCTAssertEqual(result[ids[1]]?.exchanges, [])
        rows[1].previousClipID = nil
        let cut = ConversationFocus.project(rows: rows, hits: hits, different: others)
        XCTAssertEqual(cut[ids[0]]?.exchanges, [])
        XCTAssertEqual(cut[ids[1]]?.exchanges, [])
    }

    func testBookmarkOnlyHighlightsTheSpeechThatTouchesItsSecond() throws {
        var clip = linkedFiles()[0]
        clip.marks = [5, 15, -1, 30]
        for length in [30.0, 600.0] {
            clip.duration = length
            let hits = [clip.id: [span(2, 5), span(10, 12), span(15.7, 17), span(20, 22)]]
            let result = try XCTUnwrap(ConversationFocus.project(rows: [clip], hits: hits)[clip.id])
            XCTAssertEqual(result.owner.map(result.isMarked), [false, false, true, false])
            XCTAssertFalse(result.isMarked(span(6, 8)))
            XCTAssertTrue(result.isMarked(span(5, 5.2)))
            XCTAssertTrue(result.isMarked(try XCTUnwrap(result.conversations.first)))
        }
    }

    func testAReplyCanMarkAnExchangeInThePreviousFileButNotAnyEarlierSpeech() throws {
        var rows = linkedFiles()
        let ids = rows.map(\.id)
        let hits = [ids[0]: [span(26, 28)], ids[1]: [span(2, 4)]]
        let others = [ids[0]: [span(29, 30)], ids[1]: [span(0, 1)]]
        rows[1].marks = [3, 20]
        let result = ConversationFocus.project(rows: rows, hits: hits, different: others)
        let first = try XCTUnwrap(result[ids[0]])
        XCTAssertTrue(first.isMarked(try XCTUnwrap(first.exchanges.first)))
        XCTAssertFalse(first.isMarked(span(26, 28)))
        XCTAssertEqual(first.bookmarks, [span(33, 34)])
        XCTAssertEqual(result[ids[1]]?.bookmarks, [span(3, 4), span(20, 21)])
        let partial = ConversationFocus.project(rows: rows, hits: [ids[0]: hits[ids[0]]!], different: others)
        XCTAssertEqual(partial[ids[0]]?.bookmarks, [])
        rows[1].previousClipID = nil
        XCTAssertEqual(ConversationFocus.project(rows: rows, hits: hits, different: others)[ids[0]]?.bookmarks, [])
    }

    func testNeverUsesVoicesFromFailedOrUnscannedFiles() {
        let rows = linkedFiles(), ids = rows.map(\.id)
        let result = ConversationFocus.project(rows: rows, hits: [ids[0]: [span(25, 28)], ids[2]: [span(0, 3)]],
                                               different: [ids[1]: [span(0, 30)]])
        XCTAssertNil(result[ids[1]])
        XCTAssertEqual(result[ids[0]]?.exchanges, [])
        XCTAssertEqual(result[ids[2]]?.exchanges, [])
    }

    func testProjectionCannotBridgeAnUnscannedOrFailedFile() {
        let rows = linkedFiles(), ids = rows.map(\.id)
        let result = ConversationFocus.project(rows: rows, hits: [ids[0]: [span(28, 30)], ids[2]: []])
        XCTAssertEqual(result[ids[0]]?.conversations, [span(0, 30)])
        XCTAssertNil(result[ids[1]])
        XCTAssertEqual(result[ids[2]]?.conversations, [])
    }

    func testProjectionRequiresAnExplicitContinuousLink() {
        var rows = linkedFiles()
        let hits = [rows[0].id: [span(28, 30)], rows[1].id: [], rows[2].id: []]
        rows[1].previousClipID = nil
        XCTAssertEqual(ConversationFocus.project(rows: rows, hits: hits)[rows[1].id]?.conversations, [])
        rows[1].previousClipID = UUID(uuidString: rows[0].id)
        rows[1].start.addTimeInterval(1)
        XCTAssertEqual(ConversationFocus.project(rows: rows, hits: hits)[rows[1].id]?.conversations, [])
    }

    func testUnscannedBranchStillPreventsAmbiguousContinuation() {
        var rows = linkedFiles()
        let hits = [rows[0].id: [span(28, 30)], rows[1].id: []]
        rows[2].previousClipID = rows[1].previousClipID
        XCTAssertEqual(ConversationFocus.project(rows: rows, hits: hits)[rows[1].id]?.conversations, [])
    }

    func testLongRecordingStaysStandaloneEvenIfLinked() {
        var rows = linkedFiles()
        rows[0].duration = 600
        rows[1].start = rows[0].start.addingTimeInterval(600)
        let result = ConversationFocus.project(rows: Array(rows.prefix(2)), hits: [
            rows[0].id: [span(590, 595)], rows[1].id: []
        ])
        XCTAssertEqual(result[rows[0].id]?.conversations, [span(560, 600)])
        XCTAssertEqual(result[rows[1].id]?.conversations, [])
    }
}
#endif
