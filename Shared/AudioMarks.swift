import Foundation

/// Whole seconds within a single audio file. No wall-clock or transcription time is used.
enum AudioMarks {
    static let key = "marks"
    static let limit = 60
    enum Issue: LocalizedError {
        case unavailable, duplicate, full
        var errorDescription: String? {
            switch self {
            case .unavailable: "当前没有可标记的录音"
            case .duplicate: "此处已标记"
            case .full: "这段录音已有 60 处重点"
            }
        }
    }

    static func valid(_ raw: [Int]?, duration: Double) -> [Int] {
        guard let raw, raw.count <= limit, duration.isFinite, duration > 0 else { return [] }
        return Set(raw.filter { $0 >= 0 && Double($0) < duration }).sorted()
    }

    static func adding(at position: Double, to original: [Int]?, duration: Double) throws -> [Int] {
        guard position.isFinite, duration.isFinite, position >= 0, duration > 0, position <= duration,
              let point = Int(exactly: min(position, duration.nextDown).rounded(.down)) else { throw Issue.unavailable }
        var current = valid(original, duration: duration)
        guard !current.contains(point) else { throw Issue.duplicate }
        guard current.count < limit else { throw Issue.full }
        current.append(point)
        return current.sorted()
    }

    static func time(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value < 3600 { return String(format: "%02d:%02d", value / 60, value % 60) }
        return String(format: "%lld:%02d:%02d", Int64(value / 3600), value / 60 % 60, value % 60)
    }

    static func playbackStart(_ point: Int) -> TimeInterval { max(0, Double(point) - 5) }
}
