import XCTest
@testable import DayEchoCore

final class NoteDraftTests: XCTestCase {
    private func store() throws -> NoteDraftStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return NoteDraftStore(file: folder.appending(path: "draft.json"))
    }

    func testRestoresOnlyPendingDraftAndLeavesSummariesUntouched() throws {
        let file = try store()
        let draft = NoteDraft(id: UUID(), date: .now, text: "草稿尚未确认")
        var archive = Archive()
        try file.save(draft)
        XCTAssertEqual(try file.restore(excluding: archive), draft)
        XCTAssertTrue(archive.search("草稿", filter: .all).isEmpty)
        XCTAssertTrue(DigestRequest(day: Clock.day(draft.date), clips: archive.clips).clips.isEmpty)
        archive.clips.append(Clip(id: draft.id.uuidString, start: draft.date, duration: 0,
                                  origin: "手记", hasAudio: false, text: draft.text))
        XCTAssertNil(try file.restore(excluding: archive))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.file.path))
        archive.remove(draft.id.uuidString)
        try file.save(draft)
        XCTAssertNil(try file.restore(excluding: archive))
    }

    func testNoEmptyFileAndNoCorruptOverwrite() throws {
        let file = try store()
        try file.save(NoteDraft(id: UUID(), date: .now, text: "  \n　"))
        XCTAssertNil(try file.restore(excluding: Archive()))
        let bad = Data("invalid".utf8)
        try bad.write(to: file.file)
        XCTAssertThrowsError(try file.restore(excluding: Archive()))
        XCTAssertEqual(try Data(contentsOf: file.file), bad)
        try file.remove()
        try file.remove()
        XCTAssertNil(try file.restore(excluding: Archive()))
    }
}
