import XCTest
@testable import DayEchoCore

final class SeriesTranscriptTests: XCTestCase {
    private func lesson(_ text: [String]) -> [Clip] {
        let start = Clock.parse("2026-11-20 09:00")!
        let ids = text.map { _ in UUID() }
        return text.enumerated().map { i, note in
            Clip(id: ids[i].uuidString, start: start.addingTimeInterval(Double(i * 300)), duration: 300,
                 origin: "Apple Watch", text: note, previousClipID: i == 0 ? nil : ids[i - 1])
        }
    }

    private func read(_ clips: [Clip]) throws -> SeriesTranscript {
        let list = try XCTUnwrap(PlaybackSeries(around: clips[0].id, in: clips.reversed()))
        return try XCTUnwrap(SeriesTranscript(list))
    }

    func testRealTimingAndFallbackWhenCorrectedOrInvalid() throws {
        var clips = lesson(["从北方开始。寻找北极星", "校对后无时间", "无效时间"])
        clips[0].cues = [.init(milliseconds: 500, utf8Offset: 0),
                         .init(milliseconds: 15_250, utf8Offset: "从北方开始。".utf8.count)]
        clips[2].cues = [.init(milliseconds: 0, utf8Offset: 0), .init(milliseconds: 300, utf8Offset: 1)]
        let view = try read(clips)
        XCTAssertEqual(view.lines.map(\.time), ["09:00:00", "09:00:15", "09:05:00", "09:10:00"])
        XCTAssertEqual(view.lines.map(\.offset), [0.5, 15.25, 0, 0])
        XCTAssertEqual(view.lines.map(\.timed), [true, true, false, false])
        XCTAssertEqual(view.matches("北极 09:00").map(\.offset), [15.25])
        XCTAssertEqual(view.matches("09:10").map(\.clip), [clips[2].id])
        XCTAssertEqual(view.matches("。寻找").map(\.offset), [0.5])
        XCTAssertEqual(Set(view.lines.map(\.id)).count, view.lines.count)
        XCTAssertEqual(view.exportCount, 3)
        XCTAssertTrue(try XCTUnwrap(view.export).contains("从北方开始。寻找北极星"))
    }

    func testSearchCanJoinASplitWordButNeverBridgeMissingAudioText() throws {
        var clips = lesson(["介绍望远", "镜的口径", "   ", "积和光度"])
        clips[1].excludedFromSummary = true
        let view = try read(clips)
        let found = try XCTUnwrap(view.matches("望远镜").first)
        XCTAssertTrue(found.continuesIntoNextPart)
        XCTAssertTrue(found.excluded)
        XCTAssertEqual(found.clip, clips[0].id)
        XCTAssertEqual(found.text, "介绍望远镜的口径")
        XCTAssertEqual(view.matches("口径").map(\.number), [2])
        XCTAssertTrue(view.matches("口径积").isEmpty)
        XCTAssertEqual(view.matches("   ").count, 3)
        XCTAssertEqual(view.count, 4)
        XCTAssertEqual(view.excluded, 1)
        XCTAssertEqual(view.missing, 1)
        XCTAssertEqual(view.exportCount, 2)
        let text = try XCTUnwrap(view.export)
        XCTAssertEqual(text, "# 2026-11-20 · 连续录音原文\n\n第 1 段 · 09:00:00\n介绍望远\n\n第 4 段 · 09:15:00\n积和光度")
    }

    func testNoExportOfExcludedTextOrPrivateMetadata() throws {
        var clips = lesson(["校对后的观察", "只在手机阅读", ""])
        clips[0].excludedFromSummary = true
        clips[1].excludedFromSummary = true
        let hidden = try read(clips)
        XCTAssertNil(hidden.export)
        XCTAssertEqual(hidden.matches("手机").map(\.number), [2])
        clips[0].excludedFromSummary = nil
        clips[0].resumeSeconds = 78
        clips[0].marks = [18]
        let visible = try read(clips)
        XCTAssertEqual(visible.export, "# 2026-11-20 · 连续录音原文\n\n第 1 段 · 09:00:00\n校对后的观察")
        XCTAssertNil(hidden.export)
    }

    func testLateDeliveryDoesNotExpandExportAndNewExclusionsApplyImmediately() throws {
        var clips = lesson(["late-before", "old", "remove", "late-after"])
        let original = [clips[1].id, clips[2].id]
        clips[1].text = "corrected"
        clips[2].excludedFromSummary = true
        let list = try XCTUnwrap(PlaybackSeries(around: clips[1].id, in: clips))
        let current = try XCTUnwrap(SeriesTranscript(list, original: original))
        XCTAssertEqual(current.count, 2)
        XCTAssertEqual(current.exportCount, 1)
        XCTAssertEqual(current.export, "# 2026-11-20 · 连续录音原文\n\n第 1 段 · 09:05:00\ncorrected")
        XCTAssertTrue(current.matches("late").isEmpty)
        XCTAssertNil(SeriesTranscript(list, original: []))
        XCTAssertNil(SeriesTranscript(list, original: [clips[0].id, clips[2].id]))
        XCTAssertNil(SeriesTranscript(list, original: original.reversed()))
        XCTAssertNil(SeriesTranscript(list, original: original + ["other"]))
    }

    func testNinetyMinutesAndDisjointNeighbors() throws {
        var clips = lesson((0..<18).map { "课内练习\($0)" })
        let neighbor = lesson(["其他话题"])[0]
        clips.append(neighbor)
        let view = try read(clips)
        XCTAssertEqual(view.count, 18)
        XCTAssertEqual(view.lines.last?.time, "10:25:00")
        XCTAssertEqual(view.matches("练习17").map(\.number), [18])
        XCTAssertFalse(try XCTUnwrap(view.export).contains("其他话题"))
        XCTAssertNil(try read(lesson(["", "\n"])).export)
    }
}
