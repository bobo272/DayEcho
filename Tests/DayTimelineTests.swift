import XCTest
@testable import DayEchoCore

final class DayTimelineTests: XCTestCase {
    private func clip(_ hour: String, date: String = "2026-12-20") -> Clip {
        Clip(id: UUID().uuidString, start: Clock.parse(date + " " + hour)!, duration: 180,
             origin: "Apple Watch", text: "课堂 " + hour)
    }
    func testPeriodBoundariesUseLocalStartTime() {
        let times = ["00:00","05:59","06:00","11:59","12:00","17:59","18:00","23:59"]
        let rows = times.map { clip($0) }
        let timeline = DayTimeline(rows: rows)
        XCTAssertEqual(timeline.count(), 8)
        for (index, period) in DayTimeline.Period.allCases.dropFirst().enumerated() {
            XCTAssertEqual(timeline.count(period), 2)
            XCTAssertEqual(timeline.visible(period: period, filter: .all, newestFirst: false),
                           Array(rows[(index * 2)...(index * 2 + 1)]))
        }
        XCTAssertEqual(timeline.visible(period: .day, filter: .all, newestFirst: true), rows.reversed())
    }
    func testCombinationsCountEveryVisibleClipAndNeverChangeConsent() {
        var rows = ["05:15","07:20","09:11","09:11","12:09","18:45"].map { clip($0) }
        rows[0].favorite = true
        rows[1].marks = [10]
        rows[1].excludedFromSummary = true
        rows[2].resumeSeconds = 55
        rows[3].resumeSeconds = 60
        rows[4].text = ""
        rows[5].hasAudio = false
        rows[5].origin = "手记"
        let timeline = DayTimeline(rows: rows)
        let original = DigestRequest(day: rows[0].day, clips: rows)
        for period in DayTimeline.Period.allCases {
            for filter in RecordFilter.allCases {
                let found = timeline.visible(period: period, filter: filter, newestFirst: false)
                XCTAssertEqual(found.count, timeline.count(period, filter))
                XCTAssertEqual(timeline.visible(period: period, filter: filter, newestFirst: true), found.reversed())
            }
        }
        XCTAssertEqual(timeline.visible(period: .morning, filter: .marked, newestFirst: false), [rows[1]])
        XCTAssertEqual(timeline.visible(period: .morning, filter: .resume, newestFirst: false), [rows[2],rows[3]])
        XCTAssertEqual(timeline.count(.afternoon, .favorites), 0)
        XCTAssertTrue(original.matches(timeline.rows))
        XCTAssertFalse(original.clips.contains { $0.id == rows[1].id })
    }
    func testResumeFilterRequiresPlayableCheckpointAndWorksAcrossDays() {
        var a = clip("09:00"), b = clip("18:15",date:"2026-12-19")
        a.resumeSeconds = 60
        b.resumeSeconds = 40
        var gone = clip("12:15"), invalid = clip("13:02")
        gone.resumeSeconds = 50
        gone.hasAudio = false
        invalid.resumeSeconds = 179
        let source = Archive(clips: [b,gone,invalid,a])
        XCTAssertEqual(source.search("",filter:.resume), [a,b])
        XCTAssertEqual(source.search("09:00",filter:.resume), [a])
        XCTAssertEqual(DayTimeline(rows:source.clips(on:a.day)).count(.day,.resume),1)
    }
    func testOfflineStateOnlyCountsThisDaysUnsentClips() {
        var online = clip("09:10"), rejected = clip("10:00"), local = clip("11:30")
        online.text = ""
        online.cloudAllowed = true
        online.pendingNetwork = true
        rejected.pendingNetwork = true
        local.pendingNetwork = true
        local.text = ""
        local.localOnly = true
        var other = online
        other.id = "other"
        other.start = clip("12:30",date:"2026-12-19").start
        let source = Archive(clips:[online,rejected,local,other])
        XCTAssertEqual(DayTimeline(rows:source.clips(on:online.day)).waitingForMac,[online])
        XCTAssertEqual(DayTimeline(rows:[rejected,local]).waitingForMac,[])
        XCTAssertEqual(DayTimeline(rows:[]).waitingForMac,[])
    }
    func testFailedListExcludesAlreadyCorrectedOrRemovedRecordings() {
        var problem = clip("08:00"), edited = clip("09:00"), removed = clip("11:00")
        problem.text = ""
        problem.problem = "未检测到人声"
        edited.problem = problem.problem
        removed.problem = problem.problem
        removed.text = ""
        removed.hasAudio = false
        let day = DayTimeline(rows: [problem, edited, removed])
        XCTAssertEqual(day.failedTranscripts, [problem])
        XCTAssertTrue(day.waitingForMac.isEmpty)
    }
}
