import CryptoKit
import Foundation

/// Approval for one specific set of lines. No extra copy of the transcript is stored.
struct QueuedSummary: Codable, Identifiable, Equatable {
    let id: UUID
    let created: Date
    let count: Int
    private let consent: UUID
    private let fingerprint: Data
    var expires: Date { created.addingTimeInterval(24 * 3600) }

    init?(_ request: DigestRequest, consent: UUID, now: Date = .now) {
        guard !request.clips.isEmpty, let value = Self.fingerprint(request) else { return nil }
        id = UUID()
        created = now
        count = request.clips.count
        self.consent = consent
        fingerprint = value
    }

    func allows(_ request: DigestRequest, consent: UUID?, now: Date = .now) -> Bool {
        self.consent == consent && created <= now && now < expires &&
        count == request.clips.count && fingerprint == Self.fingerprint(request)
    }

    private static func fingerprint(_ request: DigestRequest) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(request) else { return nil }
        return Data(SHA256.hash(data: data))
    }
}

extension Archive {
    mutating func pruneSummaries(consent: UUID?, now: Date = .now) {
        guard let queuedSummaries else { return }
        let valid = queuedSummaries.filter { day, item in
            consent != nil && item.allows(DigestRequest(day: day, clips: clips), consent: consent, now: now)
        }
        self.queuedSummaries = valid.isEmpty ? nil : valid
    }

    @discardableResult
    mutating func removeSummary(for day: String, id: UUID) -> Bool {
        guard queuedSummaries?[day]?.id == id else { return false }
        queuedSummaries?[day] = nil
        if queuedSummaries?.isEmpty == true { queuedSummaries = nil }
        return true
    }
}
