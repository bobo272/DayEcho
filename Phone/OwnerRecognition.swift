import AVFoundation
import CoreML

/// A short-lived worker for one enrollment or scan. No audio or bystander vectors are persisted.
final class OwnerRecognition {
    typealias Span = ConversationFocus.Span
    enum Failure: LocalizedError {
        case sample, model, audio
        var errorDescription: String? {
            switch self {
            case .sample: "需要至少 12 秒清晰、单人的说话声。请在安静处单独朗读 30 到 60 秒再试。"
            case .model: "无法运行声纹模型，请检查模型文件。"
            case .audio: "无法读取这段手表录音，请确认还能回听。"
            }
        }
    }

    private let segmentation: MLModel
    private let speaker: MLModel
    private let samples = 160_000
    private let frames = 589
    private let rate = 16_000.0

    init(directory: URL) throws {
        let options = MLModelConfiguration()
        options.computeUnits = .cpuOnly
        segmentation = try MLModel(contentsOf: directory.appending(path: "pyannote_segmentation.mlmodelc"),
                                   configuration: options)
        speaker = try MLModel(contentsOf: directory.appending(path: "wespeaker_int8.mlmodelc"),
                              configuration: options)
    }

    func enroll(_ url: URL) throws -> OwnerVoice {
        var examples = [[Float]]()
        var seconds: Double = 0
        try windows(url, maxSeconds: 60) { voices in
            guard voices.count <= 1 else { throw Failure.sample }
            if let voice = voices.first {
                seconds += voice.duration
                examples.append(voice.embedding)
            }
        }
        guard seconds >= 12, let owner = OwnerVoice(examples: examples) else { throw Failure.sample }
        return owner
    }

    struct Scan: Sendable {
        var owner = [Span]()
        var different = [Span]()
    }

    func find(_ owner: OwnerVoice, in url: URL) throws -> Scan {
        var hits = Scan()
        try windows(url, owner: owner) { voices in
            for voice in voices {
                switch owner.compare(voice.embedding) {
                case .possibleOwner: hits.owner.append(contentsOf: voice.spans)
                case .different: hits.different.append(contentsOf: voice.spans)
                case .uncertain: break
                }
            }
        }
        return hits
    }

    private struct Voice {
        let embedding: [Float]
        let spans: [Span]
        var duration: Double { spans.reduce(0) { $0 + $1.end - $1.start } }
    }

    // Decode a bounded amount at a time, including the final short window.
    private func windows(_ url: URL, maxSeconds: Int? = nil, owner: OwnerVoice? = nil,
                         visit: ([Voice]) throws -> Void) throws {
        let file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard source.channelCount == 1, file.length > 0,
              let pcm = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let converter = AVAudioConverter(from: source, to: pcm),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 8192),
              let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(samples)),
              let channel = output.floatChannelData?[0] else { throw Failure.audio }
        var offset = 0
        let limit = maxSeconds.map { $0 * Int(rate) } ?? Int.max
        while offset < limit {
            try Task.checkCancellation()
            var failed = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { requested, state in
                let left = file.length - file.framePosition
                guard left > 0 else { state.pointee = .endOfStream; return nil }
                do { try file.read(into: input, frameCount: min(requested, input.frameCapacity, .init(clamping: left))) }
                catch { failed = true }
                if failed || input.frameLength == 0 { state.pointee = .endOfStream; return nil }
                state.pointee = .haveData
                return input
            }
            guard !failed, status != .error else { throw Failure.audio }
            let count = Int(output.frameLength)
            if count == 0 { break }
            try autoreleasepool {
                var window = [Float](repeating: 0, count: samples)
                window.withUnsafeMutableBufferPointer { $0.baseAddress?.update(from: channel, count: count) }
                try visit(analyze(window, start: Double(offset) / rate, duration: Double(count) / rate, owner: owner))
            }
            offset += count
            if status == .endOfStream { break }
        }
        guard offset > 0 else { throw Failure.audio }
    }

    private func predict(_ model: MLModel, _ input: [String: MLMultiArray],
                         output: String, shape: [Int]) throws -> [Float] {
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: input))
        guard let array = result.featureValue(for: output)?.multiArrayValue,
              array.shape.map(\.intValue) == shape, array.dataType == .float32 else { throw Failure.model }
        return MLShapedArray<Float>(array).scalars
    }

    private func analyze(_ audio: [Float], start: Double, duration: Double, owner: OwnerVoice?) throws -> [Voice] {
        let input = MLShapedArray<Float>(scalars: audio, shape: [1, 1, samples])
        let scores = try predict(segmentation, ["audio": MLMultiArray(input)],
                                 output: "segments", shape: [1, frames, 7])
        let step = 10.0 / Double(frames)
        var mask = [Float](repeating: 0, count: 3 * frames)
        var turns = [[Span]](repeating: [], count: 3)
        for i in 0..<frames {
            let time = Double(i) * step
            if time >= duration { break }
            let base = i * 7
            var label = 0
            for k in 1..<7 where scores[base + k] > scores[base + label] { label = k }
            // Pyannote powerset: 0 silence, 1...3 solo, 4...6 overlapping voices.
            guard (1...3).contains(label) else { continue }
            let slot = label - 1
            mask[slot * frames + i] = 1
            let end = start + min(duration, time + step)
            if let previous = turns[slot].last, previous.end + 0.001 >= start + time {
                turns[slot][turns[slot].count - 1] = Span(start: previous.start, end: end)
            } else {
                turns[slot].append(Span(start: start + time, end: end))
            }
        }
        var slots = turns.indices.filter { turns[$0].reduce(0.0) { $0 + ($1.end - $1.start) } >= 1.5 }
        guard !slots.isEmpty else { return [] }
        try Task.checkCancellation()
        // The embedding model already runs three slots. During scans only, use
        // two spare masks to test whether a single slot hid a speaker change.
        var probing = false
        if owner != nil, slots.count == 1, let solo = slots.first,
           let cut = OwnerVoice.splitIndex(turns[solo]) {
            let spare = turns.indices.filter { $0 != solo }
            let time = turns[solo][cut].start
            turns[spare[0]] = Array(turns[solo].prefix(cut))
            turns[spare[1]] = Array(turns[solo].dropFirst(cut))
            for i in 0..<frames {
                let first = start + Double(i) * step < time
                let value = mask[solo * frames + i]
                mask[spare[0] * frames + i] = first ? value : 0
                mask[spare[1] * frames + i] = first ? 0 : value
            }
            slots += spare
            probing = true
        }
        // The embedding frontend normalizes the whole window. Avoid biasing it with
        // several seconds of padding, without extending any turn or its evidence.
        var signal = audio
        let count = Int((duration * rate).rounded())
        if count < samples {
            for i in count..<samples { signal[i] = signal[i % count] }
            let valid = Int((duration / step).rounded(.up))
            for slot in slots {
                for i in valid..<frames { mask[slot * frames + i] = mask[slot * frames + i % valid] }
            }
        }
        let waves = MLShapedArray<Float>(scalars: signal + signal + signal, shape: [3, samples])
        let weights = MLShapedArray<Float>(scalars: mask, shape: [3, frames])
        let vectors = try predict(speaker, ["waveform": MLMultiArray(waves), "mask": MLMultiArray(weights)],
                                  output: "embedding", shape: [3, 256])
        // Speaker slots are local to each window. Only the enrolled vector can link two windows.
        func voice(_ index: Int) -> Voice? {
            let values = Array(vectors[index * 256..<(index + 1) * 256])
            guard let embedding = OwnerVoice.normalized(values) else { return nil }
            return Voice(embedding: embedding, spans: turns[index])
        }
        if probing {
            if let first = voice(slots[1]), let second = voice(slots[2]),
               owner?.separate(first.embedding, second.embedding) == true { return [first, second] }
            slots.removeLast(2)
        }
        let result = slots.compactMap(voice)
        guard result.count == slots.count else { throw Failure.model }
        return result
    }
}
