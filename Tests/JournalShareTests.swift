import XCTest
@testable import DayEchoCore

final class JournalShareTests: XCTestCase {
    private let day = "2026-12-15"
    private var view: JournalShare {
        let digest = Digest(journal: "个人日记", notes: [
            .init(title: "课程", body: "距离与光年", sourceIDs: ["source-0"]),
            .init(title: "课程", body: "私下讨论", sourceIDs: ["source-1"])
        ], tasks: [
            .init(title: "整理资料", due: nil, sourceIDs: ["source-1"]),
            .init(title: "整理资料", due: "2026-12-16 11:00", sourceIDs: ["source-0"])
        ], plan: [
            .init(title: "小组会议", start: "2026-12-16 11:00", minutes: 30),
            .init(title: "小组会议", start: "2026-12-16 16:00", minutes: 20)
        ])
        var entry = JournalEntry(digest: digest, ids: ["source-0", "source-1"])
        entry.completed.insert(1)
        entry.scheduled.insert(1)
        return JournalShare(day: day, entry: entry, demo: false, initial: .note(0))
    }

    func testSharingANoteIncludesNoOtherSectionsOrIDs() throws {
        let share = view
        XCTAssertEqual(share.markdown([share.initial]), "# \(day) · 拾声\n\n## 纪要\n\n### 课程\n距离与光年")
        XCTAssertEqual(share.markdown([.journal]), "# \(day) · 拾声\n\n个人日记")
        XCTAssertNil(share.markdown([]))
        XCTAssertNil(share.markdown([.note(-1), .task(2), .plan(Int.max)]))
    }

    func testSelectedOccurrencesKeepTheirOwnStatusAndOrder() throws {
        let share = view
        let first = try XCTUnwrap(share.markdown([.task(0), .plan(0)]))
        XCTAssertTrue(first.contains("- [ ] 整理资料"))
        XCTAssertFalse(first.contains("已加入日历"))
        let later = try XCTUnwrap(share.markdown([.plan(1), .task(1)]))
        XCTAssertTrue(later.contains("- [x] 整理资料  2026-12-16 11:00"))
        XCTAssertTrue(later.contains("16:00 · 20 分钟  小组会议（已加入日历）"))
        XCTAssertFalse(later.contains("30 分钟"))
        XCTAssertEqual(share.items.count, 7)
        XCTAssertEqual(share.markdown(Set(share.items)), "# \(day) · 拾声\n\n" + share.entry.markdown)
    }

    func testPlainTextContainsOnlySelectedItemsWithoutMarkupOrMetadata() {
        let share = view
        XCTAssertEqual(share.plainText([.note(0)]), "课程\n距离与光年")
        XCTAssertEqual(share.plainText([.task(1), .plan(0)]),
                       "2026-12-15\n\n已完成 · 整理资料\n截止 2026-12-16 11:00\n\n日程草案 · 小组会议\n2026-12-16 11:00 · 30 分钟")
        XCTAssertEqual(share.plainText([.plan(1)]), "已加入日历 · 小组会议\n2026-12-16 16:00 · 20 分钟")
        XCTAssertNil(share.plainText([]))
        XCTAssertNil(share.plainText([.note(2), .task(-1)]))
    }

    func testExclusionRemovalAndReplacementInvalidatePreview() {
        let share = view
        let sources = share.entry.ids.map {
            Clip(id: $0, start: Clock.parse(day+" 09:00")!, duration: 0,
                 origin: "手记", hasAudio: false, text: "不发送的原文")
        }
        let saved = Archive(clips: sources, entries: [day: share.entry])
        XCTAssertTrue(share.isCurrent(in: saved, demo: false))
        XCTAssertFalse(share.isCurrent(in: saved, demo: true))
        var copy = saved
        copy.clips[1].excludedFromSummary = true
        XCTAssertFalse(share.isCurrent(in: copy, demo: false))
        copy = saved
        copy.clips.removeLast()
        XCTAssertFalse(share.isCurrent(in: copy, demo: false))
        copy = saved
        copy.entries[day]?.completed.removeAll()
        XCTAssertFalse(share.isCurrent(in: copy, demo: false))
        copy = saved
        copy.entries[day]?.digest.notes.reverse()
        XCTAssertFalse(share.isCurrent(in: copy, demo: false))
        copy = saved
        copy.entries[day]?.outdated = true
        XCTAssertFalse(share.isCurrent(in: copy, demo: false))
        let demo = JournalShare(day: day, entry: share.entry, demo: true, initial: .journal)
        XCTAssertTrue(demo.isCurrent(in: Archive(), demo: true))
        XCTAssertFalse(demo.isCurrent(in: saved, demo: false))
    }
}
