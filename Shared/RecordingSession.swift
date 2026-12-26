import Foundation

struct RecordingSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var startedAt: Date
    var elapsed, saved: Double
    var continuous: Bool
    var startPercent, endPercent: Int?
    var reason: String

    var day: String { Clock.day(startedAt) }
    var reduction: Int? {
        guard elapsed > 1, saved >= 0 else { return nil }
        return Int((max(0, 1 - saved/elapsed) * 100).rounded())
    }
    var drainPerHour: Double? {
        guard let startPercent, let endPercent, startPercent > endPercent, elapsed >= 1800 else { return nil }
        return Double(startPercent - endPercent) * 3600 / elapsed
    }
    var valid: Bool {
        elapsed.isFinite && saved.isFinite && elapsed >= 0 && saved >= 0 && saved <= elapsed + 0.01 &&
        [startPercent,endPercent].compactMap { $0 }.allSatisfy { (0...100).contains($0) }
    }
}
