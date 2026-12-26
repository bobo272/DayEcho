#if !os(watchOS)
import Foundation

extension ServiceHealth {
    var textProvider: String? {
        guard mode == "live", ["codex", "api"].contains(summary) else { return nil }
        return summary
    }

    var summaryLabel: String {
        if mode == "mock" { return "演示服务" }
        switch textProvider {
        case "codex": return "Codex 订阅"
        case "api": return "按量付费 API"
        default: return "暂不支持"
        }
    }
}

/// Lives only while the confirmation is open. Never creates a persistent grant or a queued request.
@MainActor
final class OneTimeSummary {
    let input: DigestRequest
    private let route: UUID
    private let consent: UUID
    private var used = false

    static func supports(_ status: ServiceHealth?) -> Bool {
        status?.textProvider == "codex"
    }

    init?(_ input: DigestRequest, route: UUID, consent: UUID, health: ServiceHealth?) {
        guard !input.clips.isEmpty, Self.supports(health) else { return nil }
        self.input = input
        self.route = route
        self.consent = consent
    }

    func claim(day: String, route: UUID, consent: UUID, health: ServiceHealth?) -> Bool {
        defer { used = true }
        return !used && input.date == day && self.route == route &&
            self.consent == consent && Self.supports(health)
    }
}
#endif
