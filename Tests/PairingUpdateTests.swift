import XCTest
@testable import DayEchoCore

final class PairingUpdateTests: XCTestCase {
    private func example(ip: String = "192.168.1.33", port: Int = 8787, letter: String = "a",
                         key: String = "A") -> Pairing {
        Pairing(url: "https://\(ip):\(port)", token: String(repeating: "example-for-tests-0" + key, count: 2),
                pin: String(repeating: letter, count: 64))
    }
    private let live = ServiceHealth(mode: "live", summary: "codex", audioEnabled: false)

    func testPathChangeAndSuccessResetIdleBackoff() {
        var policy = MacProbeSchedule()
        let delays = (0..<8).map { _ in policy.next(after: .timer, online: false, denied: false) }
        XCTAssertEqual(delays, [4, 8, 16, 32, 64, 120, 120, 120])
        XCTAssertEqual(policy.next(after: .path, online: false, denied: false), 4)
        XCTAssertEqual(policy.next(after: .timer, online: true, denied: false), 120)
        XCTAssertEqual(policy.next(after: .timer, online: false, denied: false), 4)
    }

    func testQueueCanInterruptAnIdleWaitButNotOverridePermission() {
        var policy = MacProbeSchedule()
        XCTAssertEqual(policy.next(after: .path, online: false, denied: true), 120)
        XCTAssertEqual(MacProbeSchedule.step(remaining: 120, offline: false), 120)
        XCTAssertEqual(MacProbeSchedule.step(remaining: 120, offline: true), 20)
        XCTAssertEqual(MacProbeSchedule.step(remaining: 4, offline: true), 4)
        XCTAssertEqual(policy.next(after: .timer, online: false, denied: false), 4)
    }

    func testAcceptsOnlyAFullMatchOfCertificateTokenAndPort() {
        let old = example()
        for ip in ["192.168.23.5","10.0.4.2","172.31.8.9"] {
            let next = example(ip: ip, letter: "A")
            XCTAssertTrue(next.matchesService(old))
            XCTAssertTrue(PairingUpdate.refresh.accepts(next, replacing: old, health: live, text: true,
                                                       summary: "codex", audio: false))
        }
        let suffix = Pairing(url: old.url, token: old.token, pin: String(old.pin.dropLast()) + "b")
        let unpinned = Pairing(url: old.url, token: old.token, pin: "")
        for other in [suffix, unpinned, example(letter:"b"), example(key:"B"), example(port:8788),
                      example(ip:"example.org"), example(ip:"127.0.0.1"), example(ip:"192.168.01.4")] {
            XCTAssertFalse(other.matchesService(old))
            XCTAssertFalse(PairingUpdate.refresh.accepts(other, replacing: old, health: live, text: true,
                                                        summary: "codex", audio: false))
        }
        XCTAssertFalse(old.matchesService(nil))
        XCTAssertFalse(unpinned.matchesService(unpinned))
    }

    func testRefreshCannotChangeTheConsentedProviderOrEnableUnsupportedAudio() {
        let old = example()
        let new = example(ip: "10.1.0.3")
        let api = ServiceHealth(mode: "live", summary: "api", audioEnabled: true)
        let mock = ServiceHealth(mode: "mock", summary: "codex", audioEnabled: true)
        let legacy = ServiceHealth(mode: "live", summary: "codex", audioEnabled: nil)
        let unknown = ServiceHealth(mode: "live", summary: "tbd", audioEnabled: false)
        for status in [api, mock, unknown] {
            XCTAssertFalse(PairingUpdate.refresh.accepts(new, replacing: old, health: status,
                                                        text: true, summary: "codex", audio: false))
        }
        for status in [live, legacy] {
            XCTAssertFalse(PairingUpdate.refresh.accepts(new, replacing: old, health: status,
                                                        text: true, summary: "codex", audio: true))
        }
        XCTAssertFalse(PairingUpdate.refresh.accepts(new, replacing: old, health: unknown,
                                                    text: true, summary: "tbd", audio: false))
        XCTAssertTrue(PairingUpdate.refresh.accepts(new, replacing: old, health: api,
                                                   text: true, summary: "api", audio: true))
    }

    func testFirstAndReplacementCannotCrossDuringAnAsyncCheck() {
        let old = example()
        let new = example(letter: "b")
        XCTAssertFalse(PairingUpdate.first.accepts(new, replacing: old, health: live,
                                                  text: false, summary: "codex", audio: false))
        XCTAssertFalse(PairingUpdate.replace.accepts(new, replacing: nil, health: live,
                                                    text: false, summary: "codex", audio: false))
        XCTAssertTrue(PairingUpdate.replace.accepts(new, replacing: old, health: live,
                                                   text: true, summary: "codex", audio: false))
    }

    func testPermissionRetryIsSingleUseTimeLimitedAndCannotReplaceAnExistingPair() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let revision = UUID()
        var state = PairingReturn()
        XCTAssertNil(state.take(revision: revision, now: start))
        for action in [PairingUpdate.first, .refresh] {
            state.arm(action, revision: revision, now: start)
            XCTAssertEqual(state.take(revision: revision, now: start.addingTimeInterval(30)), action)
            XCTAssertNil(state.take(revision: revision, now: start.addingTimeInterval(31)))
        }
        state.arm(.replace, revision: revision, now: start)
        XCTAssertNil(state.take(revision: revision, now: start))
        state.arm(.refresh, revision: revision, now: start)
        XCTAssertNil(state.take(revision: UUID(), now: start))
        XCTAssertNil(state.take(revision: revision, now: start))
        for offset in [-1.0, 181.0] {
            state.arm(.first, revision: revision, now: start)
            XCTAssertNil(state.take(revision: revision, now: start.addingTimeInterval(offset)))
        }
        state.arm(.first, revision: revision, now: start)
        state.arm(nil, revision: revision, now: start)
        XCTAssertNil(state.take(revision: revision, now: start))
    }
}

extension PairingUpdateTests {
    func testForegroundFailureUsesANewDelayWithoutAnExtraRequest() {
        var schedule = MacProbeSchedule()
        for _ in 0..<8 { _ = schedule.next(after: .timer, online: false, denied: false) }
        XCTAssertEqual(schedule.next(after: .observedFailure, online: false, denied: false), 4)
        XCTAssertEqual(schedule.next(after: .timer, online: false, denied: false), 8)
        XCTAssertEqual(schedule.next(after: .observedFailure, online: false, denied: true), 120)
        XCTAssertEqual(schedule.next(after: .observedFailure, online: true, denied: false), 120)
    }

    func testVisibleTimeUsesTheSameStepAsTimerAndHandlesShortRemainders() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for delay in 1...120 {
            let retry = MacProbeSchedule.Retry(remaining: delay, now: now)
            XCTAssertEqual(retry.queued.timeIntervalSince(now), Double(min(20, delay)))
            XCTAssertEqual(retry.idle.timeIntervalSince(now), Double(delay))
        }
    }
}
