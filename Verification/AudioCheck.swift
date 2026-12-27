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
        for rate in [16_000.0, 44_100.0] {
            try run(rate, speech: false, continuous: false)
            try run(rate, speech: true, continuous: false)
            try run(rate, speech: false, continuous: true)
            try delayedSpeech(rate)
        }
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

    private static func run(_ rate: Double, speech: Bool, continuous: Bool) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let count = AVAudioFrameCount(rate / 4)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(count))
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
        let keep = continuous || speech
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
        }
        if let first = report.files.first { try verifyReopen(first) }
        let mode = continuous ? "continuous" : (speech ? "synthetic trigger" : "silence")
        print("PASS \(Int(rate)) Hz, \(mode), \(report.files.count) files")
    }
}
