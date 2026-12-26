import XCTest
@testable import DayEchoCore

final class QueuedSummaryTests: XCTestCase {
    let start = Clock.parse("2026-12-26 19:30")!
    let consent = UUID()
    var note: Clip {
        Clip(id: "n", start: start, duration: 0, origin: "手记", hasAudio: false, text: "天文观察笔记")
    }
    func testRequestRequiresUnchangedTextAndPermission() throws {
        let request = DigestRequest(day: note.day, clips: [note])
        let item = try XCTUnwrap(QueuedSummary(request, consent: consent, now: start))
        XCTAssertNil(QueuedSummary(DigestRequest(day: note.day, clips: []), consent: consent, now: start))
        XCTAssertFalse(item.allows(request, consent: nil, now: start))
        XCTAssertFalse(item.allows(request, consent: UUID(), now: start))
        XCTAssertFalse(item.allows(request, consent: consent, now: start.addingTimeInterval(-1)))
        XCTAssertTrue(item.allows(request, consent: consent, now: start))
        XCTAssertTrue(item.allows(request, consent: consent, now: item.expires.addingTimeInterval(-1)))
        XCTAssertFalse(item.allows(request, consent: consent, now: item.expires))
        var corrected = note
        corrected.text = "校对后的天文观察笔记"
        XCTAssertFalse(item.allows(.init(day: note.day, clips: [corrected]), consent: consent, now: start))
    }

    func testRestartNoDuplicateTextAndSingleConsumption() throws {
        let request = DigestRequest(day: note.day, clips: [note])
        let item = try XCTUnwrap(QueuedSummary(request, consent: consent, now: start))
        let encoded = try JSONEncoder().encode(item)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(note.text))
        let archive = Archive(clips: [note], queuedSummaries: [note.day:item])
        var restored = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(archive))
        restored.clips[0].favorite = true
        restored.pruneSummaries(consent: consent, now: start)
        XCTAssertEqual(restored.queuedSummaries?[note.day], item)
        XCTAssertEqual(restored.pendingDigests(now: start.addingTimeInterval(9000)), [])
        XCTAssertFalse(restored.removeSummary(for: note.day, id: UUID()))
        XCTAssertTrue(restored.removeSummary(for: note.day, id: item.id))
        XCTAssertFalse(restored.removeSummary(for: note.day, id: item.id))
        XCTAssertNil(restored.queuedSummaries)
    }

    func testPruneChangedSourcesAndExpiredDaysIndependently() throws {
        var other = note
        other.start = start.addingTimeInterval(24 * 3600)
        other.id = "second"
        let rows = [note,other]
        let first = try XCTUnwrap(QueuedSummary(.init(day: note.day, clips: rows), consent: consent, now: start))
        let second = try XCTUnwrap(QueuedSummary(.init(day: other.day, clips: rows), consent: consent, now: start.addingTimeInterval(30)))
        let original = Archive(clips: rows, queuedSummaries: [note.day:first,other.day:second])
        let now = start.addingTimeInterval(40)
        var current = original
        current.remove(note.id)
        current.pruneSummaries(consent: consent, now: now)
        XCTAssertEqual(current.queuedSummaries, [other.day:second])
        current.pruneSummaries(consent: nil, now: now)
        XCTAssertNil(current.queuedSummaries)
        current = original
        current.pruneSummaries(consent: consent, now: first.expires)
        XCTAssertEqual(current.queuedSummaries, [other.day:second])
        current.pruneSummaries(consent: consent, now: second.expires)
        XCTAssertNil(current.queuedSummaries)
    }
}
