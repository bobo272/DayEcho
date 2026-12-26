import Foundation

struct RecordingSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var startedAt: Date
    var elapsed, saved: Double
    var continuous: Bool
    var startPercent, endPercent: Int?
    var reason: String
    var batteryOnly: Bool?

    var day: String { Clock.day(startedAt) }
    var reduction: Int? {
        guard elapsed > 1, saved >= 0 else { return nil }
        return Int((max(0, 1 - saved/elapsed) * 100).rounded())
    }
    var drainPerHour: Double? {
        guard valid, batteryOnly != false, let startPercent, let endPercent,
              startPercent >= endPercent, elapsed >= 1800 else { return nil }
        return Double(startPercent - endPercent) * 3600 / elapsed
    }
    var valid: Bool {
        elapsed.isFinite && saved.isFinite && elapsed >= 0 && saved >= 0 && saved <= elapsed + 0.01 &&
        [startPercent,endPercent].compactMap { $0 }.allSatisfy { (0...100).contains($0) }
    }
}

/// The 60 most recent undelivered sessions. Older phones only support transport completion.
struct SessionOutbox {
    let file: URL

    func load() throws -> [RecordingSession] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([RecordingSession].self, from: Data(contentsOf: file))
    }

    func append(_ item: RecordingSession) throws {
        var items = try load()
        guard item.valid, !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
        try save(Array(items.sorted { $0.startedAt > $1.startedAt }.prefix(60)))
    }

    func remove(_ id: UUID) throws {
        var items = try load()
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        try save(items)
    }

    private func save(_ items: [RecordingSession]) throws {
        var options: Data.WritingOptions = .atomic
        #if os(watchOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(items).write(to: file, options: options)
    }
}

struct RecordingOverview: Equatable {
    let count: Int
    let elapsed, saved: Double
    let batterySamples: Int
    let dropPerHour: Double?

    init(_ sessions: [RecordingSession], continuous: Bool, now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let recent = sessions.filter {
            $0.valid && $0.continuous == continuous && $0.startedAt >= first && $0.startedAt <= now
        }
        count = recent.count
        elapsed = recent.reduce(0) { $0 + $1.elapsed }
        saved = recent.reduce(0) { $0 + $1.saved }
        // Old builds did not track charging. Exclude those sessions from comparisons.
        let usable = recent.filter { $0.batteryOnly == true && $0.drainPerHour != nil }
        batterySamples = usable.count
        let seconds = usable.reduce(0) { $0 + $1.elapsed }
        let drop = usable.reduce(0.0) { $0 + ($1.drainPerHour ?? 0) * $1.elapsed }
        dropPerHour = seconds > 0 ? drop / seconds : nil
    }
}
