import CryptoKit
import Foundation

/// Calls recorded by this Mac. This counter knows nothing about the provider's subscription.
struct SummaryBudget: Decodable, Equatable {
    let day: String
    let used, limit: Int

    var remaining: Int { max(0, limit - used) }
    var valid: Bool {
        (0...100).contains(limit) && (0...100).contains(used) && Clock.interval(day) != nil
    }
    var availability: String {
        if limit == 0 { return "Mac 已暂停新调用。相同内容仍可尝试读取缓存。" }
        if remaining == 0 { return "Mac 今日调用次数已用完。相同内容仍可尝试读取缓存。" }
        return "Mac 今日还可调用 \(remaining) 次。长内容会分组，可能需要多次调用。"
    }
}

struct ServiceHealth: Decodable {
    let mode, summary: String
    let audioEnabled: Bool?
    var digestBudget: SummaryBudget? = nil
    var acceptsContinue = false
    var resultLookup = false
    var questions = false
    var localWhisper = false
}

extension ServiceHealth {
    // An older server or a missing reading must never prevent pairing.
    init(from decoder: Decoder) throws {
        enum Key: CodingKey { case mode, summary, audioEnabled, digestBudget, acceptsContinue, resultLookup, questions, localWhisper }
        let values = try decoder.container(keyedBy: Key.self)
        mode = try values.decode(String.self, forKey: .mode)
        summary = try values.decode(String.self, forKey: .summary)
        audioEnabled = try values.decodeIfPresent(Bool.self, forKey: .audioEnabled)
        acceptsContinue = (try? values.decode(Bool.self, forKey: .acceptsContinue)) == true
        resultLookup = mode == "live" && (try? values.decode(Bool.self, forKey: .resultLookup)) == true
        questions = mode == "live" && summary == "codex" && (try? values.decode(Bool.self, forKey: .questions)) == true
        localWhisper = mode == "live" && summary == "codex" && audioEnabled == false && acceptsContinue &&
            (try? values.decode(String.self, forKey: .localWhisper)) == "small-v1"
        if mode == "live", let item = try? values.decode(SummaryBudget.self, forKey: .digestBudget), item.valid {
            digestBudget = item
        }
    }
}

extension DigestRequest {
    enum TooLarge: LocalizedError {
        case count, bytes
        var errorDescription: String? {
            switch self {
            case .count: "选中了超过 5,000 条记录。请在「整理范围」减少条数后再试。"
            case .bytes: "选中的文字和附带信息超过 3 MB。请在「整理范围」减少内容后再试。"
            }
        }
    }

    // Also used for offline approval. The exact UTF-8 JSON size includes escaped characters.
    func encodedBody() throws -> Data {
        guard clips.count <= 5_000 else { throw TooLarge.count }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 3_000_000 else { throw TooLarge.bytes }
        return data
    }
}

/// Allow an address change, but never send the lookup ID to a different pairing or provider.
struct SummaryReceipt: Codable, Equatable {
    let id: UUID
    private let binding: Data

    init(mac: Pairing, provider: String) {
        id = UUID()
        binding = Data(HMAC<SHA256>.authenticationCode(for: Self.input(id, mac, provider),
                                                        using: SymmetricKey(data: Data(mac.token.utf8))))
    }

    private static func input(_ id: UUID, _ mac: Pairing, _ provider: String) -> Data {
        Data("DayEcho journal result \(id.uuidString) \(mac.pin.lowercased()) \(provider)".utf8)
    }

    func accepts(mac: Pairing, provider: String) -> Bool {
        mac.valid && HMAC<SHA256>.isValidAuthenticationCode(binding, authenticating: Self.input(id, mac, provider),
                                                            using: SymmetricKey(data: Data(mac.token.utf8)))
    }
}

struct RecoveredSummary: Decodable {
    let id: UUID
    let fingerprint: Data
    let digest: Digest
}

/// Retain a timestamp and a hash of the submitted JSON, never a copy of its text.
struct SubmittedSummary: Codable, Equatable {
    let sent: Date
    private let fingerprint: Data
    let receipt: SummaryReceipt?
    var resumeAfter: Date { sent.addingTimeInterval(24 * 3600) }

    init(body: Data, now: Date = .now, receipt: SummaryReceipt? = nil) {
        sent = now
        self.receipt = receipt
        fingerprint = Data(SHA256.hash(data: body))
    }

    func matches(_ request: DigestRequest) -> Bool? {
        guard let body = try? request.encodedBody() else { return nil }
        return fingerprint == Data(SHA256.hash(data: body))
    }

    func canRecover(_ request: DigestRequest, mac: Pairing, provider: String, now: Date = .now) -> Bool {
        sent <= now && now < resumeAfter && receipt?.accepts(mac: mac, provider: provider) == true &&
        matches(request) == true
    }

    func checked(_ response: RecoveredSummary, for request: DigestRequest) -> Digest? {
        guard response.id == receipt?.id, response.fingerprint == fingerprint, matches(request) == true else {
            return nil
        }
        return response.digest.validated(against: request)
    }

    /// Crossing midnight must not repeat a POST. An unchanged request always needs review.
    func holds(_ request: DigestRequest, now: Date = .now) -> Bool {
        now < resumeAfter || matches(request) != false
    }
}

enum SummaryTrigger: Equatable { case manual, automatic, queued(UUID) }

/// Keep only the markers across a POST. The archive may change while the request is in flight.
struct SummarySubmission {
    fileprivate let day: String
    fileprivate let marker, previous: SubmittedSummary?
}

extension Archive {
    /// Call after preflight. An invalid queue entry or failed save must prevent the POST.
    func prepareSubmission(_ input: DigestRequest, body: Data, trigger: SummaryTrigger, autoJournal: Bool,
                           queueConsent: UUID?, receipt: SummaryReceipt?, now: Date = .now,
                           persist: (Archive) throws -> Void) rethrows -> SummarySubmission? {
        let day = input.date
        guard !input.clips.isEmpty, trigger != .automatic || autoJournal else { return nil }
        var next = self
        var consumed = false
        if case let .queued(id) = trigger {
            guard let item = queuedSummaries?[day], item.allows(input, consent: queueConsent, now: now),
                  next.removeSummary(for: day, id: id) else { return nil }
            consumed = true
        } else if queuedSummaries?[day] != nil { return nil }
        if autoJournal && trigger != .manual { next.markAutomaticAttempt(day, now: now) }
        var marker: SubmittedSummary?
        if autoJournal || receipt != nil {
            marker = next.recordSubmission(day, body: body, now: now, receipt: receipt)
        }
        if consumed || marker != nil { try persist(next) }
        return SummarySubmission(day: day, marker: marker, previous: unconfirmedSummaries?[day])
    }

    @discardableResult
    mutating func recordSubmission(_ day: String, body: Data, now: Date = .now,
                                   receipt: SummaryReceipt? = nil) -> SubmittedSummary {
        let marker = SubmittedSummary(body: body, now: now, receipt: receipt)
        if unconfirmedSummaries == nil { unconfirmedSummaries = [:] }
        unconfirmedSummaries?[day] = marker
        return marker
    }

    /// Undo only this POST's marker. Keep today's attempt and any earlier unresolved submission.
    func undoRefusedSubmission(_ submission: SummarySubmission) -> Archive? {
        let day = submission.day
        guard let marker = submission.marker, unconfirmedSummaries?[day] == marker else { return nil }
        var next = self
        if let previous = submission.previous { next.unconfirmedSummaries?[day] = previous }
        else { next.finishSubmission(day) }
        return next
    }

    mutating func finishSubmission(_ day: String) {
        unconfirmedSummaries?[day] = nil
        if unconfirmedSummaries?.isEmpty == true { unconfirmedSummaries = nil }
    }

    func canSummarizeAutomatically(_ day: String, schedule: DigestSchedule, now: Date = .now) -> Bool {
        guard !attemptedToday(day, now: now), pendingDigests(now: now, schedule: schedule).contains(day)
        else { return false }
        guard let previous = unconfirmedSummaries?[day] else { return true }
        let request = DigestRequest(day: day, clips: clips)
        return !previous.holds(request, now: now)
    }

    func attemptedToday(_ day: String, now: Date = .now) -> Bool {
        automaticAttempts?[day] == Clock.day(now)
    }

    mutating func markAutomaticAttempt(_ day: String, now: Date = .now) {
        let today = Clock.day(now)
        var attempts = (automaticAttempts ?? [:]).filter { $0.value == today }
        attempts[day] = today
        automaticAttempts = attempts
    }
}
