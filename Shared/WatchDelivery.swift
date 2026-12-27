#if !os(iOS)
import Foundation

/// Sort a restored batch lazily, then reuse that order across delivery callbacks.
/// Only the file metadata is held here. The recordings stay on disk until acknowledged.
struct RecordingOutbox<Clip> {
    private var files = [UUID: Clip]()
    private var order: [UUID]?
    private let start: (Clip) -> Date

    init(start: @escaping (Clip) -> Date) { self.start = start }

    var count: Int { files.count }
    var isEmpty: Bool { files.isEmpty }

    subscript(id: UUID) -> Clip? {
        get { files[id] }
        set {
            if let clip = newValue {
                let old = files.updateValue(clip, forKey: id)
                guard order != nil else { return }
                if let old {
                    if start(old) != start(clip) { order = nil }
                } else if let last = order?.last, let tail = files[last], start(tail) >= start(clip) {
                    order = nil
                } else {
                    order?.append(id)
                }
            } else if files.removeValue(forKey: id) != nil {
                order?.removeAll { $0 == id }
            }
        }
    }

    mutating func oldestFirst() -> [UUID] {
        if let order { return order }
        let ids = files.sorted { a, b in
            let lhs = start(a.value), rhs = start(b.value)
            return lhs == rhs ? a.key.uuidString < b.key.uuidString : lhs < rhs
        }.map(\.key)
        order = ids
        return ids
    }
}

/// Coordination only. The audio files and the session outbox remain the source of truth.
struct WatchDelivery {
    private struct Attempt {
        let failures: Int
        let inFlight: Bool
        let until: Date
    }

    let limit: Int
    private var attempts = [UUID: Attempt]()
    private var failuresInARow = 0
    private var pause: Date?
    private static let receiptDelay: TimeInterval = 900
    private static let recoveryDelays: [TimeInterval] = [120, 240, 480, 960, 1800]

    init(limit: Int) { self.limit = limit }

    private func waiting(_ date: Date, at now: Date) -> Bool {
        // Reconsider old deadlines after a large backwards clock correction.
        let delay = date.timeIntervalSince(now)
        return delay > 0 && delay <= 1920
    }

    /// The system can remove an entire batch before delivering the individual callbacks.
    /// Track our reservations too, with a finite lease in case a callback never arrives.
    mutating func reserve(_ ordered: @autoclosure () -> [UUID], outstanding: Set<UUID>, now: Date) -> [UUID] {
        // An early receipt may have removed an item still listed by WatchConnectivity.
        // Count that system slot, but never re-create a lease after its local copy is gone.
        let recovering = outstanding.contains { attempts[$0] == nil } ? ordered() : nil
        if let recovering {
            for id in outstanding where attempts[id] == nil && recovering.contains(id) {
                attempts[id] = Attempt(failures: 0, inFlight: true, until: now.addingTimeInterval(Self.receiptDelay))
            }
        }
        if let pause, waiting(pause, at: now) { return [] }
        var occupied = outstanding
        for (id, attempt) in attempts where attempt.inFlight && waiting(attempt.until, at: now) {
            occupied.insert(id)
        }
        // The second failing batch can still have callbacks in flight. Reserve space
        // for those failures so they cannot each start a new transfer during the pause.
        let capacity = min(limit, 2 * limit - failuresInARow)
        guard occupied.count < capacity else { return [] }
        var result = [UUID]()
        for id in recovering ?? ordered() where !occupied.contains(id) {
            if let attempt = attempts[id], waiting(attempt.until, at: now) { continue }
            attempts[id] = Attempt(failures: attempts[id]?.failures ?? 0, inFlight: true,
                                   until: now.addingTimeInterval(Self.receiptDelay))
            result.append(id)
            occupied.insert(id)
            if occupied.count == capacity { break }
        }
        return result
    }

    mutating func finished(_ id: UUID, failed: Bool, now: Date) {
        if failed {
            let count = min((attempts[id]?.failures ?? 0) + 1, Self.recoveryDelays.count)
            attempts[id] = Attempt(failures: count, inFlight: false,
                                   until: now.addingTimeInterval(Self.recoveryDelays[count - 1]))
            failuresInARow += 1
            // A broken link should not cycle through the entire day's backlog in seconds.
            if failuresInARow >= 2 * limit {
                pause = now.addingTimeInterval(Self.recoveryDelays[0])
                failuresInARow = 0
            }
        } else {
            failuresInARow = 0
            pause = nil
            attempts[id] = Attempt(failures: 0, inFlight: false, until: now.addingTimeInterval(Self.receiptDelay))
        }
    }

    mutating func forget(_ id: UUID) {
        attempts[id] = nil
        if attempts.isEmpty { self = WatchDelivery(limit: limit) }
    }

    mutating func retain(_ ids: Set<UUID>) {
        attempts = attempts.filter { ids.contains($0.key) }
        if attempts.isEmpty { self = WatchDelivery(limit: limit) }
    }

    var hasFailure: Bool { attempts.values.contains { !$0.inFlight && $0.failures > 0 } }

    func next(after now: Date) -> Date? {
        if let pause, waiting(pause, at: now) { return pause }
        return attempts.values.lazy.map(\.until).filter { waiting($0, at: now) }.min()
    }
}
#endif
