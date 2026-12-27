import XCTest
@testable import DayEchoCore

final class JournalHistoryTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private let tricky = "\"clips\":[{}]\n日记 🖋️ cafe\u{301} \u{0} / \\"

    private func source(_ older: Int = 1_024, pending: Int = 3) -> Archive {
        var a = Archive()
        for i in 0..<(older + pending) {
            var clip = Clip(id: UUID().uuidString, start: now.addingTimeInterval(Double(i)),
                            duration: 180, origin: "Apple Watch", text: i < older ? tricky : "")
            if i == 0 {
                clip.marks = [3, 14]
                clip.resumeSeconds = 20
                clip.excludedFromSummary = true
                clip.cues = [.init(milliseconds: 0, utf8Offset: 0)]
            }
            a.clips.append(clip)
        }
        a.deleted = [UUID().uuidString]
        a.entries["clips"] = JournalEntry(digest: .init(journal: tricky, notes: [], tasks: [], plan: []),
                                           ids: [a.clips[1].id], generated: now)
        return a
    }

    private func save(_ a: Archive, _ i: Int, _ rev: UInt, _ history: JournalHistory? = nil,
                      reuse: Bool = true) throws -> JournalIndex.TranscriptSave {
        var result = a.clips[i]
        result.text = "\(i) " + tricky
        let save = try XCTUnwrap(JournalIndex.TranscriptSave(result, original: a.clips[i], in: a,
                                                             revision: rev, consent: nil,
                                                             history: history, reuseHistory: reuse))
        let loaded = try JSONDecoder().decode(Archive.self, from: save.data)
        var expected = a.clips
        expected[i] = result
        XCTAssertEqual(loaded.clips, expected)
        XCTAssertEqual(Array(loaded.clips[0].text.utf8), Array(expected[0].text.utf8))
        XCTAssertEqual(loaded.entries, a.entries)
        XCTAssertEqual(loaded.deleted, a.deleted)
        return save
    }

    func testFullArchiveCanBeReopenedAfterEveryStepAndNoHistoryRemainsAtEnd() throws {
        let one = try save(source(), 1_024, UInt.max)
        XCTAssertNotNil(one.history)
        let two = try save(one.archive, 1_025, 0, one.history)
        XCTAssertNotNil(two.history)
        let last = try save(two.archive, 1_026, 1, two.history)
        XCTAssertNil(last.history)
    }

    func testRevisionChangePreservesEditsAndDeletedIDs() throws {
        let old = try save(source(1_100), 1_100, 15)
        var updated = old.archive
        updated.clips[0].text = "已手动校对"
        updated.remove(updated.clips[7].id)
        _ = try save(updated, 1_100, 17, old.history)
    }

    func testMovingBackBeforeBoundaryDoesNotRestoreOldContent() throws {
        var original = source()
        original.clips[8].text = ""
        let first = try save(original, 1_024, 0)
        XCTAssertNotNil(first.history)
        let next = try save(first.archive, 8, 1, first.history)
        XCTAssertNil(next.history)
    }

    func testSmallOrSingleSaveAndMemoryPressureUseFullEncoder() throws {
        XCTAssertNil(try save(source(1_023), 1_023, 0).history)
        XCTAssertNil(try save(source(pending: 1), 1_024, 0).history)
        let first = try save(source(), 1_024, 0)
        XCTAssertNil(try save(first.archive, 1_025, 1, first.history, reuse: false).history)
    }

    func testReuseRequiresAKnownBoundedSizeAndChecksTheLatestFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(JournalHistory.allowsReuse(of: file, count: 35_040))
        try Data("{}".utf8).write(to: file)
        XCTAssertFalse(JournalHistory.allowsReuse(of: file, count: 1_024))
        XCTAssertTrue(JournalHistory.allowsReuse(of: file, count: 1_025))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 24 * 1_024 * 1_024 + 1)
        try handle.close()
        XCTAssertFalse(JournalHistory.allowsReuse(of: file, count: 1_025))
        try Data("{}".utf8).write(to: file, options: .atomic)
        XCTAssertTrue(JournalHistory.allowsReuse(of: file, count: 1_025))
    }

    func testUnexpectedEncoderLayoutFallsBackInsteadOfWritingAmbiguousBytes() {
        let prefix = Data("[{}]".utf8)
        for tail in ["{}", #"{"clips":[]}"#, #"{"clips": [{}]}"#, #"{"clips":[{}],"other":{"clips":[{}]}}"#] {
            XCTAssertNil(JournalHistory.join(prefix, Data(tail.utf8)))
        }
        let archive = Data(#"{"clips":[{}]}"#.utf8)
        for bytes in ["", "[]", "{}", "[0]", "[{}"] {
            XCTAssertNil(JournalHistory.join(Data(bytes.utf8), archive))
        }
    }
}

extension JournalHistoryTests {
    func testAppendingPreservesEveryEarlierFieldAndPersistsFreshMetadata() throws {
        var next = source(1_025, pending: 0)
        var revision = UInt.max
        var last: JournalHistory?
        for i in 1...4 {
            let count = next.clips.count
            let prefix = try XCTUnwrap(JournalHistory.prepareAppend(next, revision: revision, previous: last))
            XCTAssertNil(try prefix.appending(next, after: count, revision: revision))
            next.clips.append(Clip(id: UUID().uuidString, start: now, duration: 30, origin: "Apple Watch",
                                   text: tricky + String(i), excludedFromSummary: true))
            next.deleted.insert(UUID().uuidString)
            next.entries["clips"]?.outdated = i.isMultiple(of: 2)
            let saved = try XCTUnwrap(prefix.appending(next, after: count, revision: revision))
            let reopened = try JSONDecoder().decode(Archive.self, from: saved.data)
            XCTAssertEqual(reopened.clips, next.clips)
            XCTAssertEqual(reopened.deleted, next.deleted)
            XCTAssertEqual(reopened.entries, next.entries)
            XCTAssertEqual(reopened.clips.map { Array($0.text.utf8) }, next.clips.map { Array($0.text.utf8) })
            last = saved.history
            revision &+= 1
        }
    }

    func testInterveningEditDiscardsPendingAppendBytes() throws {
        var a = source(1_028, pending: 0)
        let prefix = try XCTUnwrap(JournalHistory.prepareAppend(a, revision: 12, previous: nil))
        a.clips[2].text = "保留后来的校对"
        a.remove(a.clips[3].id)
        let fresh = try XCTUnwrap(JournalHistory.prepareAppend(a, revision: 14, previous: prefix))
        let count = a.clips.count
        a.clips.append(contentsOf: source(2, pending: 0).clips)
        XCTAssertNil(try prefix.appending(a, after: count, revision: 14))
        let data = try XCTUnwrap(fresh.appending(a, after: count, revision: 14)).data
        let reopened = try JSONDecoder().decode(Archive.self, from: data)
        XCTAssertEqual(reopened.clips, a.clips)
        XCTAssertEqual(reopened.deleted, a.deleted)
    }

    func testSmallIntakesAndSupersededHistorySkipThePrefix() throws {
        let prefix = try XCTUnwrap(JournalHistory.prepareAppend(source(), revision: 1, previous: nil))
        let small = source(1_024, pending: 0)
        XCTAssertNil(JournalHistory.prepareAppend(small, revision: 2, previous: prefix))
        XCTAssertNil(try prefix.appending(small, after: small.clips.count, revision: 1))
    }
}
