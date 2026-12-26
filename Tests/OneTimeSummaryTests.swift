import XCTest
@testable import DayEchoCore

final class OneTimeSummaryTests: XCTestCase {
    private let live = ServiceHealth(mode: "live", summary: "codex", audioEnabled: false)
    private let route = UUID(), consent = UUID()
    private var input: DigestRequest {
        let note = Clip(id: "note", start: Clock.parse("2026-12-24 09:00")!, duration: 0,
                        origin: "手记", hasAudio: false, text: "观察记录")
        var omitted = note
        omitted.id = "omitted"
        omitted.excludedFromSummary = true
        return DigestRequest(day: note.day, clips: [note, omitted])
    }

    func testOneConfirmationCannotBeReused() async throws {
        try await MainActor.run {
            let request = try XCTUnwrap(OneTimeSummary(input, route: route, consent: consent, health: live))
            XCTAssertEqual(request.input.clips.map(\.id), ["note"])
            XCTAssertTrue(request.claim(day: input.date, route: route, consent: consent, health: live))
            XCTAssertFalse(request.claim(day: input.date, route: route, consent: consent, health: live))
        }
    }

    func testRejectsOldDateMacOrConsentEvenIfRestoredLater() async throws {
        try await MainActor.run {
            for args in [("2026-12-25",route,consent), (input.date,UUID(),consent), (input.date,route,UUID())] {
                let request = try XCTUnwrap(OneTimeSummary(input, route: route, consent: consent, health: live))
                XCTAssertFalse(request.claim(day: args.0, route: args.1, consent: args.2, health: live))
                XCTAssertFalse(request.claim(day: input.date, route: route, consent: consent, health: live))
            }
        }
    }

    func testOnlySupportedServicesCanOfferTextAuthorization() {
        XCTAssertEqual(live.summaryLabel, "Codex 订阅")
        let api = ServiceHealth(mode: "live", summary: "api", audioEnabled: nil)
        XCTAssertEqual(api.summaryLabel, "按量付费 API")
        XCTAssertEqual(api.textProvider, "api")
        let mock = ServiceHealth(mode: "mock", summary: "api", audioEnabled: nil)
        XCTAssertEqual(mock.summaryLabel, "演示服务")
        XCTAssertNil(mock.textProvider)
        for pair in [("live", "other"), ("unknown", "codex"), ("live", ""), ("live", "API")] {
            let status = ServiceHealth(mode: pair.0, summary: pair.1, audioEnabled: nil)
            XCTAssertNil(status.textProvider)
            XCTAssertEqual(status.summaryLabel, "暂不支持")
        }
    }

    func testOnlyLiveCodexAndNonemptyInput() async throws {
        try await MainActor.run {
            let empty = DigestRequest(day: input.date, clips: [])
            XCTAssertNil(OneTimeSummary(empty, route: route, consent: consent, health: live))
            let unsupported: [ServiceHealth?] = [nil, .init(mode: "live", summary: "api", audioEnabled: true),
                .init(mode: "mock", summary: "codex", audioEnabled: false),
                .init(mode: "live", summary: "unknown", audioEnabled: nil)]
            for health in unsupported {
                XCTAssertNil(OneTimeSummary(input, route: route, consent: consent, health: health))
                let request = try XCTUnwrap(OneTimeSummary(input, route: route, consent: consent, health: live))
                XCTAssertFalse(request.claim(day: input.date, route: route, consent: consent, health: health))
            }
        }
    }
}
