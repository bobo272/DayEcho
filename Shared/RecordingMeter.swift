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
