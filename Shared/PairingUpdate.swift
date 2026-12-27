#if !os(watchOS)
import Foundation

enum PairingUpdate: Equatable {
    case first, refresh, replace

    /// Recheck after the health request. A different service or a changed grant needs a new decision.
    func accepts(_ candidate: Pairing, replacing previous: Pairing?, health: ServiceHealth,
                 text: Bool, summary: String, audio: Bool) -> Bool {
        guard candidate.valid, health.mode == "live" || health.mode == "mock" else { return false }
        switch self {
        case .first: return previous == nil
        case .replace: return previous != nil
        case .refresh:
            return candidate.matchesService(previous) && health.mode == "live" &&
                (!text || (["api", "codex"].contains(summary) && summary == health.summary)) &&
                (!audio || health.audioEnabled == true)
        }
    }
}

/// The sheet owns this one-shot intent. It never stores the pairing credential.
struct PairingReturn {
    private var pending: (action: PairingUpdate, revision: UUID, date: Date)?

    mutating func arm(_ action: PairingUpdate?, revision: UUID, now: Date = .now) {
        guard let action, action != .replace else { pending = nil; return }
        pending = (action, revision, now)
    }

    mutating func take(revision: UUID, now: Date = .now) -> PairingUpdate? {
        defer { pending = nil }
        guard let pending, pending.revision == revision,
              (0...180).contains(now.timeIntervalSince(pending.date)) else { return nil }
        return pending.action
    }
}

/// A path change starts a short retry sequence. Idle checks eventually return
/// to the normal two-minute interval. A queued request can shorten the wait.
struct MacProbeSchedule {
    enum Trigger: Sendable { case path, timer, observedFailure }

    /// Offline checks can run earlier if the user approves work during a long idle delay.
    struct Retry: Equatable {
        let idle: Date
        let queued: Date

        init(remaining: Int, now: Date = .now) {
            idle = now.addingTimeInterval(Double(remaining))
            queued = now.addingTimeInterval(Double(MacProbeSchedule.step(remaining: remaining, offline: true)))
        }
    }
    private var retry = 4

    mutating func next(after trigger: Trigger, online: Bool, denied: Bool) -> Int {
        if trigger != .timer || online || denied { retry = 4 }
        guard !online && !denied else { return 120 }
        defer { retry = min(120, retry * 2) }
        return retry
    }

    static func step(remaining: Int, offline: Bool) -> Int {
        offline ? min(20, remaining) : remaining
    }
}
#endif
