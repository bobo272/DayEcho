import XCTest
@testable import DayEchoCore

final class TaskProgressTests: XCTestCase {
    private let todo = Digest.Todo(title: "交实验记录", due: "2027-01-01 14:00", sourceIDs: ["a", "b"])

    private func entry(_ tasks: [Digest.Todo], done: Set<Int> = []) -> JournalEntry {
        JournalEntry(digest: Digest(journal: "", notes: [], tasks: tasks, plan: []), ids: ["a","b"], completed: done)
    }

    func testSourceOrderCanChangeButTitleDateAndSourceMembershipMustMatch() {
        var reordered = todo, renamed = todo, moved = todo, other = todo
        reordered.sourceIDs = ["b", "a"]
        renamed.title = "准备实验记录"
        moved.due = nil
        other.sourceIDs = ["a"]
        var next = entry([renamed, moved, other, reordered])
        next.restoreProgress(from: entry([todo], done: [0]))
        XCTAssertEqual(next.completed, [3])
    }

    func testOneCheckedTaskDoesNotCheckEveryDuplicate() {
        var next = entry([todo, todo, todo])
        next.restoreProgress(from: entry([todo, todo], done: [0, 999]))
        XCTAssertEqual(next.completed, [0])
    }

    func testProgressOnTheSecondIdenticalItemStaysOnTheSecond() {
        var next = entry([todo, todo])
        next.restoreProgress(from: entry([todo, todo], done: [1]))
        XCTAssertEqual(next.completed, [1])
    }
}
