import AVFoundation
import Foundation
import Speech

enum LocalTranscriber {
    private enum Failure: LocalizedError {
        case unsupported, needsDownload, downloading, invalidFile, noSpeech

        var errorDescription: String? {
            switch self {
            case .unsupported: return "此设备暂不支持本地普通话转写"
            case .needsDownload: return "请先下载普通话语音模型"
            case .downloading: return "普通话模型正在下载，稍后重试"
            case .invalidFile: return "录音为空或无法读取，请检查原文件"
            case .noSpeech: return "未识别出清晰的人声，请回听原录音"
            }
        }
    }

    private static func module() async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN"))
        else { throw Failure.unsupported }
        return SpeechTranscriber(locale: locale, preset: .transcription)
    }

    private static func requireInstalled(_ module: SpeechTranscriber) async throws {
        try Task.checkCancellation()
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return
        case .downloading: throw Failure.downloading
        case .supported: throw Failure.needsDownload
        case .unsupported: throw Failure.unsupported
        @unknown default: throw Failure.unsupported
        }
    }

    static func check() async -> String {
        do {
            try await requireInstalled(module())
            return "普通话模型已就绪，可离线转写"
        } catch {
            return error.localizedDescription
        }
    }

    // Only the explicit download action creates an installation request.
    static func prepare() async throws {
        let transcriber = try await module()
        try Task.checkCancellation()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await request.downloadAndInstall()
            } onCancel: {
                request.progress.cancel()
            }
        }
        try await requireInstalled(transcriber)
    }

    static func transcribe(_ file: URL) async throws -> String {
        try Task.checkCancellation()
        let transcriber = try await module()
        try await requireInstalled(transcriber)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                guard file.isFileURL, let audio = try? AVAudioFile(forReading: file), audio.length > 0
                else { throw Failure.invalidFile }
                let results = transcriber.results
                try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
                var transcript = ""
                for try await result in results {
                    try Task.checkCancellation()
                    if result.isFinal { transcript.append(contentsOf: result.text.characters) }
                }
                try Task.checkCancellation()
                let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw Failure.noSpeech }
                return text
            } catch {
                if Task.isCancelled { throw CancellationError() }
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
