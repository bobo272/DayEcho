#if !os(watchOS)
import Foundation

/// Only recordings started and received during the same uninterrupted opt-in are eligible.
struct RecordingConsent: Codable, Equatable {
    private static let key = "watchAudioOptIn"
    let id: UUID
    let started: Date

    static func current(in defaults: UserDefaults = .standard) -> Self? {
        guard defaults.bool(forKey: "audio"), let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    // Written only by JournalStore. The WatchConnectivity queue may read while a transfer arrives.
    static func update(_ enabled: Bool, at date: Date = .now, in defaults: UserDefaults = .standard) {
        guard enabled else {
            defaults.set(false, forKey: "audio")
            defaults.removeObject(forKey: key)
            return
        }
        if current(in: defaults) != nil { return }
        let consent = Self(id: UUID(), started: date)
        guard let data = try? JSONEncoder().encode(consent) else { return }
        defaults.set(data, forKey: key)
        defaults.set(true, forKey: "audio")
    }

    func stamp(for start: Date, received: Date = .now) -> UUID? {
        guard start >= started, start <= received else { return nil }
        return id
    }
}

/// Keep the opt-in stamp in the transient inbox only. Older readers can still decode a Clip.
struct StagedRecording: Codable {
    private enum CodingKeys: String, CodingKey { case receivedConsent }
    let row: Clip
    let receivedConsent: UUID?

    init(_ clip: Clip, consent: RecordingConsent?, received: Date = .now) {
        row = clip
        receivedConsent = consent?.stamp(for: clip.start, received: received)
    }

    func authorized(by current: RecordingConsent?) -> Bool {
        guard let current, let receivedConsent else { return false }
        return current.id == receivedConsent && row.start >= current.started
    }

    init(from decoder: Decoder) throws {
        row = try Clip(from: decoder)
        let extra = try decoder.container(keyedBy: CodingKeys.self)
        receivedConsent = try? extra.decode(UUID.self, forKey: .receivedConsent)
    }

    func encode(to encoder: Encoder) throws {
        try row.encode(to: encoder)
        var extra = encoder.container(keyedBy: CodingKeys.self)
        try extra.encodeIfPresent(receivedConsent, forKey: .receivedConsent)
    }
}
#endif
