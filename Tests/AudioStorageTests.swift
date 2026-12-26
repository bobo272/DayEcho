import XCTest
@testable import DayEchoCore

final class AudioStorageTests: XCTestCase {
    private let now = Clock.parse("2027-01-31 12:00")!
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func path(_ row: Clip) -> URL { root.appending(path: row.id + ".m4a") }
    private func file(size: Int = 19, at time: String = "2026-11-05 13:00") throws -> Clip {
        let row = Clip(id: UUID().uuidString, start: try XCTUnwrap(Clock.parse(time)),
                       duration: 120, origin: "Apple Watch", text: "有文字", cloudAllowed: true)
        try Data(repeating: 7, count: size).write(to: path(row))
        return row
    }

    func testAgeUsesLocalCalendarAndListsLargestFirst() throws {
        let old = try file(size: 100, at: "2026-10-31 11:20")
        let newer = try file(size: 50, at: "2027-01-01 00:00")
        let recent = try file(size: 240, at: "2027-01-31 11:00")
        let older = try file(size: 220, at: "2026-12-31 23:59")
        let inventory = try AudioStorage(Archive(clips: [old,newer,recent,older]), root: root)
        XCTAssertEqual(inventory.totalBytes, 610)
        XCTAssertEqual(inventory.available(.quarter, now: now).map(\.id), [old.id])
        XCTAssertEqual(inventory.available(.month, now: now).map(\.id), [older.id,old.id])
        XCTAssertEqual(inventory.available(.week, now: now).count, 3)
        XCTAssertEqual(inventory.available(.all, now: now).count, 4)
        XCTAssertThrowsError(try inventory.review([recent.id], age: .month, now: now))
        XCTAssertThrowsError(try inventory.review([], age: .all, now: now))
    }

    func testPendingAndPersonalMarkersAlwaysProtected() throws {
        var rows = try (0..<10).map { _ in try file() }
        rows[0].favorite = true
        rows[1].marks = [42]
        rows[2].resumeSeconds = 30
        rows[3].text = "   "
        rows[4].problem = "待检查"
        rows[5].pendingNetwork = true
        rows[6].hasAudio = false
        rows[7].marks = [300]
        rows[8].resumeSeconds = -1
        let inventory = try AudioStorage(Archive(clips: rows), root: root)
        XCTAssertEqual(inventory.files.filter { $0.group == .protected }.count, 5)
        XCTAssertEqual(inventory.files.filter { $0.group == .pending }.count, 3)
        XCTAssertEqual(inventory.available(.all, now: now).map(\.id), [rows.last!.id])
        for r in rows.dropLast() {
            XCTAssertThrowsError(try inventory.review([r.id,rows.last!.id], age: .all, now: now))
        }
    }

    func testOnlyRecordedRegularFilesAreIncluded() throws {
        var missing = try file(), link = try file(), invalid = try file()
        let normal = try file()
        try FileManager.default.removeItem(at: path(missing))
        try FileManager.default.removeItem(at: path(link))
        try FileManager.default.createSymbolicLink(at: path(link), withDestinationURL: path(normal))
        invalid.id = "../outside"
        _ = try file()
        let inventory = try AudioStorage(Archive(clips:[normal,link,missing,invalid]), root: root)
        XCTAssertEqual(inventory.missing, 3)
        XCTAssertEqual(inventory.files.map(\.id), [normal.id])
        XCTAssertThrowsError(try AudioStorage(Archive(clips:[normal,normal]), root: root))
        XCTAssertThrowsError(try AudioStorage(Archive(clips:[normal], deleted:[normal.id]), root: root))
    }

    func testReplacedFileAndLateFavoriteOrBookmarkInvalidateReview() throws {
        let one = try file(), two = try file()
        var archive = Archive(clips:[one,two])
        let inventory = try AudioStorage(archive, root: root)
        let review = try inventory.review([one.id,two.id], age: .all, now: now)
        try review.verify(at: root)
        archive.clips[1].favorite = true
        XCTAssertThrowsError(try review.applying(to: archive))
        archive.clips[1] = two
        archive.clips[1].marks = [7]
        XCTAssertThrowsError(try review.applying(to: archive))
        XCTAssertTrue(archive.clips[0].hasAudio)
        try Data(repeating: 1, count: 19).write(to: path(two), options: .atomic)
        XCTAssertThrowsError(try review.verify(at: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path(one).path))
    }

    func testOneBatchKeepsTextAndJournalAndRejectsWatchCopies() throws {
        var a = try file(), b = try file(), c = try file()
        a.cues = [TranscriptCue(milliseconds: 500, utf8Offset: 0)]
        a.excludedFromSummary = true
        b.localOnly = true
        c.favorite = true
        let entry = JournalEntry(digest: Digest(journal: "已保存的日记", notes: [], tasks: [], plan: []), ids:[b.id])
        let archive = Archive(clips:[a,b,c],entries:[b.day: entry])
        let review = try AudioStorage(archive, root: root).review([a.id,b.id], age: .all, now: now)
        let next = try review.applying(to: archive)
        XCTAssertEqual(review.bytes, 38)
        XCTAssertEqual(next.clips.map(\.text), archive.clips.map(\.text))
        XCTAssertEqual(next.clips[2], c)
        XCTAssertFalse(next.clips[0].participates)
        XCTAssertTrue(next.clips[1].localOnly == true)
        XCTAssertTrue(next.clips.prefix(2).allSatisfy { $0.refusesAudioCopy && $0.cues == nil && $0.cloudAllowed == nil })
        XCTAssertEqual(next.entries[b.day]?.digest, entry.digest)
        XCTAssertTrue(next.deleted.isEmpty)
        XCTAssertThrowsError(try review.applying(to: next))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path(a).path))
    }
}
