import AVFoundation
import Foundation
import Speech

enum LocalTranscriber {
    private enum Failure: LocalizedError {
        case invalidFile, noSpeech

        var errorDescription: String? {
            switch self {
            case .invalidFile: return "录音为空或无法读取，请检查原文件"
            case .noSpeech: return "未识别出清晰的人声，请回听原录音"
            }
        }
    }

    private enum Module {
        case speech(SpeechTranscriber), dictation(DictationTranscriber)

        var module: any SpeechModule {
            switch self {
            case .speech(let value): value
            case .dictation(let value): value
            }
        }

        var availability: SpeechModel.Availability {
            get async {
                switch await AssetInventory.status(forModules: [module]) {
                case .installed: .installed
                case .downloading: .downloading
                case .supported: .downloadable
                case .unsupported: .unavailable
                @unknown default: .unavailable
                }
            }
        }
    }

    /// Both modules run on the device. Looking up support never requests an installation.
    private static func resolve() async -> (SpeechModel, Module?) {
        let requested = Locale(identifier: "zh-CN")
        var speech: Module?
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            var preset = SpeechTranscriber.Preset.transcription
            preset.attributeOptions.insert(.audioTimeRange)
            speech = .speech(SpeechTranscriber(locale: locale, preset: preset))
        }
        let primary = await speech?.availability ?? .unavailable
        if primary == .installed {
            return (SpeechModel(engine: .speech, availability: primary), speech)
        }
        var dictation: Module?
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            dictation = .dictation(DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation))
        }
        let model = SpeechModel.choose(speech: primary, dictation: await dictation?.availability ?? .unavailable)
        return (model, model.engine == .speech ? speech : dictation)
    }

    static func check() async -> SpeechModel { await resolve().0 }

    // Only the explicit download action creates an installation request.
    static func prepare(progress: @MainActor @Sendable (Progress) -> Void) async throws {
        let (model, source) = await resolve()
        try Task.checkCancellation()
        guard let source, model.availability != .unavailable else { throw SpeechModel.Blocked(model: model) }
        if model.ready { return }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [source.module]) {
            await progress(request.progress)
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await request.downloadAndInstall()
            } onCancel: {
                request.progress.cancel()
            }
        }
        try Task.checkCancellation()
        let installed = await check()
        guard installed.ready else { throw SpeechModel.Blocked(model: installed) }
    }

    static func transcribe(_ file: URL, progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> IndexedTranscript {
        try Task.checkCancellation()
        let (model, source) = await resolve()
        try Task.checkCancellation()
        guard model.ready, let source else { throw SpeechModel.Blocked(model: model) }
        let analyzer = SpeechAnalyzer(modules: [source.module])
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                guard file.isFileURL, let audio = try? AVAudioFile(forReading: file), audio.length > 0
                else { throw Failure.invalidFile }
                switch source {
                case .speech(let engine):
                    return try await collect(engine.results, analyzer, audio, progress, text: \.text)
                case .dictation(let engine):
                    return try await collect(engine.results, analyzer, audio, progress, text: \.text)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func collect<S: AsyncSequence>(_ results: S, _ analyzer: SpeechAnalyzer, _ audio: AVAudioFile,
                                                  _ progress: @MainActor @Sendable (Double) -> Void,
                                                  text: KeyPath<S.Element, AttributedString>) async throws -> IndexedTranscript
    where S.Element: SpeechModuleResult {
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
        var transcript = IndexedTranscript()
        var last = 0.0
        for try await result in results {
            try Task.checkCancellation()
            guard result.isFinal else { continue }
            try transcript.append(result[keyPath: text], fallback: result.range.start.seconds)
            let fraction = result.range.end.seconds / duration
            if duration >= 60, fraction.isFinite, fraction >= last + 0.01, last < 0.99 {
                last = min(0.99, fraction)
                await progress(last)
            }
        }
        try Task.checkCancellation()
        transcript.finish(duration: duration)
        guard !transcript.text.isEmpty else { throw Failure.noSpeech }
        return transcript
    }
}

extension IndexedTranscript {
    mutating func append(_ value: AttributedString, fallback: TimeInterval) throws {
        for run in value.runs {
            try Task.checkCancellation()
            append(String(value[run.range].characters), at: run.audioTimeRange?.start.seconds ?? fallback)
        }
    }
}
