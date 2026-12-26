import XCTest
@testable import DayEchoCore

final class SummaryBudgetTests: XCTestCase {
    private func health(_ extra: String = "", mode: String = "live") throws -> ServiceHealth {
        let body = #"{"mode":"\#(mode)","summary":"codex","audioEnabled":false\#(extra)}"#
        return try JSONDecoder().decode(ServiceHealth.self, from: Data(body.utf8))
    }
    func testMissingAndInvalidReadingsDoNotBlockPairing() throws {
        for extra in ["", #","digestBudget":null"#, #","digestBudget":"not a count""#,
                      #","digestBudget":{"day":"2026-02-29","used":1,"limit":3}"#,
                      #","digestBudget":{"day":"2026-12-31","used":-1,"limit":3}"#,
                      #","digestBudget":{"day":"2026-12-31","used":0,"limit":101}"#] {
            let h = try health(extra)
            XCTAssertEqual(h.summary, "codex")
            XCTAssertEqual(h.audioEnabled, false)
            XCTAssertNil(h.digestBudget)
            XCTAssertFalse(h.acceptsContinue)
        }
        XCTAssertTrue(try health(#","acceptsContinue":true"#).acceptsContinue)
        XCTAssertFalse(try health(#","acceptsContinue":"true""#).acceptsContinue)
        XCTAssertThrowsError(try JSONDecoder().decode(ServiceHealth.self, from: Data("{}".utf8)))
    }

    func testExhaustedIncludesLoweredOrZeroLimit() throws {
        let value = #","digestBudget":{"day":"2026-12-31","used":7,"limit":24}"#
        XCTAssertEqual(try health(value).digestBudget?.remaining, 17)
        XCTAssertNil(try health(value, mode: "mock").digestBudget)
        for cap in [0, 1, 7] {
            let item = try XCTUnwrap(health(value.replacingOccurrences(of: "24", with: String(cap))).digestBudget)
            XCTAssertEqual(item.remaining, 0)
            XCTAssertTrue(item.availability.contains("缓存"))
        }
    }

    private func note(_ text: String) -> Clip {
        Clip(id: "n", start: Clock.parse("2026-12-26 16:00")!, duration: 0, origin: "手记", hasAudio: false, text: text)
    }
    private func request(_ text: String) -> DigestRequest {
        let clip = note(text)
        return DigestRequest(day: clip.day, clips: [clip])
    }
    func testExactRequestSizeAndApproval() throws {
        let room = 3_000_000 - (try request("x").encodedBody().count - 1)
        let text = String(repeating: "课", count: room / 3) + String(repeating: "x", count: room % 3)
        let full = request(text)
        XCTAssertEqual(try full.encodedBody().count, 3_000_000)
        XCTAssertNotNil(QueuedSummary(full, consent: UUID()))
        let over = request(text + "x")
        XCTAssertThrowsError(try over.encodedBody()) { XCTAssertEqual($0 as? DigestRequest.TooLarge, .bytes) }
        XCTAssertNil(QueuedSummary(over, consent: UUID()))
    }
    func testEscapedJSONAndExcludedRecords() throws {
        var clip = note(String(repeating: "\"", count: 1_500_000))
        XCTAssertThrowsError(try DigestRequest(day: clip.day, clips: [clip]).encodedBody())
        clip.excludedFromSummary = true
        var keep = note("保留")
        keep.id = "m"
        let input = DigestRequest(day: keep.day, clips: [clip, keep])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try input.encodedBody(), try encoder.encode(input))
        XCTAssertEqual(input.clips.count, 1)
    }
    func testCountLimitBeforeEncoding() throws {
        let clip = note("x")
        let rows = (0...5000).map { id in var x = clip; x.id = String(id); return x }
        XCTAssertNoThrow(try DigestRequest(day: clip.day, clips: Array(rows.dropLast())).encodedBody())
        XCTAssertThrowsError(try DigestRequest(day: clip.day, clips: rows).encodedBody()) {
            XCTAssertEqual($0 as? DigestRequest.TooLarge, .count)
        }
    }
    func testAttemptRestartAndMidnight() throws {
        let source = "2026-12-24"
        let now = Clock.parse("2026-12-26 23:59")!
        let later = Clock.parse("2026-12-27 00:01")!
        var record = note("课")
        record.id = UUID().uuidString
        var archive = Archive(clips: [record])
        XCTAssertFalse(archive.attemptedToday(source, now: now))
        archive.markAutomaticAttempt(source, now: now)
        archive = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(archive))
        XCTAssertTrue(archive.attemptedToday(source, now: now))
        XCTAssertFalse(archive.attemptedToday("2026-12-25", now: now))
        XCTAssertFalse(archive.attemptedToday(source, now: later))
        archive.markAutomaticAttempt("2026-12-25", now: later)
        XCTAssertEqual(archive.automaticAttempts, ["2026-12-25": "2026-12-27"])
        let backup = try JSONEncoder().encode(TextBackup(archive, now: later))
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains("automaticAttempts"))
    }

    func testClipPreviewPreservesFullText() throws {
        let body = String(repeating: "天", count: 5000) + "白矮星"
        let record = note(body)
        XCTAssertLessThan(record.preview().count, 120)
        XCTAssertTrue(record.preview(matching: "16:00 白矮星").contains("白矮星"))
        XCTAssertEqual(record.input.text, body)
        XCTAssertTrue(request(body).plainText.contains(body))
        XCTAssertFalse(note("\n\t　 ").ready)
        XCTAssertTrue(note("  🪐").ready)
    }
}
