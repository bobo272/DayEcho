import XCTest
@testable import DayEchoCore

final class IncomingReceiptsTests: XCTestCase {
    private func files(_ count: Int) -> [URL] {
        (0..<count).map { _ in FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json") }
    }

    func testMultipleBatchesSendOnceAndIndependentScanCanResend() {
        let indexes = files(40)
        var calls = [String]()
        var removed = [URL]()
        for _ in 0..<2 {
            var scan = IncomingReceipts()
            for i in stride(from: 0, to: indexes.count, by: 16) {
                scan.confirm(["a": Array(indexes[i...].prefix(16))], send: {
                    calls.append($0)
                    return true
                }) { removed.append($0) }
            }
            XCTAssertEqual(removed, indexes)
            XCTAssertFalse(scan.review.needsAttention)
            removed.removeAll()
        }
        XCTAssertEqual(calls, ["a", "a"])
    }

    func testDoNotConfirmTruncatedAudioUntilMatchingCopyArrives() {
        let indexes = files(5)
        var scan = IncomingReceipts()
        var removed = Set<URL>()
        scan.hold(indexes[0], for: "a")
        scan.hold(indexes[1], for: "a")
        scan.hold(indexes[2], for: "b")
        scan.damagedIndex()
        scan.confirm([:], send: { _ in XCTFail(); return false }, remove: { _ in XCTFail() })
        XCTAssertEqual(scan.review, IncomingReview(unreadable: 1, incomplete: 2))
        scan.confirm(["a": [indexes[3]]], send: { $0 == "a" }) { removed.insert($0) }
        XCTAssertEqual(removed, [indexes[0], indexes[1], indexes[3]])
        XCTAssertEqual(scan.review, IncomingReview(unreadable: 1, incomplete: 1))
        scan.confirm(["b": [indexes[4]]], send: { $0 == "b" }) { removed.insert($0) }
        XCTAssertEqual(removed, Set(indexes))
        XCTAssertEqual(scan.review, IncomingReview(unreadable: 1))
    }

    func testOfflineSessionRetainsStagingAndCountsUnsentReceiptsByRecording() {
        let indexes = files(4)
        var scan = IncomingReceipts()
        scan.hold(indexes[0], for: "a")
        scan.confirm(["a": [indexes[1]]], send: { _ in false }, remove: { _ in XCTFail() })
        scan.confirm(["a": [indexes[2]], "b": [indexes[3]]], send: {
            XCTAssertEqual($0, "b")
            return false
        }, remove: { _ in XCTFail() })
        XCTAssertEqual(scan.review, IncomingReview(awaitingReceipt: 2))
        var retry = IncomingReceipts()
        var removed = Set<URL>()
        retry.confirm(["a": Array(indexes.prefix(3)), "b": [indexes[3]]], send: { _ in true }) {
            removed.insert($0)
        }
        XCTAssertEqual(removed, Set(indexes))
        XCTAssertFalse(retry.review.needsAttention)
    }

    func testCleanupFailurePreservesWarningAndDoesNotBlockOtherFiles() {
        let indexes = files(3)
        var scan = IncomingReceipts()
        var removed = Set<URL>()
        scan.confirm(["a": [indexes[0], indexes[1]], "b": [indexes[2]]], send: { _ in true }) {
            if $0 == indexes[0] { throw CocoaError(.fileWriteNoPermission) }
            removed.insert($0)
        }
        XCTAssertEqual(removed, Set(indexes.dropFirst()))
        XCTAssertTrue(scan.review.needsAttention)
        XCTAssertTrue(scan.review.storageIssue)
    }
}
