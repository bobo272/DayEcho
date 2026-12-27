import Foundation

/// One replaceable status sample. File transfers and receipts remain separate.
struct WatchStatus: Codable, Equatable {
    enum Mode: String, Codable { case idle, continuous, speech }
    static let contextKey = "dayecho.watchStatus.v1"
    let date: Date
    let mode: Mode
    let elapsed: Int
    let saved: Int
    let pending: Int
    // Absent on earlier versions and when every file is readable.
    var unreadable: Int?
    var unreadableCount: Int { unreadable ?? 0 }

    var active: Bool { mode != .idle }
    var label: String {
        switch mode {
        case .idle: return "未录音"
        case .continuous: return "连续录音"
        case .speech: return "人声筛选"
        }
    }

    func valid(now: Date) -> Bool {
        (-120...86400).contains(now.timeIntervalSince(date)) &&
        (0...2_678_400).contains(elapsed) && (0...elapsed).contains(saved) &&
        (active || elapsed == 0) && (0...1_000_000).contains(pending) &&
        (0...1_000_000).contains(unreadableCount)
    }
    static func read(_ data: Data?, now: Date = .now) -> WatchStatus? {
        guard let data, data.count <= 512, let item = try? JSONDecoder().decode(Self.self, from: data),
              item.valid(now: now) else { return nil }
        return item
    }

    /// Use callbacks we already get. A few hundred receipts should not create a second transfer queue.
    func shouldPublish(after previous: Self?, failed: Self? = nil) -> Bool {
        if let failed {
            let age = date.timeIntervalSince(failed.date)
            return mode != failed.mode || (failed.unreadableCount > 0 && unreadableCount == 0)
                || (!active && failed.pending > 0 && pending == 0)
                || age < -120 || age >= 60
        }
        guard let old = previous, old.mode == mode else { return true }
        if (unreadableCount > 0) != (old.unreadableCount > 0) { return true }
        let age = date.timeIntervalSince(old.date)
        if age < -120 { return true }
        if active { return age >= 600 }
        if pending != old.pending { return pending == 0 || old.pending == 0 || age >= 60 }
        return age >= 3600
    }

    /// Context can arrive after reconnecting, or after a rapid stop/start.
    func supersedes(_ previous: Self?, now: Date = .now) -> Bool {
        guard valid(now: now) else { return false }
        guard let previous, previous.valid(now: now) else { return true }
        return date > previous.date
    }
}
