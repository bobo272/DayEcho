import XCTest
@testable import DayEchoCore

final class WatchStatusTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func sample(_ offset: Int = 0, _ mode: WatchStatus.Mode = .speech, pending: Int = 2) -> WatchStatus {
        WatchStatus(date: now.addingTimeInterval(TimeInterval(offset)), mode: mode,
                    elapsed: mode == .idle ? 0 : 100, saved: mode == .idle ? 0 : 23, pending: pending)
    }

    func testOnlyCoarseStatusDataCrossesTheSession() throws {
        let update = sample()
        let data = try JSONEncoder().encode(update)
        XCTAssertEqual(WatchStatus.read(data, now: now), update)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(Set(fields.keys), ["date","mode","elapsed","saved","pending"])
        XCTAssertNil(WatchStatus.read(nil, now: now))
        XCTAssertNil(WatchStatus.read(Data(repeating: 0, count: 513), now: now))
        XCTAssertNil(WatchStatus.read(Data("{}".utf8), now: now))
    }

    func testRejectsStaleOutOfOrderAndInvalidStatus() {
        XCTAssertTrue(sample().supersedes(nil, now: now))
        XCTAssertFalse(sample(-1).supersedes(sample(), now: now))
        XCTAssertFalse(sample().supersedes(sample(), now: now))
        XCTAssertFalse(sample(-86401).valid(now: now))
        XCTAssertFalse(sample(121).valid(now: now))
        XCTAssertFalse(sample(0, pending:-1).valid(now:now))
        XCTAssertFalse(WatchStatus(date: now,mode:.continuous,elapsed:1,saved:2,pending:0).valid(now:now))
        XCTAssertFalse(WatchStatus(date: now,mode:.idle,elapsed:1,saved:0,pending:0).valid(now:now))
        XCTAssertTrue(sample().supersedes(sample(3600), now: now))
    }

    func testNoExtraTimersOrUpdatesForEveryAudioClip() {
        let start = sample(0,.speech,pending:0)
        XCTAssertTrue(start.shouldPublish(after: nil))
        XCTAssertFalse(sample(1,pending:999).shouldPublish(after:start))
        XCTAssertFalse(sample(599,pending:3).shouldPublish(after:start))
        XCTAssertTrue(sample(600).shouldPublish(after:start))
        XCTAssertTrue(sample(1,.continuous).shouldPublish(after:start))
        let stopped = sample(1,.idle,pending:10)
        XCTAssertTrue(stopped.shouldPublish(after:start))
        XCTAssertFalse(sample(2,.idle,pending:2).shouldPublish(after:stopped))
        XCTAssertTrue(sample(61,.idle,pending:1).shouldPublish(after:stopped))
        XCTAssertTrue(sample(2,.idle,pending:0).shouldPublish(after:stopped))
        XCTAssertFalse(sample(10,.idle,pending:10).shouldPublish(after:stopped))
    }

    func testRateLimitWhileConnectionRejectsStatus() {
        let last = sample()
        XCTAssertFalse(sample(59).shouldPublish(after: nil, failed: last))
        XCTAssertTrue(sample(60).shouldPublish(after: nil, failed: last))
        let stop = sample(1, .idle, pending: 3)
        XCTAssertTrue(stop.shouldPublish(after: last, failed: last))
        XCTAssertFalse(sample(3, .idle, pending: 2).shouldPublish(after: nil, failed: stop))
        XCTAssertTrue(sample(4, .idle, pending: 0).shouldPublish(after: nil, failed: stop))
        XCTAssertTrue(sample(8).shouldPublish(after: nil, failed: stop))
    }

    func testAllDayBoundWithFrequentReceipts() {
        var latest: WatchStatus?
        var count = 0
        for second in stride(from: 0, to: 86_400, by: 3) {
            let item = sample(second, pending:second % 16)
            if item.shouldPublish(after:latest) {latest = item; count += 1}
        }
        XCTAssertEqual(count,144)
        XCTAssertTrue(sample(86_400,.idle).shouldPublish(after:latest))
    }

    func testOptionalUnreadableCountPreservesEarlierReportsAndPrivacy() throws {
        let legacy = sample(0, .idle, pending: 0)
        let data = try JSONEncoder().encode(legacy)
        XCTAssertEqual(WatchStatus.read(data, now: now)?.unreadableCount, 0)
        var item = legacy
        item.unreadable = 2
        let updated = try JSONEncoder().encode(item)
        XCTAssertEqual(WatchStatus.read(updated, now: now)?.unreadableCount, 2)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: updated) as? [String:Any])
        XCTAssertEqual(Set(fields.keys), ["date","mode","elapsed","saved","pending","unreadable"])
        for count in [-1, 1_000_001] {
            item.unreadable = count
            XCTAssertNil(WatchStatus.read(try JSONEncoder().encode(item), now: now))
        }
    }

    func testReviewOnsetAndResolutionBypassThrottlingWithoutPerFileUpdates() {
        for mode in [WatchStatus.Mode.speech, .idle] {
            let start = sample(0, mode, pending: 0)
            var issue = sample(1, mode, pending: 0)
            issue.unreadable = 3
            var fewer = sample(2, mode, pending: 0)
            fewer.unreadable = 2
            let clear = sample(3, mode, pending: 0)
            XCTAssertTrue(issue.shouldPublish(after: start))
            XCTAssertFalse(fewer.shouldPublish(after: issue))
            XCTAssertFalse(fewer.shouldPublish(after: start, failed: issue))
            XCTAssertTrue(clear.shouldPublish(after: issue))
            XCTAssertTrue(clear.shouldPublish(after: nil, failed: fewer))
            XCTAssertFalse(sample(5, mode, pending: 0).shouldPublish(after: clear))
        }
    }
}
