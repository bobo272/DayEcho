import XCTest
@testable import DayEchoCore

final class RecordingQuestionTests: XCTestCase {
    private func hit(_ id: String = "private-clip-uuid", _ excerpt: String = "周五晚八点交实验报告。") -> Recall.Hit {
        let intro = "未勾选的前文。"
        var clip = Clip(id: id, start: Clock.parse("2026-12-28 23:59")!, duration: 300,
                        origin: "私人设备", text: intro + excerpt + "其余内容。")
        clip.cues = [.init(milliseconds: 800, utf8Offset: 0),
                     .init(milliseconds: 73_450, utf8Offset: intro.utf8.count)]
        return .init(clip: clip, excerpt: excerpt, offset: 73.45, missingWords: [])
    }

    func testOnlyExactReviewedWindowsAndLocalTimestampsLeaveDevice() throws {
        let selected = [hit(), hit("another", "截止时间调整到下周。")]
        let request = try XCTUnwrap(RecordingQuestion("   报告什么时候交？\n", selected: selected))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? NSDictionary
        XCTAssertEqual(json, ["question": "报告什么时候交？", "sources": [
            ["id": "S1", "text": selected[0].excerpt, "recorded": "2026-12-29 00:00:13"],
            ["id": "S2", "text": selected[1].excerpt, "recorded": "2026-12-29 00:00:13"]
        ]])
    }

    func testNoSelectionNoAuthorizationAndNoSilentTruncation() {
        let picks = (0..<6).map { hit(String($0)) }
        XCTAssertNil(RecordingQuestion("报告", selected: []))
        XCTAssertNil(RecordingQuestion("报告", selected: picks))
        XCTAssertNotNil(RecordingQuestion("报告", selected: Array(picks.prefix(5))))
        XCTAssertNil(RecordingQuestion("报告", selected: [hit(), hit()]))
        for invalid in [" \t", String(repeating: "问", count: 257), String(repeating: "👨‍👩‍👦", count: 80)] {
            XCTAssertNil(RecordingQuestion(invalid, selected: [hit()]))
        }
        for invalid in [" ", String(repeating: "原", count: 181), String(repeating: "👨‍👩‍👦", count: 160)] {
            XCTAssertNil(RecordingQuestion("报告", selected: [hit("bad", invalid)]))
        }
        var clip = hit().clip
        XCTAssertNil(RecordingQuestion("报告", selected: [
            .init(clip: clip, excerpt: "编造的原话", offset: nil, missingWords: [])]))
        clip.excludedFromSummary = true
        XCTAssertNil(RecordingQuestion("报告", selected: [
            .init(clip: clip, excerpt: hit().excerpt, offset: nil, missingWords: [])]))
    }

    func testConsentBecomesStaleOnEditRemovalOrExclusionButNotUnrelatedProgress() throws {
        let source = hit("a", "咖啡馆 Café")
        let request = try XCTUnwrap(RecordingQuestion("咖啡", selected: [source]))
        var clip = source.clip
        XCTAssertFalse(request.stillCurrent(in: []))
        XCTAssertFalse(request.stillCurrent(in: [clip, clip]))
        clip.favorite = true
        clip.resumeSeconds = 141
        XCTAssertTrue(request.stillCurrent(in: [hit("b").clip, clip]))
        clip.excludedFromSummary = true
        XCTAssertFalse(request.stillCurrent(in: [clip]))
        clip = source.clip
        clip.text = clip.text.decomposedStringWithCanonicalMapping
        XCTAssertEqual(clip.text, source.clip.text)
        XCTAssertFalse(request.stillCurrent(in: [clip]))
        clip = source.clip
        clip.start.addTimeInterval(30)
        XCTAssertFalse(request.stillCurrent(in: [clip]))
        clip = source.clip
        clip.cues = nil
        XCTAssertFalse(request.stillCurrent(in: [clip]))
    }

    func testVerbatimAnswerLinksToOriginalPassageAndAbstainsOnMissingEvidence() throws {
        let request = try XCTUnwrap(RecordingQuestion("报告", selected: [hit()]))
        let point = RecordingQuestion.Reply.Point(answer: "周五晚上八点。", sourceID: "S1", quote: "周五晚八点")
        let checked = try XCTUnwrap(request.verified(.init(points: [point]))?.first)
        XCTAssertEqual(checked.answer, point.answer)
        XCTAssertEqual(checked.clip.id, hit().id)
        XCTAssertEqual(checked.offset, 73.45)
        XCTAssertEqual(request.verified(.init(points: []))?.count, 0)
        let repeated = try XCTUnwrap(RecordingQuestion("报告", selected: [hit("b", "周五晚八点，周五晚八点。")]))
        let duplicate = try XCTUnwrap(repeated.verified(.init(points: [point]))?.first)
        XCTAssertNil(duplicate.offset)
    }

    func testAnyUnverifiedQuoteInvalidatesEntireReply() throws {
        typealias Point = RecordingQuestion.Reply.Point
        let selected = [hit(), hit("cafe", "Café" + String(repeating: "长", count: 161))]
        let request = try XCTUnwrap(RecordingQuestion("报告", selected: selected))
        let good = Point(answer: "周五。", sourceID: "S1", quote: "周五")
        XCTAssertNil(request.verified(.init(points: Array(repeating: good, count: 4))))
        for bad in [Point(answer: "周五。", sourceID: "S1", quote: "未勾选的前文"),
                    Point(answer: "周五。", sourceID: "S2", quote: "周五"),
                    Point(answer: "周五。", sourceID: "S3", quote: "周五"),
                    Point(answer: "周五。", sourceID: "S1", quote: "周五晚上八点"),
                    Point(answer: "咖啡。", sourceID: "S2", quote: "Cafe\u{301}"),
                    Point(answer: "长。", sourceID: "S2", quote: String(repeating: "长", count: 161)),
                    Point(answer: "", sourceID: "S1", quote: "周五"),
                    Point(answer: "五。", sourceID: "S1", quote: "五")] {
            XCTAssertNil(request.verified(.init(points: [good, bad])))
        }
    }

    func testRequiresExplicitCapabilityFromLiveCodex() throws {
        for (mode, provider, extra, expected) in [
            ("live", "codex", "", false), ("mock", "codex", ",\"questions\":true", false),
            ("live", "api", ",\"questions\":true", false), ("live", "codex", ",\"questions\":1", false),
            ("live", "codex", ",\"questions\":true", true)] {
            let data = #"{"mode":"\#(mode)","summary":"\#(provider)"\#(extra)}"#.data(using: .utf8)!
            XCTAssertEqual(try JSONDecoder().decode(ServiceHealth.self, from: data).questions, expected)
        }
    }

    @MainActor
    func testConfirmationCannotBeReusedAfterFirstAttemptOrRouteChange() throws {
        let request = try XCTUnwrap(RecordingQuestion("报告", selected: [hit()]))
        let route = UUID(), consent = UUID(), clips = [hit().clip]
        let status = ServiceHealth(mode: "live", summary: "codex", audioEnabled: false, questions: true)
        for (pair, grant, expected) in [(route, consent, true), (UUID(), consent, false), (route, UUID(), false)] {
            let once = OneTimeQuestion(request, route: route, consent: consent)
            XCTAssertEqual(once.claim(route: pair, consent: grant, clips: clips, status: status), expected)
            XCTAssertFalse(once.claim(route: route, consent: consent, clips: clips, status: status))
        }
        let once = OneTimeQuestion(request, route: route, consent: consent)
        let api = ServiceHealth(mode: "live", summary: "api", audioEnabled: false, questions: true)
        XCTAssertFalse(once.claim(route: route, consent: consent, clips: clips, status: api))
    }
}
