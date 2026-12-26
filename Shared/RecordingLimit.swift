import Foundation

/// A per-recording choice. Silence still counts toward the selected capture duration.
enum RecordingLimit: Int, CaseIterable {
    case manual = 0, halfHour = 30, shortClass = 45, hour = 60, longClass = 90, twoHours = 120

    var label: String { self == .manual ? "手动停止" : "\(rawValue) 分钟" }

    func remaining(at elapsed: Double) -> TimeInterval? {
        guard self != .manual, elapsed.isFinite, elapsed >= 0 else { return nil }
        return max(0, (Double(rawValue * 60) - elapsed).rounded(.up))
    }
}

/// Use sample counts on the encoder queue. Delayed UI updates cannot extend a recording.
struct RecordingWindow {
    let end: Int64?

    init?(_ choice: RecordingLimit, rate: Double) {
        guard rate.isFinite, rate > 0 else { return nil }
        if choice == .manual {
            end = nil
        } else {
            guard let frames = Int64(exactly: (rate * Double(choice.rawValue * 60)).rounded(.down)),
                  frames > 0 else { return nil }
            end = frames
        }
    }

    func packet(after recorded: Int64, available: UInt32) -> UInt32 {
        guard recorded >= 0 else { return 0 }
        guard let end else { return available }
        guard recorded < end else { return 0 }
        return UInt32(min(end - recorded, Int64(available)))
    }
}
