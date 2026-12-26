import XCTest
@testable import DayEchoCore

final class SetupStateTests: XCTestCase {
    func testNeverRequestsStartingWatchAppUntilItIsInstalled() {
        XCTAssertEqual(WatchConnection.active(paired: false, installed: true), .unpaired)
        XCTAssertEqual(WatchConnection.active(paired: false, installed: false), .unpaired)
        XCTAssertEqual(WatchConnection.active(paired: true, installed: false), .installing)
        XCTAssertEqual(WatchConnection.active(paired: true, installed: true), .installed)
        for state in [WatchConnection.unpaired, .installing, .failed, .unsupported, .storage, .starting, .switching] {
            XCTAssertFalse(state.hint.contains("开始记录"))
        }
        XCTAssertTrue(WatchConnection.installing.hint.contains("Watch App"))
        XCTAssertTrue(WatchConnection.storage.hint.contains("剩余空间"))
    }

    func testSetupDistinguishesStoredPairingFromLiveAccess() throws {
        let codex = try service("codex")
        XCTAssertEqual(state(codex, paired: false), .notPaired)
        XCTAssertEqual(state(nil, paired: false, checking: true), .verifying)
        XCTAssertEqual(state(nil, allowed: true), .offline)
        XCTAssertEqual(state(nil, checking: true), .verifying)
        XCTAssertEqual(state(try service("codex", mode: "mock")), .demo)
        XCTAssertEqual(state(try service("other")), .unknown)
        XCTAssertEqual(state(codex), .once)
        XCTAssertEqual(state(codex, allowed: true), .codex)
        XCTAssertEqual(state(codex, allowed: true, approved: "api"), .changed)
    }

    func testPaidAPIIsNeverPresentedAsOneTimeCodex() throws {
        let api = try service("api")
        XCTAssertEqual(state(api), .apiOff)
        XCTAssertEqual(state(api, allowed: true), .changed)
        XCTAssertEqual(state(api, allowed: true, approved: "api"), .apiOn)
        XCTAssertEqual(state(nil, allowed: true, approved: "api"), .offline)
    }

    private func service(_ provider: String, mode: String = "live") throws -> ServiceHealth {
        let data = try JSONSerialization.data(withJSONObject: ["summary": provider, "mode": mode])
        return try JSONDecoder().decode(ServiceHealth.self, from: data)
    }
    private func state(_ service: ServiceHealth?, paired: Bool = true, checking: Bool = false,
                       allowed: Bool = false, approved: String = "codex") -> JournalSetup {
        .init(connected: paired, checking: checking, health: service, allowed: allowed, approved: approved)
    }
}
