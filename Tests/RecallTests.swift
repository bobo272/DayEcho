import XCTest
@testable import DayEchoCore

final class RecallTests: XCTestCase {
    private func row(_ id: String, _ text: String, day: String = "2026-12-28 09:00") -> Clip {
        Clip(id: id, start: Clock.parse(day)!, duration: 300, origin: "Apple Watch", text: text)
    }

    func testRecordingSearchStaysWithinTheOpenedPartsAndCurrentPermission() throws {
        let ids = (0..<6).map { _ in UUID() }
        var clips = ids.enumerated().map { i, id in
            var part = row(id.uuidString, "第 \(i + 1) 份作业周五交。")
            part.start.addTimeInterval(Double(300 * i))
            if i > 0 { part.previousClipID = ids[i - 1] }
            return part
        }
        clips[2].text = ""
        clips[3].excludedFromSummary = true
        clips.append(row(UUID().uuidString, "其他课的作业周四交。", day: "2026-12-28 14:00"))
        let opened = Array(ids[1...4]).map(\.uuidString)
        func search() throws -> RecordingSearch {
            try XCTUnwrap(RecordingSearch(ids: opened, in: clips.reversed()))
        }
        var result = try search()
        XCTAssertEqual(result.start, clips[1].start)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.excluded, 1)
        let question = Recall("作业什么时候交？")
        XCTAssertEqual(Set(question.find(in: result.clips).map(\.id)), [opened[0], opened[3]])
        clips[1].excludedFromSummary = true
        clips[4].excludedFromSummary = true
        result = try search()
        XCTAssertEqual(result.excluded, 3)
        XCTAssertTrue(question.find(in: result.clips).isEmpty)
        clips[3].text = "重新转写的作业周四交。"
        XCTAssertTrue(try search().clips.isEmpty)
        clips[2].text = "实验作业周一交。"
        XCTAssertEqual(try question.find(in: search().clips).map(\.id), [opened[1]])
    }

    func testRecordingSearchFailsClosedOnAnInvalidOrAmbiguousChain() {
        let ids = (0..<3).map { _ in UUID() }
        let names = ids.map(\.uuidString)
        let first = row(names[0], "上课")
        var second = row(names[1], "作业", day: "2026-12-28 09:05")
        var third = row(names[2], "考试", day: "2026-12-28 09:10")
        second.previousClipID = ids[0]
        third.previousClipID = ids[1]
        let all = [first, second, third]
        for selection in [[], [first.id], [first.id, third.id], [second.id, first.id], [first.id, first.id]] {
            XCTAssertNil(RecordingSearch(ids: selection, in: all))
        }
        XCTAssertNil(RecordingSearch(ids: names, in: [first, third]))
        var alternative = second
        alternative.id = UUID().uuidString
        XCTAssertNil(RecordingSearch(ids: names, in: all + [alternative]))
        second.hasAudio = false
        XCTAssertNil(RecordingSearch(ids: names, in: [first, second, third]))
    }

    func testKeepsExactOriginalAndSeeksToMatchingPassage() throws {
        let intro = "上节课我们学过组合数学。"
        let middle = "离散数学作业本周四晚八点交。"
        var lesson = row("a", intro + middle + "记得写名字。")
        lesson.cues = [.init(milliseconds: 50, utf8Offset: 0),
                       .init(milliseconds: 24_150, utf8Offset: intro.utf8.count),
                       .init(milliseconds: 37_000, utf8Offset: (intro + middle).utf8.count)]
        let query = Recall("离散数学作业什么时候交？")
        let other = row("b", "机器学习作业周二交。", day: "2026-12-30 09:00")
        let hit = try XCTUnwrap(query.find(in: [other, lesson]).first)
        XCTAssertEqual(hit.id, "a")
        XCTAssertEqual(hit.excerpt, lesson.text)
        XCTAssertEqual(hit.offset, 24.15)
        XCTAssertEqual(hit.highlights(["离散", "数学", "作业"]), ["离散数学作业"])
        XCTAssertFalse(hit.partial)
        lesson.cues?[1] = .init(milliseconds: 100, utf8Offset: 1)
        XCTAssertNil(query.find(in: [lesson]).first?.offset)
    }

    func testDayAndParticipationAreAppliedBeforeMatching() throws {
        var hidden = row("hidden", "开题答辩周三举行。")
        hidden.excludedFromSummary = true
        var note = row("note", "开题答辩周四举行。")
        note.hasAudio = false
        note.duration = 0
        note.origin = "手记"
        let tomorrow = row("tomorrow", "开题答辩取消。", day: "2026-12-29 00:00")
        let data = [hidden, note, tomorrow, row("empty", " ")]
        let day = try XCTUnwrap(Clock.interval(note.day))
        let query = Recall("开题答辩")
        let hits = query.find(in: data, during: day)
        XCTAssertEqual(hits.map(\.id), ["note"])
        XCTAssertNil(hits.first?.offset)
        XCTAssertEqual(query.find(in: data).map(\.id), ["tomorrow", "note"])
        XCTAssertTrue(Recall("   ").find(in: data).isEmpty)
        XCTAssertTrue(Recall("什么时候？").find(in: data).isEmpty)
    }

    func testExplicitRecencyOutranksExtraLocationHintsWithEqualTopicCoverage() {
        let old = row("old", "项目演示地点改到学院一楼。")
        let new = row("new", "项目演示在实验楼 305。", day: "2026-12-29 09:00")
        for clips in [[old, new], [new, old]] {
            XCTAssertEqual(Recall("最新项目演示地点").find(in: clips).first?.id, "new")
            XCTAssertEqual(Recall("最早项目演示地点").find(in: clips).first?.id, "old")
        }
    }

    func testTermBoundariesAndLongChineseContext() throws {
        let decoy = row("other", "参考 M420，课程涉及 C# 和 CS。")
        let veryLong = row("long", String(repeating: "🌕", count: 178) +
                           "m42 观测作业用 C++ 处理图片。" + String(repeating: "背景。", count: 300))
        for term in ["M42", "Ｍ４２", "C++"] {
            let hits = Recall(term).find(in: [decoy, veryLong])
            XCTAssertEqual(hits.map(\.id), ["long"])
            let answer = try XCTUnwrap(hits.first)
            XCTAssertLessThanOrEqual(answer.excerpt.count, 180)
            XCTAssertNotNil(veryLong.text.range(of: answer.excerpt, options: .literal))
            XCTAssertTrue(answer.excerpt.contains("m42"))
        }
    }

    func testGenericMatchesDoNotStandInForDifferentSubjectsOrAName() throws {
        let unrelated = row("unrelated", "选修课作业星期三交。")
        XCTAssertTrue(Recall("生物学作业什么时候交").find(in: [unrelated]).isEmpty)
        let related = row("other", "陈教授面谈时间在上午。")
        let hit = try XCTUnwrap(Recall("张教授面谈时间").find(in: [related]).first)
        XCTAssertTrue(hit.partial)
        XCTAssertTrue(hit.missingWords.contains("张教授"))
    }

    func testAnswerSurvivesWindowEndAndPartialIdentifiersCannotAnchorPlayback() throws {
        let prefix = String(repeating: "前", count: 176)
        let line = row("line", prefix + "M42 的焦距是二百毫米。" + String(repeating: "星", count: 220))
        let hit = try XCTUnwrap(Recall("M42").find(in: [line]).first)
        XCTAssertTrue(hit.excerpt.contains("M42 的焦距是二百毫米。"))
        XCTAssertLessThanOrEqual(hit.excerpt.count, 180)
        let wrong = row("other", String(repeating: "前", count: 177) + "M420")
        XCTAssertTrue(Recall("M42").find(in: [wrong]).isEmpty)
        XCTAssertTrue(Recall("M42").find(in: [row("wide", "Ｍ４２０")]).isEmpty)
    }

    func testDeterministicLimitAndCancellation() async {
        let rows = (0..<40).map { row(String(format: "%02d", $0), "实验报告") }
        let query = Recall("实验报告")
        let results = query.find(in: rows)
        XCTAssertEqual(results.count, 8)
        XCTAssertEqual(results.map(\.id), query.find(in: rows.reversed()).map(\.id))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return query.find(in: rows)
        }
        let value = await cancelled.value
        XCTAssertTrue(value.isEmpty)
    }

    func testRecordingDateSuggestionsAreRetrospectiveAndCanBeOverridden() throws {
        XCTAssertEqual(Recall.Scope.suggested(for: "昨天课上讲了什么"), .yesterday)
        XCTAssertEqual(Recall.Scope.suggested(for: "明天交什么作业"), .all)
        XCTAssertEqual(Recall.Scope.suggested(for: "今天的会议几点开始"), .all)
        let day = try XCTUnwrap(Clock.parse("2027-01-04 16:30")) // Monday
        let yesterday = try XCTUnwrap(Recall.Scope.yesterday.interval(selected: day, now: day))
        XCTAssertEqual(Clock.day(yesterday.start), "2027-01-03")
        let last = try XCTUnwrap(Recall.Scope.lastWeek.interval(selected: day, now: day))
        XCTAssertEqual(Clock.day(last.start), "2026-12-28")
        XCTAssertEqual(Clock.day(last.end), "2027-01-04")
        XCTAssertNil(Recall.Scope.all.interval(selected: day, now: day))
    }

    func testSevenDaysAcrossDaylightSavingTimeAreLocalDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15)))
        let week = try XCTUnwrap(Recall.Scope.recent.interval(selected: sunday, now: sunday, calendar: calendar))
        XCTAssertEqual(week.duration, 167 * 3600)
        XCTAssertEqual(calendar.component(.hour, from: week.start), 0)
        XCTAssertEqual(calendar.component(.day, from: week.end), 9)
    }
}
