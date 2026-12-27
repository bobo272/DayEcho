import XCTest
@testable import DayEchoCore

final class RecordingPreparationTests: XCTestCase {
    @MainActor
    func testNormalChecksCompleteOnceAndDenialSkipsDisk() async {
        for granted in [false, true] {
            for full in [false, true] {
                var diskReads = 0
                var results = [RecordingPreparation]()
                let task = RecordingPreparation.check(permission: { granted }, lowSpace: {
                    diskReads += 1
                    return full
                }) { results.append($0) }
                await task.value
                XCTAssertEqual(diskReads, granted ? 1 : 0)
                XCTAssertEqual(results, [!granted ? .denied : (full ? .lowSpace : .ready)])
            }
        }
    }

    @MainActor
    func testCancelledBeforePermissionDoesNothing() async {
        let task = RecordingPreparation.check(permission: {
            XCTFail("Do not prompt after cancellation")
            return true
        }, lowSpace: {
            XCTFail("Do not query space after cancellation")
            return false
        }) { _ in XCTFail("Unexpected result") }
        task.cancel()
        await task.value
    }

    @MainActor
    func testLatePermissionCannotStartOrReportDenial() async {
        for answer in [false, true] {
            let task = RecordingPreparation.check(permission: {
                withUnsafeCurrentTask { $0?.cancel() }
                await Task.yield()
                return answer
            }, lowSpace: {
                XCTFail("Cancelled permission cannot trigger a disk check")
                return false
            }) { _ in XCTFail("Unexpected result") }
            await task.value
        }
    }

    @MainActor
    func testLateDiskCheckCannotOverwriteAnotherStart() async {
        for full in [false, true] {
            var replies = [String]()
            let reached = expectation(description: "Checking free space")
            var resume: CheckedContinuation<Bool, Never>?
            let old = RecordingPreparation.check(permission: { true }, lowSpace: {
                await withCheckedContinuation {
                    resume = $0
                    reached.fulfill()
                }
            }) { _ in replies.append("old") }
            await fulfillment(of: [reached], timeout: 5)
            guard let resume else {
                old.cancel()
                return XCTFail("Space check did not start")
            }
            old.cancel()
            let new = RecordingPreparation.check(permission: { true }, lowSpace: { false }) {
                if $0 == .ready { replies.append("new") }
            }
            await new.value
            resume.resume(returning: full)
            await old.value
            XCTAssertEqual(replies, ["new"])
        }
    }
}
