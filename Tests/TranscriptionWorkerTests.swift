import XCTest
@testable import DayEchoCore

final class TranscriptionWorkerTests: XCTestCase {
    @MainActor
    func testBatchedArrivalsDoNotStartAnotherLoop() async {
        let worker = TranscriptionWorker()
        var runs = 0
        worker.enqueue {
            runs += 1
            for _ in 0..<100 { worker.enqueue { runs += 1 } }
            await Task.yield()
        }
        for _ in 0..<100 { worker.enqueue { runs += 1 } }
        await worker.waitUntilIdle()
        XCTAssertEqual(runs, 1)
    }

    @MainActor
    func testReturningToForegroundWaitsForCancelledRecognitionToFinish() async {
        let worker = TranscriptionWorker()
        var events = [String]()
        worker.enqueue {
            events.append("first")
            worker.cancel()
            for _ in 0..<12 { worker.enqueue { events.append("resume") } }
            await Task.yield()
            XCTAssertTrue(Task.isCancelled)
            events.append("cleanup")
        }
        await worker.waitUntilIdle()
        XCTAssertEqual(events, ["first", "cleanup", "resume"])
    }

    @MainActor
    func testAnotherCancellationRetractsTheRestart() async {
        let worker = TranscriptionWorker()
        var ran = false
        worker.enqueue {
            worker.cancel()
            worker.enqueue { ran = true }
            worker.cancel()
        }
        await worker.waitUntilIdle()
        XCTAssertFalse(ran)
        worker.enqueue { ran = true }
        await worker.waitUntilIdle()
        XCTAssertTrue(ran)
    }

    @MainActor
    func testCancellationBeforeFirstTurnCanBeResumed() async {
        let worker = TranscriptionWorker()
        var runs = [Int]()
        worker.enqueue { runs.append(1) }
        worker.cancel()
        worker.enqueue { runs.append(2) }
        await worker.waitUntilIdle()
        XCTAssertEqual(runs, [2])
    }
}
