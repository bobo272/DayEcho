import Foundation

/// Sample-time cadence for display work only. Capture and classification consume every packet.
struct RecordingMeter {
    enum Mode: Sendable {
        case waveform, clock, background

        init(visible: Bool, showWaveform: Bool) {
            self = visible ? (showWaveform ? .waveform : .clock) : .background
        }

        var interval: TimeInterval {
            switch self {
            case .waveform: 0.5
            case .clock: 1
            case .background: 4  // Still advance the input watchdog's 15-second sample check.
            }
        }
    }

    private(set) var mode: Mode = .waveform
    private var next: TimeInterval = 0

    mutating func select(_ newMode: Mode) {
        guard mode != newMode else { return }
        mode = newMode
        next = 0 // Refresh on the first packet after a wrist raise.
    }

    mutating func level(at time: TimeInterval, measuring amplitude: () -> Double) -> Double? {
        guard time.isFinite, time > 0, time >= next else { return nil }
        let step = mode.interval
        next = ((time / step).rounded(.down) + 1) * step
        return mode == .waveform ? amplitude() : 0
    }
}

/// The microphone can be active while the encoder is idle.
enum RecordingDisplay {
    static func status(continuous: Bool, writing: Bool) -> String {
        if continuous { return "完整录音中" }
        return writing ? "正在保存片段" : "收音中 · 等待人声"
    }

    static func savedTime(_ seconds: TimeInterval) -> String {
        seconds > 0 && seconds < 1 ? "不足 1 秒" : clock(seconds)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds >= 0, let t = Int64(exactly: seconds.rounded(.down)) else { return "--:--:--" }
        return String(format: "%02lld:%02lld:%02lld", t / 3600, t / 60 % 60, t % 60)
    }
}
