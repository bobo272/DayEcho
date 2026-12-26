import XCTest
@testable import DayEchoCore

final class TextBackupTests: XCTestCase {
    let start = Clock.parse("2026-11-15 10:05")!
    var watch: Clip {
        Clip(id: "81552607-0E1B-47DF-AAC3-EFB2697E02E8", start: start, duration: 123,
             origin: "Apple Watch", text: "下周复习", cloudAllowed: true, favorite: true, resumeSeconds: 32)
    }
    var note: Clip {
        Clip(id: "EDDAD865-97E3-40C5-972C-1D49FECFD4B0", start: start.addingTimeInterval(60),
             duration: 0, origin: "手记", hasAudio: false, text: "物理实验")
    }
    var original: Archive {
        let key = watch.day
        let digest = Digest(journal: "复习笔记", notes: [.init(title: "课堂", body: "实验", sourceIDs: [note.id])],
                            tasks: [.init(title: "复习", due: nil, sourceIDs: [watch.id])],
                            plan: [.init(title: "实验", start: "2026-11-16 09:00", minutes: 40)])
        let entry = JournalEntry(digest: digest, ids: [watch.id, note.id], completed: [0], scheduled: [0])
        return Archive(clips: [watch, note], entries: [key: entry])
    }

    func testBackupOmitsLocalStateAndUnavailableText() throws {
        var source = original
        let id = UUID().uuidString
        source.deleted = [id]
        source.clips.append(Clip(id: id, start: start, duration: 1, origin: "手记", text: "已删除"))
        source.clips.append(Clip(id: UUID().uuidString, start: start, duration: 1, origin: "Apple Watch", problem: "私密路径"))
        source.sessions = [.init(startedAt: start, elapsed: 10, saved: 2, continuous: false, reason: "设备信息")]
        source.queuedSummaries = [watch.day: try XCTUnwrap(QueuedSummary(DigestRequest(day: watch.day, clips: source.clips), consent: UUID()))]
        let backup = try TextBackup(source)
        XCTAssertEqual(backup.records.count, 2)
        let raw = String(decoding: try JSONEncoder().encode(backup), as: UTF8.self)
        for omitted in [id, "已删除", "设备信息", "私密路径", "problem", "cloudAllowed", "resumeSeconds",
                        "consent", "fingerprint", "queuedSummaries", "pendingNetwork", "localOnly"] {
            XCTAssertFalse(raw.contains(omitted), omitted)
        }
    }

    func testRestoreIsRepeatableAndKeepsLinksAndProgress() throws {
        let backup = try TextBackup(original)
        var local = Archive()
        try local.restore(backup.preview(in: local, revision: 8), revision: 8)
        let entry = try XCTUnwrap(local.entries[watch.day])
        XCTAssertEqual(entry.digest.notes.first?.sourceIDs, [note.id])
        XCTAssertEqual(entry.completed, [0])
        XCTAssertEqual(entry.scheduled, [0])
        XCTAssertTrue(local.clips.allSatisfy { !$0.hasAudio && $0.ready && $0.localOnly == true && !$0.canUpload(enabled: true) })
        XCTAssertEqual(local.clips.first?.favorite, true)
        XCTAssertEqual(local.clips.first?.restored, .awaitingWatchAudio)
        XCTAssertNil(local.clips.first?.resumeAt)
        let again = try backup.preview(in: local, revision: 9)
        XCTAssertTrue(again.empty)
        XCTAssertEqual(again.duplicates, 2)
        XCTAssertEqual(again.skippedJournals, 1)
    }

    func testRestoreKeepsLocalEditsDeletionsAndNewerJournals() throws {
        var local = original
        local.remove(watch.id)
        local.clips[0].text = "本机修改"
        let backup = try TextBackup(original)
        let preview = try backup.preview(in: local, revision: 1)
        XCTAssertEqual(preview.conflicts, 2)
        XCTAssertTrue(preview.empty)
        try local.restore(preview, revision: 1)
        XCTAssertEqual(local.clips.map(\.text), ["本机修改"])
        XCTAssertTrue(local.entries.isEmpty)
        local = original
        local.entries[watch.day]?.digest.journal = "更新后的日志"
        try local.restore(backup.preview(in: local, revision: 3), revision: 3)
        XCTAssertEqual(local.entries[watch.day]?.digest.journal, "更新后的日志")
    }

    func testMergeRejectsStalePreviewWithoutPartialChanges() throws {
        var local = Archive()
        let preview = try TextBackup(original).preview(in: local, revision: 4)
        local.deleted.insert(watch.id)
        XCTAssertThrowsError(try local.restore(preview, revision: 5))
        XCTAssertThrowsError(try local.restore(preview, revision: 4))
        XCTAssertTrue(local.clips.isEmpty && local.entries.isEmpty)
    }

    func testRestoredDaysRequireManualApprovalAndCancelAffectedQueue() throws {
        var local = Archive(clips: [watch])
        var other = note
        other.id = UUID().uuidString
        other.start = Clock.parse("2026-11-14 08:00")!
        local.clips.append(other)
        let request = DigestRequest(day: watch.day, clips: local.clips)
        local.queuedSummaries = [watch.day: try XCTUnwrap(QueuedSummary(request, consent: UUID()))]
        let preview = try TextBackup(Archive(clips: [note])).preview(in: local, revision: 4)
        XCTAssertEqual(preview.cancelledRequests, 1)
        try local.restore(preview, revision: 4)
        XCTAssertNil(local.queuedSummaries)
        XCTAssertEqual(local.pendingDigests(now: Clock.parse("2026-11-17 12:00")!), [other.day])
        XCTAssertEqual(DigestRequest(day: watch.day, clips: local.clips).clips.count, 2)
    }

    func testDeletedAudioDoesNotBecomeEligibleForRetransfer() throws {
        var source = original
        source.clips[0].hasAudio = false
        let preview = try TextBackup(source).preview(in: Archive(), revision: 1)
        XCTAssertTrue(preview.clips[0].refusesAudioCopy)
        XCTAssertTrue(preview.clips[1].refusesAudioCopy)
    }

    func testRejectsInvalidOrAmbiguousData() throws {
        XCTAssertThrowsError(try TextBackup(Archive()))
        XCTAssertThrowsError(try TextBackup(Archive(clips: [note, note])))
        var bad = note
        bad.id = "../file"
        XCTAssertThrowsError(try TextBackup(Archive(clips: [bad])))
        var broken = original
        broken.entries[note.day]?.digest.tasks[0].sourceIDs = [UUID().uuidString]
        XCTAssertThrowsError(try TextBackup(broken))
        broken = original
        broken.entries[note.day]?.completed = [3]
        XCTAssertThrowsError(try TextBackup(broken))
        broken = original
        broken.entries[note.day]?.digest.plan[0].minutes = .max
        XCTAssertThrowsError(try TextBackup(broken))
    }

    func testEncryptedRoundTripWithUnicodeAndIndependentFiles() throws {
        let value = try TextBackup(original)
        let pass = "测试课表-" + UUID().uuidString + "é"
        let first = try BackupFile.seal(value, password: pass)
        let second = try BackupFile.seal(value, password: pass)
        XCTAssertNotEqual(first, second)
        XCTAssertNil(first.range(of: Data(watch.text.utf8)))
        XCTAssertNil(first.range(of: Data(pass.utf8)))
        let opened = try BackupFile.open(first, password: pass.decomposedStringWithCanonicalMapping)
        XCTAssertEqual(opened.records.map(\.text), [watch.text, note.text])
        XCTAssertEqual(opened.entries[note.day]?.completed, [0])
        XCTAssertEqual(opened.created, value.created)
    }

    func testOnlyCompleteBackupsWithMatchingPasswordOpen() throws {
        let value = try TextBackup(original)
        let pass = UUID().uuidString
        XCTAssertThrowsError(try BackupFile.seal(value, password: "太短"))
        let sealed = try BackupFile.seal(value, password: pass)
        XCTAssertThrowsError(try BackupFile.open(sealed, password: UUID().uuidString)) {
            XCTAssertEqual($0 as? TextBackup.Failure, .unreadable)
        }
        XCTAssertThrowsError(try BackupFile.open(Data(sealed.dropLast()), password: pass))
        var damaged = sealed
        damaged[damaged.count / 2] ^= 1
        XCTAssertThrowsError(try BackupFile.open(damaged, password: pass))
        var unsupported = sealed
        unsupported[7] = 255
        XCTAssertThrowsError(try BackupFile.open(unsupported, password: pass)) {
            XCTAssertEqual($0 as? TextBackup.Failure, .invalid)
        }
        XCTAssertThrowsError(try BackupFile.open(Data(), password: pass))
    }

    func testFileIORejectsLinksAndOversizedFiles() throws {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appending(path: "notes.dayecho")
        let sealed = try BackupFile.seal(TextBackup(original), password: UUID().uuidString)
        try sealed.write(to: file)
        XCTAssertEqual(try BackupFile.read(file), sealed)
        let link = temp.appending(path: "copy.dayecho")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try BackupFile.read(link))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(BackupFile.byteLimit + 1))
        try handle.close()
        XCTAssertThrowsError(try BackupFile.read(file)) {
            XCTAssertEqual($0 as? TextBackup.Failure, .tooLarge)
        }
        XCTAssertThrowsError(try BackupFile.read(temp))
    }

    func testCancelledExportDoesNotProduceAFile() async throws {
        let source = try TextBackup(original)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try BackupFile.seal(source, password: UUID().uuidString)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled export produced data")
        } catch is CancellationError {}
    }
}
