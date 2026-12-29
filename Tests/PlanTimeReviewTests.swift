import XCTest
@testable import DayEchoCore

final class PlanTimeReviewTests: XCTestCase {
    private func warning(_ quote: String, _ start: String, day: String = "2026-12-29") -> String? {
        let plan = Digest.Plan(title: "讨论", start: start, minutes: 30,
                               evidence: .init(sourceID: "a", quote: quote))
        return PlanTimeReview.warning(for: plan, recordedOn: day)
    }

    func testRelativeDateComesFromTheJournalAcrossYears() {
        let quote = "下周三下午三点在图书馆讨论项目"
        XCTAssertNil(warning(quote, "2027-01-06 15:00"))
        let issue = warning(quote, "2026-12-30 15:00")
        XCTAssertTrue(issue?.contains("2027-01-06 15:00") == true)
        XCTAssertTrue(issue?.contains("2026-12-30 15:00") == true)
        XCTAssertNil(warning("明天晚上八点交作业", "2027-01-01 20:00", day: "2026-12-31"))
        XCTAssertNotNil(warning("后天晚上八点交作业", "2027-01-01 20:00", day: "2026-12-31"))
    }

    func testWeekStartsOnMondayAndBareWeekdaysDoNotGuessAWeek() {
        XCTAssertNil(warning("下周一上午九点答疑", "2027-01-04 09:00", day: "2027-01-03"))
        XCTAssertNil(warning("这周天早上七点半拍照", "2027-01-03 07:30"))
        XCTAssertNotNil(warning("本周天早上七点半拍照", "2027-01-10 07:30"))
        for start in ["2026-12-30 15:00", "2027-01-06 15:00"] {
            XCTAssertNil(warning("星期三下午三点在图书馆", start))
        }
        XCTAssertNotNil(warning("周三下午三点讨论", "2026-12-31 15:00"))
        XCTAssertNotNil(warning("周三下午三点讨论", "2026-12-30 03:00"))
    }

    func testClockFormsAndLeapDay() {
        for quote in ["明天 １５：３０ 开会", "明天下午三点半开会", "明天下午３点半开会", "明天下午3:30到图书馆"] {
            XCTAssertNil(warning(quote, "2026-12-30 15:30"))
            XCTAssertNotNil(warning(quote, "2026-12-30 15:00"))
        }
        XCTAssertNil(warning("今天上午十一点一刻开会", "2026-12-29 11:15"))
        XCTAssertNil(warning("明天下午两点三刻开会", "2024-02-29 14:45", day: "2024-02-28"))
        XCTAssertNotNil(warning("明天下午两点三刻开会", "2024-03-01 14:45", day: "2024-02-28"))
    }

    func testShortSpokenTimesAndLocationLabels() {
        XCTAssertNil(warning("明早七点出发，地点在东门", "2026-12-30 07:00"))
        XCTAssertNotNil(warning("明早七点出发，地点在东门", "2026-12-30 19:00"))
        XCTAssertNil(warning("今晚八点开会", "2026-12-29 20:00"))
        XCTAssertNotNil(warning("时间：今晚八点开会", "2026-12-30 20:00"))
        XCTAssertNotNil(warning("明晚八点半讨论重点", "2026-12-30 20:00"))
        XCTAssertNil(warning("今晚八点、明早七点都行", "2026-12-31 20:00"))
    }

    func testUnclearExpressionsNeverProduceConfidentCorrections() {
        for quote in ["明天下午三点改到周五", "明天下午三点或四点", "原来是周四，现在改到周五晚上八点",
                      "每周三下午三点见", "明天下午三点十分", "明天下午三点前", "明天下午三点到四点",
                      "大后天上午九点", "下下周五晚上八点", "下周一或下周二下午两点", "明天上午十二点",
                      "明天 25:30", "明天 14:61", "明天下午3:69", "明天9:00:30", "三点讨论", "明天开会", "明天下午两点左右",
                      "明天下午三点之前交报告", "大约明天上午十点", "明天上午十点钟以前", "周五上午九点的会议取消"] {
            XCTAssertNil(warning(quote, "2026-12-31 21:00"), quote)
        }
        XCTAssertNil(warning("明天下午三点", "bad"))
        XCTAssertNil(warning("明天下午三点", "2027-01-01 12:00", day: "bad"))
        let plan = Digest.Plan(title: "明天下午三点", start: "2027-01-01 12:00", minutes: 30)
        XCTAssertNil(PlanTimeReview.warning(for: plan, recordedOn: "2026-12-29"))
    }
}
