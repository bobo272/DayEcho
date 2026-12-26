import XCTest
@testable import DayEchoCore

final class JournalIndexTests: XCTestCase {
    private func location() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appending(path: "timeline.json")
    }

    func testOnlyANewIndexMayStartEmpty() throws {
        let file = try location()
        XCTAssertTrue(try JournalIndex.read(file).clips.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertThrowsError(try JournalIndex.read(file, allowNew: false))
    }

    func testOldIndexLoadsWithoutOptionalFieldsOrRewritingIt() throws {
        let file = try location(), id = UUID().uuidString
        let data = Data("""
        {"clips":[{"id":"\(id)","start":813000000,"duration":20,"origin":"Apple Watch",
                   "hasAudio":true,"text":"课程"}],"entries":{},"deleted":[]}
        """.utf8)
        try data.write(to: file)
        let archive = try JournalIndex.read(file)
        XCTAssertEqual(archive.clips.first?.id, id)
        XCTAssertNil(archive.queuedSummaries)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testTruncatedFileCanBeReadAgainAfterRecovery() throws {
        let file = try location()
        for data in [Data(), Data("{\"clips\":[".utf8), Data("{}".utf8)] {
            try data.write(to: file)
            XCTAssertThrowsError(try JournalIndex.read(file)) { error in
                XCTAssertEqual(error as? JournalIndex.Issue, .damaged)
            }
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        let valid = Archive(deleted: [UUID().uuidString])
        try JSONEncoder().encode(valid).write(to: file)
        XCTAssertEqual(try JournalIndex.read(file, allowNew: false).deleted, valid.deleted)
    }

    func testAmbiguousRecordingIDsCannotTriggerCleanup() throws {
        let file = try location()
        let clip = Clip(id: UUID().uuidString, start: Date(), duration: 10, origin: "Apple Watch")
        var invalid = clip
        invalid.id = "invalid"
        for archive in [Archive(clips: [clip], deleted: [clip.id]), Archive(clips: [clip, clip]),
                        Archive(clips: [invalid]), Archive(deleted: ["invalid"])] {
            let data = try JSONEncoder().encode(archive)
            try data.write(to: file)
            XCTAssertThrowsError(try JournalIndex.read(file))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testDirectoryAndLinksAreNotNewIndexes() throws {
        let file = try location()
        let target = file.deletingLastPathComponent().appending(path: "target")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try JournalIndex.read(file))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try JournalIndex.read(file))
        let data = try JSONEncoder().encode(Archive())
        try data.write(to: target)
        XCTAssertThrowsError(try JournalIndex.read(file))
        XCTAssertEqual(try Data(contentsOf: target), data)
    }
}
