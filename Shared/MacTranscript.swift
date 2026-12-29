#if !os(watchOS)
import Foundation

struct MacTranscript: Decodable {
    struct Segment: Decodable {
        let milliseconds: Int
        let text: String
    }

    let id: UUID
    let segments: [Segment]

    /// Keep exact segment starts and compute UTF-8 offsets after script conversion.
    func preview(for clip: Clip) -> Clip? {
        guard UUID(uuidString: clip.id) == id, clip.canRetryOnline,
              (1...5_000).contains(segments.count) else { return nil }
        var text = ""
        var cues = [TranscriptCue]()
        for segment in segments {
            let part = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard segment.milliseconds > (cues.last?.milliseconds ?? -1),
                  Double(segment.milliseconds) / 1000 < clip.duration,
                  !part.isEmpty, part.utf8.count <= 500_000 - text.utf8.count else { return nil }
            if !text.isEmpty { text.append("\n") }
            cues.append(.init(milliseconds: segment.milliseconds, utf8Offset: text.utf8.count))
            text += part.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? part
        }
        guard text.utf8.count <= 500_000 else { return nil }
        var result = clip
        result.text = text
        result.cues = cues.count > 1 ? cues : nil
        result.problem = nil
        result.pendingNetwork = nil
        return result
    }
}

/// Permission for the exact recording shown in a single review sheet. Never persisted or queued.
@MainActor
final class OneTimeTranscription: Identifiable {
    let id = UUID()
    let clip: Clip
    private let route, consent: UUID
    private(set) var used = false

    static func eligible(_ clip: Clip, waitingForModel: Bool) -> Bool {
        clip.canRetryOnline && clip.restored == nil && UUID(uuidString: clip.id) != nil &&
            (clip.problem != nil || waitingForModel)
    }

    init?(clip: Clip, waitingForModel: Bool, route: UUID, consent: UUID) {
        guard Self.eligible(clip, waitingForModel: waitingForModel) else { return nil }
        self.clip = clip
        self.route = route
        self.consent = consent
    }

    func current(in archive: Archive, activeID: String?, route: UUID, consent: UUID) -> Bool {
        self.route == route && self.consent == consent && activeID != clip.id &&
            archive.clips.first(where: { $0.id == clip.id }) == clip
    }

    func claim(in archive: Archive, activeID: String?, route: UUID, consent: UUID, status: ServiceHealth) -> Bool {
        defer { used = true }
        return !used && status.localWhisper &&
            current(in: archive, activeID: activeID, route: route, consent: consent)
    }
}
#endif
