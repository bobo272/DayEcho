import AVFoundation
import SoundAnalysis

/// The m4a file itself is the durable outbox item. Its modification date stores capture start.
/// Reopening a file on relaunch also detects a clip that was never finalized after a crash.
struct WatchClip {
    let id: UUID
    let startedAt: Date
    let duration: TimeInterval
    var marks: [Int] = []
    var previousClipID: UUID?
    private struct LinkedMarks: Codable {
        let previous: UUID
        let points: [Int]
    }

    static let directory = URL.applicationSupportDirectory.appending(path: "VoiceOutbox", directoryHint: .isDirectory)
    var file: URL { Self.directory.appending(path: id.uuidString + ".m4a") }
    var metadata: [String: Any] {
        var info: [String: Any] = ["id": id.uuidString, "startedAt": startedAt.timeIntervalSince1970, "duration": duration]
        if !marks.isEmpty { info[AudioMarks.key] = marks }
        if let previousClipID { info[AudioLink.key] = previousClipID.uuidString }
        return info
    }

    static func marksURL(for id: UUID) -> URL { directory.appending(path: id.uuidString + ".marks") }

    static func saveMarks(_ points: [Int], for id: UUID, previous: UUID? = nil) throws {
        var options: Data.WritingOptions = .atomic
        #if os(watchOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        let encoder = JSONEncoder()
        let data = try previous.map { try encoder.encode(LinkedMarks(previous: $0, points: points)) }
            ?? encoder.encode(points)
        try data.write(to: marksURL(for: id), options: options)
    }

    static func recover(_ file: URL) throws -> WatchClip {
        guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let audio = try AVAudioFile(forReading: file)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let start = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let data = try? Data(contentsOf: marksURL(for: id))
        let linked = data.flatMap { try? JSONDecoder().decode(LinkedMarks.self, from: $0) }
        let points = linked?.points ?? data.flatMap { try? JSONDecoder().decode([Int].self, from: $0) }
        return WatchClip(id: id, startedAt: start ?? Date().addingTimeInterval(-duration), duration: duration,
                         marks: AudioMarks.valid(points, duration: duration), previousClipID: linked?.previous)
    }
}

/// Owns a single tap session. Only `queue` mutates recording state or writes to disk.
final class AudioPipeline: NSObject, SNResultsObserving, @unchecked Sendable {
    enum Event {
        case progress(elapsed: Double, saved: Double, writing: Bool, level: Double)
        case closed(WatchClip)
        case mark(String?)
        case failure(String)
        case limitReached
        case finished
    }
    private static let analysisWindow: TimeInterval = 1
    private let queue = DispatchQueue(label: "DayEcho.Audio")
    private let slots = DispatchSemaphore(value: 24)
    private let format: AVAudioFormat
    private let analyzer: SNAudioStreamAnalyzer?
    private let report: @Sendable (Event) -> Void
    private var gate: SpeechGate<AVAudioPCMBuffer>
    private let keepMarkedAudio: Bool
    private let window: RecordingWindow
    private var frame: AVAudioFramePosition = 0
    private var writtenFrames: AVAudioFramePosition = 0
    private var start: Date?
    private var meter = RecordingMeter()
    private var segment: (file: AVAudioFile, id: UUID, day: RecordingDay, frames: Int64, previous: UUID?)?
    private var marks = [Int]()
    private var pendingMarks = AudioMarks.Pending()
    private var finishing = false
    private var finished = false

    init(input: AVAudioFormat, continuous: Bool, limit: RecordingLimit = .manual,
         keepMarkedAudio: Bool = false, report: @escaping @Sendable (Event) -> Void) throws {
        guard let window = RecordingWindow(limit, rate: input.sampleRate),
              input.channelCount > 0, !input.isInterleaved,
              input.commonFormat == .pcmFormatFloat32,
              let mono = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1)
        else { throw CocoaError(.featureUnsupported) }
        self.window = window
        self.keepMarkedAudio = !continuous && keepMarkedAudio
        self.format = mono
        self.report = report
        gate = SpeechGate(continuous: continuous, analysisWindow: Self.analysisWindow)
        analyzer = continuous ? nil : SNAudioStreamAnalyzer(format: mono)
        super.init()
        if let analyzer {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            guard request.knownClassifications.contains("speech") else { throw CocoaError(.featureUnsupported) }
            request.windowDuration = CMTime(seconds: Self.analysisWindow, preferredTimescale: 1_000)
            request.overlapFactor = 0.25
            try analyzer.add(request, withObserver: self)
        }
    }

    func setMeterMode(_ mode: RecordingMeter.Mode) {
        queue.async { self.meter.select(mode) }
    }

    func install(on node: AVAudioInputNode) throws {
        // The read-only tap is declared only in the 27 SDK.
        #if compiler(>=6.4)
        if #available(watchOS 27, macOS 27, *) {
            try node.installAudioTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
                self?.receive(AVAudioPCMBuffer(copying: buffer))
            }
        } else {
            installLegacyTap(on: node)
        }
        #else
        installLegacyTap(on: node)
        #endif
    }

    @available(watchOS, deprecated: 27)
    @available(macOS, deprecated: 27)
    private func installLegacyTap(on node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
    }

    private func receive(_ source: AVAudioPCMBuffer) {
        let count = source.frameLength
        guard count > 0 else { return }
        // Never retain the engine's recyclable buffer or let a slow classifier exhaust memory.
        guard source.format.sampleRate == format.sampleRate, !source.format.isInterleaved,
              let samples = source.floatChannelData?[0] else {
            return endInput("麦克风的音频格式已改变。请确认输入设备后重新开始录音。")
        }
        guard slots.wait(timeout: .now()) == .success else {
            return endInput("音频处理跟不上，录音已停止。请检查最后一段，再重新开始。")
        }
        guard let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let destination = mono.floatChannelData?[0] else {
            slots.signal()
            return endInput("无法分配录音缓冲区。请稍后重新开始录音。")
        }
        mono.frameLength = count
        destination.update(from: samples, count: Int(count))
        let receivedAt = Date()
        queue.async {
            defer { self.slots.signal() }
            guard !self.finishing, !self.finished else { return }
            let accepted = self.window.packet(after: self.frame, available: count)
            guard accepted > 0 else { return }
            mono.frameLength = accepted
            let duration = Double(accepted) / self.format.sampleRate
            if self.start == nil { self.start = receivedAt.addingTimeInterval(-duration) }
            self.process(self.gate.push(mono, duration: duration))
            guard !self.finished else { return }
            if !self.pendingMarks.isEmpty, let oldest = self.gate.bufferedFrom {
                self.discardMarks(through: self.position(at: oldest))
            }
            self.analyzer?.analyze(mono, atAudioFramePosition: self.frame)
            self.frame += Int64(accepted)
            let time = Double(self.frame) / self.format.sampleRate
            if let level = self.meter.level(at: time, measuring: {
                var peak: Float = 0
                if let samples = mono.floatChannelData?[0] {
                    for index in stride(from: 0, to: Int(accepted), by: 8) {
                        peak = max(peak, abs(samples[index]))
                    }
                }
                return min(1, sqrt(Double(peak) * 2))
            }) {
                self.progress(level: level)
            }
            if self.frame == self.window.end { self.report(.limitReached) }
        }
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let strength = result.classifications.first { $0.identifier == "speech" || $0.identifier == "whispering" }?.confidence ?? 0
        let end = result.timeRange.end.seconds
        queue.async {
            guard !self.finished else { return }
            self.process(self.gate.detect(end: end, confidence: strength))
        }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        queue.async { self.fail("人声检测不可用，请重新开始或改用连续录音。") }
    }

    func requestDidComplete(_ request: SNRequest) {
        queue.async { if self.finishing { self.finishPipeline() } }
    }

    /// By default classification alone controls which audio is saved. In either mode
    /// accept a mark only when its actual sample reaches the encoder.
    func mark() {
        queue.async {
            guard !self.finishing, !self.finished else { return }
            if let current = self.segment {
                if self.saveMark(at: current.frames), self.keepMarkedAudio {
                    self.process(self.gate.retainBookmark())
                }
            } else if self.gate.hasPendingAudio {
                do {
                    try self.pendingMarks.add(through: self.frame)
                    if self.keepMarkedAudio { self.process(self.gate.retainBookmark()) }
                } catch { self.report(.mark(error.localizedDescription)) }
            } else {
                self.report(.mark(AudioMarks.Issue.unavailable.localizedDescription))
            }
        }
    }

    @discardableResult private func saveMark(at frame: Int64) -> Bool {
        guard let current = segment else { return false }
        do {
            let length = Double(current.frames) / format.sampleRate
            let points = try AudioMarks.adding(at: Double(frame) / format.sampleRate, to: marks, duration: length)
            try WatchClip.saveMarks(points, for: current.id, previous: current.previous)
            marks = points
            report(.mark(nil))
            return true
        } catch let issue as AudioMarks.Issue {
            report(.mark(issue.localizedDescription))
        } catch { report(.mark("标记未保存，录音继续")) }
        return false
    }

    private func position(at offset: TimeInterval) -> Int64 {
        Int64((offset * format.sampleRate).rounded())
    }

    private func discardMarks(through end: Int64) {
        for _ in pendingMarks.take(through: end) {
            report(.mark(AudioMarks.Issue.unavailable.localizedDescription))
        }
    }

    func finish() { endInput() }

    /// An input fault prevents more capture, but the classifier can still
    /// finish the last accepted word and resolve its pending bookmarks.
    private func endInput(_ issue: String? = nil) {
        queue.async {
            guard !self.finishing, !self.finished else { return }
            self.finishing = true
            if let issue { self.report(.failure(issue)) }
            guard let analyzer = self.analyzer else { return self.finishPipeline() }
            self.completeLastWindow(using: analyzer)
            analyzer.completeAnalysis()
            // Keep stopping bounded if the analyzer never calls requestDidComplete.
            self.queue.asyncAfter(deadline: .now() + 1) { self.finishPipeline() }
        }
    }

    /// The classifier can skip a partial final window. Pad only its input.
    /// The gate, duration counters and encoder see only captured samples.
    private func completeLastWindow(using analyzer: SNAudioStreamAnalyzer) {
        guard gate.hasPendingAudio,
              let count = AVAudioFrameCount(exactly: (format.sampleRate * Self.analysisWindow).rounded(.up)),
              let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = silence.floatChannelData?[0] else { return }
        silence.frameLength = count
        samples.initialize(repeating: 0, count: Int(count))
        analyzer.analyze(silence, atAudioFramePosition: frame)
    }

    private func progress(level: Double) {
        let elapsed = Double(frame) / format.sampleRate
        report(.progress(elapsed: elapsed, saved: Double(writtenFrames) / format.sampleRate,
                         writing: gate.writing, level: level))
    }

    private func process(_ actions: [SpeechGate<AVAudioPCMBuffer>.Action]) {
        do {
            // Only a length split followed by a write in this same batch may link two files.
            var previous: UUID?
            for action in actions {
                switch action {
                case let .write(buffer, at: offset):
                    try append(buffer, at: offset, previous: previous)
                    previous = nil
                case .split:
                    previous = segment?.id
                    closeSegment()
                case .close:
                    closeSegment()
                }
            }
        } catch {
            fail("录音写入失败，请检查手表可用储存空间。")
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer, at offset: Double, previous: UUID?) throws {
        var used = 0
        let total = Int(buffer.frameLength)
        while used < total {
            if segment == nil {
                let time = (start ?? Date()).addingTimeInterval(offset + Double(used) / format.sampleRate)
                guard let day = RecordingDay(start: time, rate: format.sampleRate) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let clip = WatchClip(id: UUID(), startedAt: day.start, duration: 0)
                let file = try AVAudioFile(forWriting: clip.file, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 32_000
                ])
                segment = (file, clip.id, day, 0, used == 0 ? previous : nil)
            }
            guard let current = segment else { throw CocoaError(.fileWriteUnknown) }
            let left = current.day.frames - current.frames
            let count = current.day.packetCount(after: current.frames, available: total - used)
            guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
            if count == total {
                try current.file.write(from: buffer)
            } else {
                // Only the midnight packet needs copies. The classifier still owns the original.
                guard let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                      let src = buffer.floatChannelData?[0], let dst = part.floatChannelData?[0] else {
                    throw CocoaError(.fileWriteUnknown)
                }
                part.frameLength = AVAudioFrameCount(count)
                dst.update(from: src.advanced(by: used), count: count)
                try current.file.write(from: part)
            }
            writtenFrames += Int64(count)
            segment?.frames += Int64(count)
            if !pendingMarks.isEmpty {
                // One input packet can cross midnight. Resolve against each written part
                // before its file closes, using the original capture timeline.
                let begin = position(at: offset) + Int64(used)
                discardMarks(through: begin)
                for stamp in pendingMarks.take(through: begin + Int64(count)) {
                    saveMark(at: current.frames + (stamp - begin))
                }
            }
            used += count
            if Int64(count) == left { closeSegment() }
        }
    }

    private func closeSegment() {
        guard let current = segment else { return }
        segment = nil
        defer { marks.removeAll(keepingCapacity: true) }
        current.file.close()
        guard current.frames > 0 else { return }
        let clip = WatchClip(id: current.id, startedAt: current.day.start,
                             duration: Double(current.frames) / format.sampleRate, marks: marks,
                             previousClipID: current.previous)
        if let previous = current.previous, marks.isEmpty {
            // Failure here may lose a link on restart. The audio must still be delivered.
            try? WatchClip.saveMarks([], for: current.id, previous: previous)
        }
        try? FileManager.default.setAttributes([.modificationDate: current.day.start], ofItemAtPath: clip.file.path)
        report(.closed(clip))
    }

    private func fail(_ reason: String) {
        guard !finished else { return }
        report(.failure(reason))
        finishPipeline()
    }

    private func finishPipeline() {
        guard !finished else { return }
        finished = true
        analyzer?.removeAllRequests()
        discardMarks(through: .max)
        process(gate.finish())
        progress(level: 0)
        report(.finished)
    }
}
