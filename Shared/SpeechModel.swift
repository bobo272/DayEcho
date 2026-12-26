import Foundation

struct SpeechModel: Equatable, Sendable {
    enum Engine: Sendable { case speech, dictation }
    enum Availability: Int, Sendable { case unavailable, downloadable, downloading, installed }
    let engine: Engine
    let availability: Availability
    var ready: Bool { availability == .installed }

    /// Reuse an installed model before asking for another download. Prefer long-form speech on ties.
    static func choose(speech: Availability, dictation: Availability) -> SpeechModel {
        if dictation.rawValue > speech.rawValue { return .init(engine: .dictation, availability: dictation) }
        return .init(engine: .speech, availability: speech)
    }

    var label: String {
        switch availability {
        case .unavailable: return "此设备暂不支持本地普通话转写"
        case .downloadable: return "普通话模型待下载"
        case .downloading: return "普通话模型正在下载"
        case .installed: return engine == .speech ? "普通话模型已就绪，可离线转写" : "普通话听写已就绪，可离线转写"
        }
    }

    struct Blocked: LocalizedError {
        let model: SpeechModel
        var errorDescription: String? { model.label }
    }
}

extension Clip {
    var awaitingTranscript: Bool { hasAudio && problem == nil && !ready }
    func waitingLocally(uploading: Bool) -> Bool {
        awaitingTranscript && !canUpload(enabled: uploading)
    }
}

extension Archive {
    /// Older releases saved a missing model as an error on each file. Clear only these exact
    /// device errors, never a failed recording, a cloud request or a manually supplied transcript.
    @discardableResult
    mutating func resumeLocalModelFailures() -> Int {
        let legacy: Set<String> = [
            "请先下载普通话语音模型", "普通话模型正在下载，稍后重试", "此设备暂不支持本地普通话转写"
        ]
        var count = 0
        for i in clips.indices {
            guard let error = clips[i].problem, legacy.contains(error), !clips[i].ready,
                  clips[i].hasAudio, clips[i].cloudAllowed != true, clips[i].pendingNetwork != true else { continue }
            clips[i].problem = nil
            count += 1
        }
        return count
    }
}
