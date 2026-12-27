import XCTest
@testable import DayEchoCore

final class WatchDeliveryTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let ids = (0..<24).map { _ in UUID() }

    func testSystemQueueMayDisappearBeforeBatchCallbacks() {
        var queue = WatchDelivery(limit: 4)
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), Array(ids.prefix(4)))
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), [])
        for i in 0..<4 {
            queue.finished(ids[i], failed: true, now: start)
            XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), [ids[i + 4]])
        }
        XCTAssertTrue(queue.hasFailure)
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), [])
    }

    func testBackoffIsBoundedAndASuccessResetsIt() {
        var queue = WatchDelivery(limit: 8)
        let id = ids[0]
        var now = start
        for seconds: TimeInterval in [120, 240, 480, 960, 1800, 1800] {
            XCTAssertEqual(queue.reserve([id, id], outstanding: [], now: now), [id])
            queue.finished(id, failed: true, now: now)
            now.addTimeInterval(seconds)
            let before = now.addingTimeInterval(-1)
            XCTAssertEqual(queue.next(after: before), now)
            XCTAssertEqual(queue.reserve([id], outstanding: [], now: before), [])
        }
        XCTAssertEqual(queue.reserve([id], outstanding: [], now: now), [id])
        queue.finished(id, failed: false, now: now)
        XCTAssertFalse(queue.hasFailure)
        XCTAssertEqual(queue.next(after: now), now.addingTimeInterval(900))
        XCTAssertEqual(queue.reserve([id], outstanding: [], now: now.addingTimeInterval(899)), [])
        now.addTimeInterval(900)
        XCTAssertEqual(queue.reserve([id], outstanding: [], now: now), [id])
        queue.finished(id, failed: true, now: now)
        XCTAssertEqual(queue.next(after: now), now.addingTimeInterval(120))
        queue.forget(id)
        XCTAssertNil(queue.next(after: now))
        XCTAssertFalse(queue.hasFailure)
    }

    func testRelaunchRespectsSystemQueueAndRecoversFromAMissingCallback() {
        var queue = WatchDelivery(limit: 8)
        let existing = Set(ids.prefix(8))
        XCTAssertEqual(queue.reserve(ids, outstanding: existing, now: start), [])
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), [])
        let later = start.addingTimeInterval(901)
        XCTAssertEqual(queue.reserve(ids, outstanding: existing, now: later), [])
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: later), Array(ids.prefix(8)))
        queue.retain([])
        XCTAssertNil(queue.next(after: later))
    }

    func testBrokenTransportPausesAfterTwoFailedBatches() {
        var queue = WatchDelivery(limit: 4)
        for i in 0..<2 {
            let reserved = queue.reserve(ids, outstanding: [], now: start)
            XCTAssertEqual(reserved, Array(ids.dropFirst(i * 4).prefix(4)))
            for id in reserved { queue.finished(id, failed: true, now: start) }
        }
        for i in 0..<120 {
            let now = start.addingTimeInterval(Double(i))
            XCTAssertEqual(queue.reserve(ids, outstanding: [], now: now), [])
        }
        let later = start.addingTimeInterval(120)
        XCTAssertEqual(queue.next(after: start), later)
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: later), Array(ids.prefix(4)))
    }

    func testBackwardsClockCorrectionCannotBlockTransfersForHours() {
        var queue = WatchDelivery(limit: 4)
        let future = start.addingTimeInterval(86_400)
        for id in ids.prefix(8) { queue.finished(id, failed: true, now: future) }
        XCTAssertEqual(queue.reserve(ids, outstanding: Set([ids[0]]), now: start), Array(ids[1...3]))
    }

    func testEarlyReceiptDoesNotReserveAStaleSlot() {
        var queue = WatchDelivery(limit: 2)
        let active = Set(ids.prefix(2))
        XCTAssertEqual(queue.reserve(ids, outstanding: [], now: start), Array(ids.prefix(2)))
        queue.forget(ids[0])
        let remaining = Array(ids.dropFirst())
        XCTAssertEqual(queue.reserve(remaining, outstanding: active, now: start), [])
        XCTAssertEqual(queue.reserve(remaining, outstanding: [ids[1]], now: start), [ids[2]])
        queue.forget(ids[1])
        queue.forget(ids[2])
        XCTAssertNil(queue.next(after: start))
    }

    func testLateReceiptsCancelTheLastDelayIncludingBatchPause() {
        var queue = WatchDelivery(limit: 4)
        for id in ids.prefix(8) { queue.finished(id, failed: true, now: start) }
        XCTAssertTrue(queue.hasFailure)
        for id in ids.prefix(8) { queue.forget(id) }
        XCTAssertFalse(queue.hasFailure)
        XCTAssertNil(queue.next(after: start))
        XCTAssertEqual(queue.reserve([ids[9]], outstanding: [], now: start), [ids[9]])
    }

    func testIncrementalFailureCallbacksCannotStartAThirdBatch() {
        for limit in [4, 8] {
            var queue = WatchDelivery(limit: limit)
            var sent = queue.reserve(ids, outstanding: [], now: start)
            for i in 0..<(limit * 2) {
                XCTAssertGreaterThan(sent.count, i)
                guard sent.count > i else { return }
                queue.finished(sent[i], failed: true, now: start)
                sent += queue.reserve(ids, outstanding: [], now: start)
            }
            XCTAssertEqual(sent, Array(ids.prefix(2 * limit)))
            XCTAssertEqual(queue.next(after: start), start.addingTimeInterval(120))
        }
    }

    func testOutboxReflectsEditsAndLateRecoveryWithoutDuplicates() {
        var box = RecordingOutbox<Date>(start: { $0 })
        XCTAssertTrue(box.oldestFirst().isEmpty)
        for i in [3, 4, 2, 1, 0] { box[ids[i]] = start.addingTimeInterval(Double(i)) }
        XCTAssertEqual(box.oldestFirst(), Array(ids.prefix(5)))
        box[ids[4]] = start.addingTimeInterval(-1)
        box[ids[1]] = start.addingTimeInterval(1)
        XCTAssertEqual(box.oldestFirst(), [ids[4], ids[0], ids[1], ids[2], ids[3]])
        for i in [4, 1, 3, 4, 9] { box[ids[i]] = nil }
        XCTAssertEqual(box.oldestFirst(), [ids[0], ids[2]])
        XCTAssertEqual(box.count, 2)
        XCTAssertNil(box[ids[1]])
        XCTAssertEqual(box[ids[0]], start)
    }

    func testEqualCaptureTimesHaveTheSameOrderAfterRestart() {
        var box = RecordingOutbox<Date>(start: { $0 })
        for id in ids {
            box[id] = start
            _ = box.oldestFirst()
        }
        XCTAssertEqual(box.oldestFirst(), ids.sorted { $0.uuidString < $1.uuidString })
    }

    func testWaitingAndAcknowledgingDoNotResortTheDay() {
        var reads = 0
        var box = RecordingOutbox<Date>(start: { reads += 1; return $0 })
        let day = (0..<1_153).map { _ in UUID() }
        for i in day.indices.reversed() { box[day[i]] = start.addingTimeInterval(Double(i)) }
        var queue = WatchDelivery(limit: 8)
        XCTAssertEqual(reads, 0)
        var sent = queue.reserve(box.oldestFirst(), outstanding: [], now: start)
        let sortCost = reads
        XCTAssertGreaterThan(sortCost, 0)
        for id in day {
            XCTAssertTrue(queue.reserve(box.oldestFirst(), outstanding: [], now: start).isEmpty)
            box[id] = nil
            queue.forget(id)
            sent += queue.reserve(box.oldestFirst(), outstanding: [], now: start)
        }
        XCTAssertEqual(sent, day)
        XCTAssertEqual(reads, sortCost)
        XCTAssertTrue(box.isEmpty)
        XCTAssertTrue(box.oldestFirst().isEmpty)
    }

    func testOutboxMatchesReferenceAcrossMixedUpdates() {
        var box = RecordingOutbox<Date>(start: { $0 })
        var expected = [UUID: Date]()
        for n in 0..<360 {
            let id = ids[(n * 5 + n / 7) % ids.count]
            let time = n % 4 == 1 ? nil : start.addingTimeInterval(TimeInterval((n * 13) % 9))
            box[id] = time
            expected[id] = time
            let sorted = expected.sorted {
                $0.value == $1.value ? $0.key.uuidString < $1.key.uuidString : $0.value < $1.value
            }
            XCTAssertEqual(box.oldestFirst(), sorted.map(\.key))
        }
    }
}
