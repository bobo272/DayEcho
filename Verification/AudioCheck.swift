// Run with python3 -B Verification/audio_check.py on macOS. The launcher
// compiles this extension with a temporary copy of the Watch recording code.
import Foundation

extension AudioPipeline {
    fileprivate func setStart(_ value: Date) { queue.sync { start = value } }
    fileprivate func feed(_ buffer: AVAudioPCMBuffer) {
        receive(buffer)
        queue.sync {}
    }
    fileprivate func injectSpeech(endingAt end: Double) {
        queue.sync { process(gate.detect(end: end, confidence: 0.9)) }
    }
    fileprivate func overflow(_ buffer: AVAudioPCMBuffer) {
        // Hold the worker for this burst, so overflow does not depend on machine speed.
        queue.sync {
            for i in 0..<26 {
                receive(buffer)
                if i == 12 { mark() }
            }
        }
    }
}

@main
enum AudioCheck {
    private struct Failure: Error { let reason: String }
    private static func require(_ success: Bool, _ reason: String) throws {
        if !success { throw Failure(reason: reason) }
    }

    // One pipeline at a time. Only its serial recording queue updates the observation.
    private static var forceSpeech = false
    private static var lastPrediction: Double = 0
    static func observed(_ strength: Double, end: Double) -> Double {
        lastPrediction = end
        return forceSpeech ? 1 : strength
    }

    private final class Report: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var files = [WatchClip]()
        var elapsed = 0.0
        var saved = 0.0
        var errors = [String]()
        var accepted = 0
        var rejected = 0

        func record(_ event: AudioPipeline.Event) {
            switch event {
            case .closed(let clip): files.append(clip)
            case .progress(let elapsed, let saved, _, _): self.elapsed = elapsed; self.saved = saved
            case .failure(let detail): errors.append(detail)
            case .mark(let reason):
                if reason == nil { accepted += 1 } else { rejected += 1 }
            case .limitReached: errors.append("Unexpected recorder event")
            case .finished: done.signal()
            }
        }
    }

    static func main() {
        do { try verify() }
        catch {
            print("Recording check failed: " + String(describing: error))
            exit(1)
        }
    }

    private static func verify() throws {
        let folder = WatchClip.directory.deletingLastPathComponent().resolvingSymlinksInPath()
        let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath()
        try require(folder.path == current.path && current.lastPathComponent.hasPrefix("DayEchoAudio-"),
                    "Refusing to use a persistent outbox")
        try FileManager.default.createDirectory(at: WatchClip.directory, withIntermediateDirectories: false)
        for rate in [16_000.0, 44_100.0, 48_000.0] {
            try run(rate, speech: false, continuous: false)
            try run(rate, speech: true, continuous: false)
            try run(rate, speech: false, continuous: true)
            try delayedSpeech(rate)
            try quietBookmark(rate, keep: false)
            try quietBookmark(rate, keep: true)
            try fiveMinuteSplit(rate, atMidnight: rate == 16_000, aligned: rate == 48_000)
        }
        try interruptedInput(overload: false)
        try interruptedInput(overload: true)
        try interruptedInput(overload: true, continuous: true)
    }

    private static func interruptedInput(overload: Bool, continuous: Bool = false) throws {
        func buffer(_ rate: Double) -> AVAudioPCMBuffer {
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            let count = AVAudioFrameCount(rate / (overload && !continuous ? 100 : 4))
            let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
            samples.frameLength = count
            samples.floatChannelData![0].initialize(repeating: 0, count: Int(count))
            return samples
        }
        let input = buffer(16_000)
        let report = Report()
        forceSpeech = true
        defer { forceSpeech = false }
        let pipeline = try AudioPipeline(input: input.format, continuous: continuous) { report.record($0) }
        pipeline.setStart(Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600))
        if overload {
            pipeline.overflow(input)
        } else {
            pipeline.feed(input)
            pipeline.mark()
            pipeline.feed(buffer(44_100))
        }
        try require(report.done.wait(timeout: .now() + 5) == .success, "Input failure did not stop")
        let expected = Double(input.frameLength) * (overload ? 24 : 1) / input.format.sampleRate
        try require(report.files.count == 1 && report.saved == expected && report.elapsed == expected,
                    "Failed to keep exactly the accepted packets")
        let saved = try WatchClip.recover(report.files[0].file)
        try require(abs(saved.duration - expected) < 0.08 && saved.marks == (continuous ? [3] : [0]),
                    "Interrupted clip or its final bookmark was lost")
        try require(report.errors.count == 1 && report.errors[0].contains(overload ? "处理" : "格式") &&
                    !report.errors[0].contains(overload ? "格式" : "处理"), "Ambiguous input failure")
        print("PASS input \(overload ? "backlog" : "format change"), \(expected)s recovered")
    }

    private static func quietBookmark(_ rate: Double, keep: Bool) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let count = AVAudioFrameCount(rate / 4)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(count))
        let report = Report()
        let pipeline = try AudioPipeline(input: format, continuous: false, keepMarkedAudio: keep) { report.record($0) }
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(3600)
        pipeline.setStart(start)
        for i in 1...64 {
            pipeline.feed(buffer)
            if i == 32 { pipeline.mark() }
        }
        pipeline.finish()
        try require(report.done.wait(timeout: .now() + 5) == .success, "Bookmark stop timed out")
        try require(report.elapsed == 16 && report.errors.isEmpty, "Bookmark changed recording length")
        if keep {
            guard let clip = report.files.first else { throw Failure(reason: "Lost opted-in bookmark") }
            try require(report.files.count == 1 && report.accepted == 1 && report.rejected == 0,
                        "Unexpected bookmark result")
            try require(report.saved == 9 && clip.startedAt == start.addingTimeInterval(4) && clip.marks == [3],
                        "Wrong quiet context or position")
            let reopened = try WatchClip.recover(clip.file)
            try require(abs(reopened.duration - 9) < 0.08 && reopened.marks == [3], "Missing saved mark or audio")
        } else {
            try require(report.files.isEmpty && report.saved == 0 && report.accepted == 0 && report.rejected == 1,
                        "A regular mark must never cause silence to be saved")
        }
        print("PASS \(Int(rate)) Hz, quiet bookmark, opt-in \(keep), saved \(report.saved)s")
    }

    private static func delayedSpeech(_ rate: Double) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let count = AVAudioFrameCount(rate / 4)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(count))
        let report = Report()
        forceSpeech = false
        let pipeline = try AudioPipeline(input: format, continuous: false) { report.record($0) }
        let midnight = Calendar(identifier: .gregorian).startOfDay(for: Date())
        pipeline.setStart(midnight.addingTimeInterval(-4.5))
        for packet in 1...32 {
            pipeline.feed(buffer)
            if packet == 8 || packet == 17 { pipeline.mark() } // 2s is stale, 4.25s belongs to the word.
        }
        pipeline.injectSpeech(endingAt: 5)
        pipeline.finish()
        try require(report.done.wait(timeout: .now() + 5) == .success, "Delayed stop timed out")
        try require(report.errors.isEmpty && report.files.count == 2, "Lost delayed midnight split")
        try require(report.saved == 4 && report.elapsed == 8, "Unexpected delayed duration")
        try require(report.accepted == 1 && report.rejected == 1, "Unexpected delayed mark resolution")
        let first = try WatchClip.recover(report.files[0].file)
        let last = try WatchClip.recover(report.files[1].file)
        try require(first.startedAt == midnight.addingTimeInterval(-0.5) && first.marks == [0],
                    "Lost word or bookmark before midnight")
        try require(last.startedAt == midnight && last.marks.isEmpty, "Duplicated bookmark after midnight")
        print("PASS \(Int(rate)) Hz, delayed speech with bookmark across midnight")
    }

    private static func verifyReopen(_ clip: WatchClip) throws {
        let id = UUID()
        let file = WatchClip.directory.appending(path: id.uuidString + ".m4a")
        let complete = try Data(contentsOf: clip.file)
        let partial = Data(complete.prefix(32))
        try partial.write(to: file)
        try WatchClip.saveMarks([0, 0, 999], for: id, previous: clip.id)
        try require((try? WatchClip.recover(file)) == nil, "Accepted truncated audio")
        try require(try Data(contentsOf: file) == partial, "Failed read modified the original")

        try complete.write(to: file, options: .atomic)
        let reopened = try WatchClip.recover(file)
        try require(reopened.id == id && reopened.marks == [0] && reopened.previousClipID == clip.id,
                    "Lost marks or source after retry")
    }

    // Check both kinds of file boundary using the real encoder, sample positions and sidecars.
    private static func fiveMinuteSplit(_ rate: Double, atMidnight: Bool, aligned: Bool) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let report = Report()
        let pipeline = try AudioPipeline(input: format, continuous: true) { report.record($0) }
        let day = Calendar(identifier: .gregorian).startOfDay(for: Date())
        let start = day.addingTimeInterval(atMidnight ? -300 : 3600)
        pipeline.setStart(start)
        let boundary = Int(rate) * 300, wing = Int(rate) / 8
        let end = boundary + wing
        let packet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        var offset = 0
        while offset < end {
            let stop = aligned && offset < boundary ? boundary : end
            let count = min(4096, stop - offset)
            packet.frameLength = AVAudioFrameCount(count)
            packet.floatChannelData![0].initialize(repeating: 0, count: count)
            if offset + count > boundary - wing {
                for i in max(0, boundary - wing - offset)..<count {
                    packet.floatChannelData![0][i] = signal(offset + i - boundary + wing, rate: rate)
                }
            }
            pipeline.feed(packet)
            if offset < boundary && offset + count >= boundary { pipeline.mark() }
            offset += count
        }
        pipeline.finish()
        try require(report.done.wait(timeout: .now() + 5) == .success, "Rollover stop timed out")
        try require(report.errors.isEmpty && report.files.count == 2 && report.accepted == 1,
                    "Rollover lost a file or bookmark")
        let first = report.files[0], second = report.files[1]
        try require(report.saved == Double(end) / rate && first.duration == 300 && second.duration == Double(wing) / rate &&
                    second.startedAt == start.addingTimeInterval(300), "File boundary drifted")
        let before = try WatchClip.recover(first.file), after = try WatchClip.recover(second.file)
        try require(before.marks == (aligned ? [299] : []) && after.marks == (aligned ? [] : [0]),
                    "Bookmark moved across the five-minute boundary")
        try require(before.previousClipID == nil && after.previousClipID == (atMidnight ? nil : first.id),
                    "Linked across midnight or lost a contiguous file")
        try verifySignal(first.file, offset: 0, frames: wing, rate: rate, readAt: boundary - wing)
        try verifySignal(second.file, offset: wing, frames: wing, rate: rate)
        print("PASS \(Int(rate)) Hz, 300s boundary, midnight \(atMidnight), aligned \(aligned)")
    }

    // A frequency sweep exposes dropped, duplicated or swapped samples across file boundaries.
    private static func signal(_ frame: Int, rate: Double) -> Float {
        let time = Double(frame) / rate
        return Float(0.2 * sin(2 * Double.pi * (310 * time + 2200 * time * time)))
    }

    private static func verifySignal(_ file: URL, offset: Int, frames: Int, rate: Double, readAt: Int = 0) throws {
        let audio = try AVAudioFile(forReading: file)
        if readAt > 0 { audio.framePosition = AVAudioFramePosition(readAt) }
        let pcm = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        try audio.read(into: pcm)
        try require(audio.processingFormat.sampleRate == rate && Int(pcm.frameLength) == frames,
                    "Missing decoded samples")
        var dot = 0.0, input = 0.0, output = 0.0
        for i in 0..<frames {
            let x = Double(signal(offset + i, rate: rate))
            let y = Double(pcm.floatChannelData![0][i])
            input += x * x
            output += y * y
            dot += x * y
        }
        // AAC is lossy. Compare the shape at the expected sample position, without realignment.
        try require(dot > 0.85 * sqrt(input * output), "Audio does not match the original at frame \(offset)")
    }

    private static func run(_ rate: Double, speech: Bool, continuous: Bool) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let count = AVAudioFrameCount(rate / 4)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let keep = continuous || speech
        for i in 0..<Int(count) {
            buffer.floatChannelData![0][i] = keep ? signal(i, rate: rate) : 0
        }
        let report = Report()
        lastPrediction = 0
        forceSpeech = speech
        let pipeline = try AudioPipeline(input: format, continuous: continuous) { report.record($0) }
        let midnight = Calendar(identifier: .gregorian).startOfDay(for: Date())
        let start = midnight.addingTimeInterval(-0.1)
        pipeline.setStart(start)
        pipeline.feed(buffer)
        pipeline.mark()
        pipeline.finish()
        try require(report.done.wait(timeout: .now() + 5) == .success, "Stop timed out")
        try require(report.errors.isEmpty, report.errors.joined(separator: ", "))
        try require(report.elapsed == 0.25, "Changed the capture duration")
        if continuous {
            try require(lastPrediction == 0, "Unexpected classification in continuous mode")
        } else {
            try require(lastPrediction >= report.elapsed, "Missing last classification window")
        }
        try require(report.saved == (keep ? 0.25 : 0), "Unexpected saved duration")
        try require(report.files.count == (keep ? 2 : 0), "Incorrect midnight split")
        try require(report.accepted == (keep ? 1 : 0) && report.rejected == (keep ? 0 : 1),
                    "A tap must track a saved sample and must never start a file")
        for (index, clip) in report.files.enumerated() {
            let duration = index == 0 ? 0.1 : 0.15
            try require(abs(clip.duration - duration) < 1 / rate, "Padding reached the encoder")
            try require(clip.startedAt == (index == 0 ? start : midnight), "Incorrect start time")
            let recovered = try WatchClip.recover(clip.file)
            try require(clip.marks == (index == 0 ? [] : [0]) && recovered.marks == clip.marks,
                        "An early mark landed on the wrong side of midnight")
            try require(abs(recovered.duration - duration) < 0.02, "Incorrect AAC length")
            try verifySignal(clip.file, offset: index == 0 ? 0 : Int(rate / 10),
                             frames: Int((duration * rate).rounded()), rate: rate)
        }
        if let first = report.files.first { try verifyReopen(first) }
        let mode = continuous ? "continuous" : (speech ? "synthetic trigger" : "silence")
        print("PASS \(Int(rate)) Hz, \(mode), \(report.files.count) files")
    }
}
