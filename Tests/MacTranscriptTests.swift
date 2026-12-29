#if !os(watchOS)
import XCTest
@testable import DayEchoCore

final class MacTranscriptTests: XCTestCase {
    private let id = UUID()
    private var clip: Clip {
        Clip(id: id.uuidString, start: Date(timeIntervalSince1970: 100_000), duration: 180, origin: "Apple Watch",
             problem: "听写失败", resumeSeconds: 62, marks: [31], excludedFromSummary: true)
    }
    private func health(_ changes: [String: Any] = [:]) throws -> ServiceHealth {
        var fields: [String: Any] = ["mode": "live", "summary": "codex", "audioEnabled": false,
                                     "acceptsContinue": true, "localWhisper": "small-v1"]
        fields.merge(changes) { $1 }
        return try JSONDecoder().decode(ServiceHealth.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testRequiresExplicitOfflineCapabilityWithoutCloudAudio() throws {
        XCTAssertTrue(try health().localWhisper)
        for changes: [String: Any] in [["mode": "mock"], ["summary": "api"], ["audioEnabled": true],
                                        ["audioEnabled": NSNull()], ["localWhisper": true],
                                        ["localWhisper": "v2"], ["acceptsContinue": false]] {
            XCTAssertFalse(try health(changes).localWhisper)
        }
    }

    func testPreviewPreservesTimingAndExistingClipPreferences() throws {
        let draft = MacTranscript(id: id, segments: [
            .init(milliseconds: 240, text: " 星期五晚上八點交作業。 "),
            .init(milliseconds: 8_010, text: "👨‍🎓 收到！"),
            .init(milliseconds: 15_800, text: "下週三在圖書館討論項目。")])
        let result = try XCTUnwrap(draft.preview(for: clip))
        let passages = result.passages()
        XCTAssertEqual(passages.map(\.text), ["星期五晚上八点交作业。", "👨‍🎓 收到！", "下周三在图书馆讨论项目。"])
        XCTAssertEqual(passages.map(\.start), [0.24, 8.01, 15.8])
        XCTAssertNil(result.problem)
        XCTAssertTrue(result.ready)
        XCTAssertTrue(clip.text.isEmpty)
        XCTAssertFalse(result.participates)
        XCTAssertEqual(result.resumeSeconds, 62)
        XCTAssertEqual(result.marks, [31])
        XCTAssertNil(result.cloudAllowed)
        let single = MacTranscript(id: id, segments: [.init(milliseconds: 1_500, text: "你好")])
        XCTAssertNil(try XCTUnwrap(single.preview(for: clip)).cues)
    }

    func testInvalidResponseCannotReplaceARecording() {
        typealias Segment = MacTranscript.Segment
        let valid = Segment(milliseconds: 300, text: "课程")
        for segments: [Segment] in [[], [valid, valid], [valid, .init(milliseconds: 299, text: "早了")],
                                   [.init(milliseconds: 180_000, text: "越界")], [.init(milliseconds: -1, text: "负数")],
                                   [valid, .init(milliseconds: 310, text: " \n")],
                                   [.init(milliseconds: 0, text: String(repeating: "字", count: 170_000))]] {
            XCTAssertNil(MacTranscript(id: id, segments: segments).preview(for: clip))
        }
        XCTAssertNil(MacTranscript(id: UUID(), segments: [valid]).preview(for: clip))
        var changed = clip
        changed.text = "手动补写"
        XCTAssertNil(MacTranscript(id: id, segments: [valid]).preview(for: changed))
    }

    @MainActor
    func testOnlyFailedOrBlockedEligibleAudioCanBeSelected() async throws {
        let route = UUID(), consent = UUID()
        func make(_ source: Clip, waiting: Bool = false) -> OneTimeTranscription? {
            OneTimeTranscription(clip: source, waitingForModel: waiting, route: route, consent: consent)
        }
        var pending = clip
        pending.problem = nil
        XCTAssertNil(make(pending))
        XCTAssertNotNil(make(pending, waiting: true))
        for change: (inout Clip) -> Void in [{ $0.localOnly = true }, { $0.hasAudio = false },
                                             { $0.restored = .text }, { $0.text = "有文字" },
                                             { $0.id = "../a" }, { $0.duration = 901 }] {
            var bad = clip
            change(&bad)
            XCTAssertNil(make(bad, waiting: true))
        }
    }

    @MainActor
    func testSingleUseAndLateChangeDoNotReauthorize() async throws {
        let route = UUID(), consent = UUID(), archive = Archive(clips: [clip])
        let request = try XCTUnwrap(OneTimeTranscription(clip: clip, waitingForModel: false, route: route, consent: consent))
        XCTAssertFalse(request.current(in: archive, activeID: clip.id, route: route, consent: consent))
        XCTAssertFalse(request.current(in: archive, activeID: nil, route: UUID(), consent: consent))
        XCTAssertFalse(request.current(in: archive, activeID: nil, route: route, consent: UUID()))
        XCTAssertFalse(request.current(in: Archive(), activeID: nil, route: route, consent: consent))
        let status = try health()
        XCTAssertTrue(request.claim(in: archive, activeID: nil, route: route, consent: consent, status: status))
        XCTAssertFalse(request.claim(in: archive, activeID: nil, route: route, consent: consent, status: status))
        var changed = archive
        changed.clips[0].localOnly = true
        XCTAssertFalse(request.current(in: changed, activeID: nil, route: route, consent: consent))
        changed = archive
        changed.clips[0].text = "用户刚补写的文字"
        XCTAssertFalse(request.current(in: changed, activeID: nil, route: route, consent: consent))
    }
}
#endif
