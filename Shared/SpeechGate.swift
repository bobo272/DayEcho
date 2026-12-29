import Foundation

/// All times are seconds on the captured sample timeline, independent of wall-clock changes.
struct SpeechGate<Sample> {
    enum Action {
        case write(Sample, at: TimeInterval)
        case close
    }

    let continuous: Bool
    let preRoll: TimeInterval
    let tail: TimeInterval
    private let analysisWindow: TimeInterval
    private let maxDelay: TimeInterval
    private let retention: TimeInterval
    private var buffered: [(sample: Sample, start: Double, duration: Double)] = []
    private var keepUntil = -Double.infinity
    private(set) var writing = false
    private var elapsedError: TimeInterval = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var saved: TimeInterval = 0
    var hasPendingAudio: Bool { !buffered.isEmpty }
    var bufferedFrom: TimeInterval? { buffered.first?.start }

    init(continuous: Bool, preRoll: Double = 2, tail: Double = 5, analysisWindow: Double = 0) {
        self.continuous = continuous
        self.preRoll = preRoll
        self.tail = tail
        self.analysisWindow = analysisWindow
        // Keep a bounded reserve in RAM while Sound Analysis is deciding. The normal
        // amount written to disk stays at preRoll. No reserve for unwindowed sources.
        self.maxDelay = analysisWindow > 0 ? 3 : preRoll
        self.retention = max(preRoll, maxDelay + analysisWindow)
    }

    mutating func push(_ sample: Sample, duration: TimeInterval) -> [Action] {
        guard duration > 0 && duration.isFinite else { return [] }
        let start = elapsed
        // Sound Analysis counts frames. Compensated summation keeps a decision
        // exactly at the delay limit eligible even after hours of short packets.
        let adjusted = duration - elapsedError
        elapsed = start + adjusted
        elapsedError = (elapsed - start) - adjusted
        if continuous || start < keepUntil {
            return write(sample, at: start, duration: duration)
        }
        buffered.append((sample, start, duration))
        while let first = buffered.first, first.start + first.duration <= elapsed - retention {
            buffered.removeFirst()
        }
        return close()
    }

    /// Classification arrives after the analyzer accumulates a window of samples.
    mutating func detect(end: TimeInterval, confidence: Double) -> [Action] {
        guard !continuous, (0.35...1).contains(confidence), end.isFinite, end > 0,
              end >= elapsed - maxDelay - 0.000001, end + tail > keepUntil else { return [] }
        // A window ending exactly at the oldest retained packet has no audio left in the buffer.
        if let first = buffered.first, end <= first.start { return [] }
        keepUntil = min(end, elapsed) + tail
        // The decision refers to [end - analysisWindow, end), not to the latest packet.
        // Retain whole packets at the boundary and skip unrelated earlier silence.
        let from = min(elapsed - preRoll, end - analysisWindow)
        return flush(from: from)
    }

    /// An explicit, per-session opt-in can keep a marked sound without claiming it was speech.
    /// Never grow the classifier's existing reserve or extend the recording timer.
    mutating func retainBookmark() -> [Action] {
        guard !continuous, writing || !buffered.isEmpty else { return [] }
        keepUntil = max(keepUntil, elapsed + tail)
        return flush(from: -Double.infinity)
    }

    private mutating func flush(from: TimeInterval) -> [Action] {
        var actions: [Action] = []
        for packet in buffered where packet.start + packet.duration > from {
            actions += write(packet.sample, at: packet.start, duration: packet.duration)
        }
        buffered.removeAll(keepingCapacity: true)
        return actions
    }

    mutating func finish() -> [Action] {
        buffered.removeAll()
        keepUntil = -Double.infinity
        return close()
    }

    private mutating func write(_ sample: Sample, at start: Double, duration: Double) -> [Action] {
        writing = true
        saved += duration
        return [.write(sample, at: start)]
    }

    private mutating func close() -> [Action] {
        guard writing else { return [] }
        writing = false
        return [.close]
    }
}

/// Split on the first of five minutes or local midnight, including inside an audio packet.
struct RecordingDay {
    let start: Date
    let frames: Int64
    let fileFrames: Int64

    init?(start: Date, rate: Double, calendar: Calendar = Calendar(identifier: .gregorian)) {
        guard rate.isFinite, rate > 0,
              let maximum = Int64(exactly: (300 * rate).rounded(.down)), maximum > 0,
              let day = calendar.dateInterval(of: .day, for: start) else { return nil }
        guard let remaining = Int64(exactly: (day.end.timeIntervalSince(start) * rate).rounded()) else { return nil }
        if remaining > 0 {
            self.start = start
            frames = remaining
        } else {
            // Roundoff can put the first sample of the next day a fraction of a frame early.
            guard let next = calendar.dateInterval(of: .day, for: day.end),
                  let count = Int64(exactly: (next.duration * rate).rounded()), count > 0 else { return nil }
            self.start = day.end
            frames = count
        }
        fileFrames = min(maximum, frames)
    }

    func packetCount(after written: Int64, available: Int) -> Int {
        // On arm64_32 a day's frames can exceed Int.max. Narrow only the bounded packet.
        guard written >= 0, written < fileFrames, available > 0 else { return 0 }
        return Int(min(Int64(available), fileFrames - written))
    }
}
