import XCTest
@testable import DayEchoCore

final class SummaryScopeTests: XCTestCase {
    private let stamp = Clock.parse("2026-12-26 10:15")!
    private let now = Clock.parse("2026-12-26 21:31")!
    private var lesson: Clip {
        Clip(id: UUID().uuidString, start: stamp, duration: 12, origin: "Apple Watch",
             text: "月球的公转周期")
    }

    // Decode from the archive format to exercise migrations as well as in-memory requests.
    private func excluded() throws -> Clip {
        let item = Clip(id: UUID().uuidString, start: stamp.addingTimeInterval(90), duration: 0,
                        origin: "手记", hasAudio: false, text: "PRIVATE-MARKER")
        let data = try JSONEncoder().encode(item)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        raw["excludedFromSummary"] = true
        return try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private func journal(_ ids: [String]) -> JournalEntry {
        JournalEntry(digest: Digest(journal: "月相", notes: [], tasks: [], plan: []), ids: ids)
    }

    func testExcludedTextStaysSearchableAndNeverEntersRequest() throws {
        let a = lesson, b = try excluded(), archive = Archive(clips: [a, b])
        let request = DigestRequest(day: a.day, clips: archive.clips)
        XCTAssertEqual(request.clips.map(\.id), [a.id])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains("PRIVATE-MARKER"))
        XCTAssertEqual(archive.search("PRIVATE-MARKER", filter: .all).map(\.id), [b.id])
        XCTAssertTrue(request.plainText.contains(a.text))
        XCTAssertFalse(request.plainText.contains(b.text))
        XCTAssertTrue(archive.includesExcludedText(journal([a.id,b.id])))
        XCTAssertFalse(archive.includesExcludedText(journal([a.id])))
        XCTAssertTrue(request.matches([a]))
        XCTAssertFalse(request.matches([b]))
        XCTAssertNil(QueuedSummary(DigestRequest(day: b.day, clips: [b]), consent: UUID()))
        XCTAssertTrue(Archive(clips: [b]).pendingDigests(now: now).isEmpty)
    }

    func testExcludingAnApprovedLineInvalidatesOnlyItsRequest() throws {
        let a = lesson, b = try excluded(), grant = UUID()
        var publicCopy = Clip(id: b.id, start: b.start, duration: 0, origin: "手记", hasAudio: false)
        publicCopy.text = b.text
        var earlier = lesson
        earlier.start = stamp.addingTimeInterval(-86400)
        var archive = Archive(clips: [a, publicCopy, earlier])
        let today = DigestRequest(day: a.day, clips: archive.clips)
        let other = DigestRequest(day: earlier.day, clips: archive.clips)
        archive.queuedSummaries = [
            a.day: try XCTUnwrap(QueuedSummary(today, consent: grant, now: stamp)),
            earlier.day: try XCTUnwrap(QueuedSummary(other, consent: grant, now: stamp))
        ]
        archive.clips[1] = b
        XCTAssertFalse(today.matches(archive.clips))
        archive.pruneSummaries(consent: grant, now: now)
        XCTAssertNil(archive.queuedSummaries?[a.day])
        XCTAssertNotNil(archive.queuedSummaries?[earlier.day])
        XCTAssertEqual(archive.pendingDigests(now: now), [a.day])
    }

    func testUnrelatedPrivateClipDoesNotInvalidateJournalOrBlockNightly() throws {
        let a = lesson
        var b = try excluded()
        b.text = ""
        b.hasAudio = true
        var archive = Archive(clips: [a, b])
        XCTAssertEqual(archive.pendingDigests(now: now), [a.day])
        archive.entries[a.day] = journal([a.id])
        XCTAssertFalse(try XCTUnwrap(DayIndex(archive: archive).rows.first).needsUpdate)
        XCTAssertEqual(archive.pendingDigests(now: now), [])
        var result = b
        result.text = "PRIVATE-MARKER"
        XCTAssertTrue(archive.applyTranscript(result, original: b))
        XCTAssertEqual(archive.pendingDigests(now: now), [])
        archive.remove(b.id)
        XCTAssertEqual(archive.entries[a.day]?.ids, [a.id])
    }

    func testBackupMergesOnlyMoreRestrictiveChoicesAndCancelsQueue() throws {
        let a = lesson, b = try excluded(), grant = UUID()
        let backup = try TextBackup(Archive(clips: [a,b]))
        var localB = b
        localB.excludedFromSummary = nil
        localB.favorite = true
        var local = Archive(clips: [a,localB])
        let input = DigestRequest(day: b.day, clips: local.clips)
        local.queuedSummaries = [b.day: try XCTUnwrap(QueuedSummary(input, consent: grant, now: stamp))]
        let delta = try backup.preview(in: local, revision: 3)
        XCTAssertFalse(delta.empty)
        XCTAssertEqual(delta.cancelledRequests, 1)
        XCTAssertEqual(delta.newExclusions, [b.id])
        XCTAssertTrue(local.clips[1].participates)
        let publicBackup = try TextBackup(local)
        try local.restore(delta, revision: 3)
        XCTAssertNil(local.queuedSummaries)
        XCTAssertTrue(local.clips[1].favorite == true)
        XCTAssertFalse(local.clips[1].participates)
        XCTAssertTrue(try publicBackup.preview(in: local, revision: 4).empty)
        XCTAssertTrue(try backup.preview(in: local, revision: 4).empty)
        XCTAssertEqual(DigestRequest(day: b.day, clips: local.clips).clips.map(\.id), [a.id])
    }

    func testScopedDraftSurvivesRestartAndOldDraftDecodes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let draft = NoteDraft(id: UUID(), date: stamp, text: "草稿", excludedFromSummary: true)
        try NoteDraftStore(file:url).save(draft)
        let store = NoteDraftStore(file:url)
        XCTAssertEqual(try store.restore(excluding: Archive()), draft)
        let old = NoteDraft(id: UUID(), date: stamp, text: "旧草稿")
        try store.save(old)
        XCTAssertNil(try store.restore(excluding: Archive())?.excludedFromSummary)
    }

    func testExclusionSurvivesBackupAndOlderArchivesRemainReadable() throws {
        let a = lesson, b = try excluded()
        let pw = UUID().uuidString
        let legacy = try BackupFile.seal(TextBackup(Archive(clips: [a])), password: pw)
        XCTAssertEqual(legacy[7], 1)
        let legacyBackup = try BackupFile.open(legacy, password: pw)
        XCTAssertEqual(legacyBackup.records.first?.text, a.text)
        let file = try BackupFile.seal(TextBackup(Archive(clips: [a, b])), password: pw)
        // Earlier apps must decline scoped backups instead of silently dropping exclusions.
        XCTAssertEqual(file[7], 2)
        let backup = try BackupFile.open(file, password: pw)
        var restored = Archive()
        try restored.restore(try backup.preview(in: restored, revision: 0), revision: 0)
        XCTAssertEqual(restored.clips.count, 2)
        XCTAssertEqual(restored.pendingDigests(now: now), [])
        XCTAssertEqual(DigestRequest(day: a.day, clips: restored.clips).clips.map(\.id), [a.id])
    }
}
