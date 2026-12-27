import CryptoKit
import XCTest
@testable import DayEchoCore

final class SummaryReceiptTests: XCTestCase {
    private let sent = Clock.parse("2026-12-26 23:59")!
    private let pair = Pairing(url: "https://192.168.1.2:8787", token: String(repeating: "a", count: 43),
                               pin: String(repeating: "d", count: 64))
    private var clip: Clip {
        Clip(id: "00000000-1111-4444-8888-000000000001", start: sent, duration: 0, origin: "手记", hasAudio: false, text: "读书小组笔记")
    }

    func testAddressChangeIsAllowedButNewPairingAndProviderAreNot() throws {
        let receipt = SummaryReceipt(mac: pair, provider: "codex")
        let moved = Pairing(url: "https://10.0.0.5:8787", token: pair.token, pin: pair.pin.uppercased())
        let otherKey = Pairing(url: moved.url, token: pair.token + "b", pin: pair.pin)
        let otherPin = Pairing(url: moved.url, token: pair.token, pin: String(repeating: "e", count: 64))
        XCTAssertTrue(receipt.accepts(mac: moved, provider: "codex"))
        XCTAssertFalse(receipt.accepts(mac: otherKey, provider: "codex"))
        XCTAssertFalse(receipt.accepts(mac: otherPin, provider: "codex"))
        XCTAssertFalse(receipt.accepts(mac: pair, provider: "api"))
        XCTAssertNotEqual(receipt.id, SummaryReceipt(mac: pair, provider: "codex").id)
    }

    func testReceiptPersistsWithoutSecretsAndStaysOutOfTextBackup() throws {
        let receipt = SummaryReceipt(mac: pair, provider: "api")
        var book = Archive(clips: [clip])
        let input = DigestRequest(day: clip.day, clips: book.clips)
        book.recordSubmission(clip.day, body: try input.encodedBody(), now: sent, receipt: receipt)
        let data = try JSONEncoder().encode(book)
        let reopened = try JSONDecoder().decode(Archive.self, from: data)
        let saved = try XCTUnwrap(reopened.unconfirmedSummaries?[clip.day])
        XCTAssertTrue(saved.canRecover(input, mac: pair, provider: "api", now: sent))
        let marker = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        for value in [pair.token, pair.pin, pair.url, clip.text] { XCTAssertFalse(marker.contains(value)) }
        let backup = String(decoding: try JSONEncoder().encode(TextBackup(book, now: sent)), as: UTF8.self)
        XCTAssertFalse(backup.contains(receipt.id.uuidString))
        XCTAssertFalse(backup.contains("unconfirmedSummaries"))
    }

    func testRequireUnchangedTextAndAnUnexpiredSubmission() throws {
        let input = DigestRequest(day: clip.day, clips: [clip])
        let body = try input.encodedBody()
        let receipt = SummaryReceipt(mac: pair, provider: "codex")
        let saved = SubmittedSummary(body: body, now: sent, receipt: receipt)
        for delta: TimeInterval in [-1, 0, 3, 86_399, 86_400, 90_000] {
            XCTAssertEqual(saved.canRecover(input, mac: pair, provider: "codex", now: sent.addingTimeInterval(delta)),
                           delta >= 0 && delta < 86_400)
        }
        var row = clip
        row.text += "校对"
        let edited = DigestRequest(day: clip.day, clips: [row])
        XCTAssertFalse(saved.canRecover(edited, mac: pair, provider: "codex", now: sent))
        let legacy = SubmittedSummary(body: body, now: sent)
        XCTAssertFalse(legacy.canRecover(input, mac: pair, provider: "codex", now: sent))
        XCTAssertTrue(legacy.holds(input, now: sent))
    }

    func testReturnedJournalRequiresCorrectReceiptAndRequestFingerprint() throws {
        let input = DigestRequest(day: clip.day, clips: [clip])
        let body = try input.encodedBody()
        let receipt = SummaryReceipt(mac: pair, provider: "codex")
        let saved = SubmittedSummary(body: body, now: sent, receipt: receipt)
        let fingerprint = Data(SHA256.hash(data: body))
        func result(_ id: UUID, _ hash: Data, _ text: String) -> RecoveredSummary {
            let note = Digest.Note(title: "小组活动", body: "正文", sourceIDs: [clip.id, "other"])
            let task = Digest.Todo(title: "外部条目", due: nil, sourceIDs: ["other"])
            let value = Digest(journal: text, notes: [note], tasks: [task], plan: [])
            return RecoveredSummary(id: id, fingerprint: hash, digest: value)
        }
        XCTAssertNil(saved.checked(result(UUID(), fingerprint, "日志"), for: input))
        XCTAssertNil(saved.checked(result(receipt.id, Data(), "日志"), for: input))
        XCTAssertNil(saved.checked(result(receipt.id, fingerprint, " \n"), for: input))
        let match = result(receipt.id, fingerprint, "今天的日志")
        XCTAssertNil(saved.checked(match, for: DigestRequest(day: clip.day, clips: [])))
        let journal = try XCTUnwrap(saved.checked(match, for: input))
        XCTAssertEqual(journal.notes.first?.sourceIDs, [clip.id])
        XCTAssertTrue(journal.tasks.isEmpty)
    }

    func testLookupIsAnOptionalLiveCapability() throws {
        for (mode, flag, expected) in [("mock", "true", false), ("live", "true", true),
                                       ("live", "false", false), ("live", "1", false), ("live", "null", false)] {
            let data = Data(#"{"mode":"\#(mode)","summary":"codex","resultLookup":\#(flag)}"#.utf8)
            let status = try JSONDecoder().decode(ServiceHealth.self, from: data)
            XCTAssertEqual(status.resultLookup, expected)
        }
    }
}
