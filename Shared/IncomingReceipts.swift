#if !os(watchOS)
import Foundation

/// Only counts are published. No file names or text are shown in transfer diagnostics.
struct IncomingReview: Equatable {
    var unreadable = 0
    var incomplete = 0
    var awaitingReceipt = 0
    var storageIssue = false
    var needsAttention: Bool {
        storageIssue || unreadable > 0 || incomplete > 0 || awaitingReceipt > 0
    }
}

/// A scan can contain many 16-file batches. Keep one receipt decision per recording
/// for this scan only. The next scan can retry a failed receipt or a Watch resend.
struct IncomingReceipts {
    private var decisions: [String: Bool] = [:]
    private var incomplete: [String: [URL]] = [:]
    private var result = IncomingReview()

    var review: IncomingReview {
        var value = result
        value.incomplete = incomplete.count
        return value
    }

    mutating func damagedIndex() { result.unreadable += 1 }
    mutating func storageFailed() { result.storageIssue = true }

    mutating func hold(_ index: URL, for id: String) {
        incomplete[id, default: []].append(index)
    }

    /// Call only after all eligible recordings in this batch have been committed.
    mutating func confirm(_ eligible: [String: [URL]], send: (String) -> Bool,
                          remove: (URL) throws -> Void) {
        for (id, indexes) in eligible {
            let sent: Bool
            if let prior = decisions[id] {
                sent = prior
            } else {
                sent = send(id)
                decisions[id] = sent
                if !sent { result.awaitingReceipt += 1 }
            }
            // A complete local copy now exists (or the user already removed it).
            // Keep every staging file if WatchConnectivity did not accept the receipt.
            let duplicates = incomplete.removeValue(forKey: id) ?? []
            guard sent else { continue }
            for index in indexes + duplicates {
                do { try remove(index) }
                catch { storageFailed() }
            }
        }
    }
}
#endif
