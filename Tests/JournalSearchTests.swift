import XCTest
@testable import DayEchoCore

final class JournalSearchTests: XCTestCase {
    private let first = "2026-09-01"
    private let second = "2026-09-03"
    private var archive: Archive {
        let one = Digest(journal: "天文课",
                         notes: [.init(title: "地月系统", body: String(repeating: "复习", count: 120) + "潮汐实验", sourceIDs: ["a"])],
                         tasks: [.init(title: "完成观测记录", due: "2026-09-05 11:20", sourceIDs: ["a"]),
                                 .init(title: "小组讨论", due: nil, sourceIDs: ["a"])],
                         plan: [.init(title: "借望远镜", start: "2026-09-02 08:30", minutes: 30)])
        let two = Digest(journal: "小组复盘", notes: [],
                         tasks: [.init(title: "整理报告", due: "2026-09-04 12:00", sourceIDs: ["b"]),
                                 .init(title: "完成上课签到", due: "2026-09-03 08:00", sourceIDs: ["b"])],
                         plan: [])
        return Archive(entries: [first: .init(digest: one, ids: ["a"], outdated: true),
                                 second: .init(digest: two, ids: ["b"], completed: [1])])
    }
    func testFindsJournalNotesAndADeepMatchWithContext() {
        let found = JournalSearch("９月１日 潮汐 天文", in: archive)
        XCTAssertEqual(found.entries.map(\.id), [first])
        XCTAssertEqual(found.entries.first?.title, "地月系统")
        XCTAssertTrue(found.entries[0].excerpt.contains("潮汐"))
        XCTAssertTrue(found.entries[0].excerpt.hasPrefix("…"))
        XCTAssertTrue(found.entries[0].outdated)
        XCTAssertTrue(found.tasks.isEmpty)
        XCTAssertEqual(JournalSearch("望远镜 ０８：３０", in: archive).entries.map(\.id), [first])
        XCTAssertTrue(JournalSearch("潮汐 复盘", in: archive).entries.isEmpty)
    }
    func testOutstandingTasksSortByDueThenCompletedAndRetainOriginalIndex() {
        let result = JournalSearch("", in: archive)
        XCTAssertEqual(result.entries.map(\.id), [second, first])
        XCTAssertEqual(result.tasks.map(\.task.title), ["整理报告", "完成观测记录", "小组讨论", "完成上课签到"])
        XCTAssertEqual(result.tasks.map(\.index), [0, 0, 1, 1])
        XCTAssertEqual(result.remaining, 3)
        XCTAssertEqual(Set(result.tasks.map(\.id)).count, 4)
        XCTAssertEqual(JournalSearch("９月４日 报告", in: archive).tasks.map(\.day), [second])
        XCTAssertEqual(JournalSearch("2026-09-01 11:20", in: archive).tasks.map(\.day), [first])
        XCTAssertTrue(JournalSearch("观测 签到", in: archive).tasks.isEmpty)
    }
    func testRemovedSourceDoesNotLeaveSearchableTaskOrJournal() {
        var local = archive
        local.clips = [Clip(id: "a", start: Clock.parse(first + " 09:00")!, duration: 3, origin: "手记", text: "课程")]
        local.remove("a")
        XCTAssertTrue(JournalSearch("地月系统", in: local).entries.isEmpty)
        XCTAssertTrue(JournalSearch("小组讨论", in: local).tasks.isEmpty)
        XCTAssertEqual(JournalSearch("", in: local).tasks.count, 2)
    }
}
