import XCTest
@testable import DayEchoCore

final class RecallTests: XCTestCase {
    private func row(_ id: String, _ text: String, day: String = "2026-12-28 09:00") -> Clip {
        Clip(id: id, start: Clock.parse(day)!, duration: 300, origin: "Apple Watch", text: text)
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

    func testMixedWidthIdentifiersKeepTheOriginalSpellingAndCue() throws {
        let lead = String(repeating: "中文，。！？；、：基础词汇", count: 20) + "🧑🏽‍🎓e\u{301} "
        for (query, token) in [("M42", "Ｍ４２"), ("C++", "Ｃ＋＋"), ("gpu", "GPU"),
                               ("CORE_data", "ＣＯＲＥ＿data"), ("a72_99", "A72_99")] {
            var item = row("match", lead + token + " 的使用说明。")
            item.cues = [.init(milliseconds: 0, utf8Offset: 0),
                         .init(milliseconds: 18_500, utf8Offset: lead.utf8.count)]
            let longer = row("other", "参考 " + token + "0。")
            let hits = Recall(query).find(in: [longer, item])
            XCTAssertEqual(hits.map(\.id), ["match"], query)
            let first = try XCTUnwrap(hits.first)
            XCTAssertTrue(first.excerpt.contains(token), query)
            XCTAssertEqual(first.offset, 18.5, query)
        }
    }

    func testTimeClueWithinAUnicodeWindowStillOutranksANewerVagueMention() {
        let lead = String(repeating: "🌕上课笔记", count: 48)
        let newer = row("new", lead + "作业要求稍后通知。", day: "2026-12-29 09:00")
        let question = Recall("作业什么时候交？")
        for time in ["周五", "星期一", "15:30", "八点", "三月", "今晚", "后天"] {
            let earlier = row("old", lead + "作业要求" + time + "提交。")
            XCTAssertEqual(question.find(in: [newer, earlier]).first?.id, "old", time)
        }
        let outside = row("elsewhere", "周五" + lead + "作业要求稍后通知。")
        XCTAssertEqual(question.find(in: [outside, newer]).first?.id, "new")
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
