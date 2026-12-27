import Foundation
import WatchConnectivity
import AVFoundation

enum Files {
    static let fm = FileManager.default
    static let root = URL.applicationSupportDirectory.appending(path: "DayEcho", directoryHint: .isDirectory)
    static let archive = root.appending(path: "timeline.json")
    static let incoming = root.appending(path: "Incoming", directoryHint: .isDirectory)
    static func audio(_ id: String) -> URL { root.appending(path: id + ".m4a") }
    static func prepare() throws {
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        var folder = root
        var attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        try folder.setResourceValues(attrs)
    }
    static func load(allowNew: Bool) throws -> Archive {
        try prepare()
        return try JournalIndex.read(archive, allowNew: allowNew)
    }
    static func save(_ value: Archive) throws {
        try save(encoded: JSONEncoder().encode(value))
    }
    static func save(encoded data: Data) throws {
        try data.write(to: archive, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func safeCopy(_ source: URL, to destination: URL) throws {
        var file = source
        file.removeAllCachedResourceValues()
        let bytes = (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard bytes > 0 && bytes <= 25_000_000 else { throw Notice("录音为空或大于 25 MB，请拆分后重试。") }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count == bytes else { throw Notice("复制时录音发生了变化，请重试。") }
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func stage(_ source: URL, clip: Clip, at stage: URL) throws {
        let record = StagedRecording(clip, consent: RecordingConsent.current())
        let pending = stage.appendingPathExtension("pending")
        let audio = stage.appendingPathExtension("m4a")
        let index = stage.appendingPathExtension("json")
        guard ![pending, audio, index].contains(where: { fm.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileWriteFileExists)
        }
        // Publish the index only after the atomic audio copy. A restart can finish this rename.
        try JSONEncoder().encode(record).write(to: pending, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        do {
            try safeCopy(source, to: audio)
            try fm.moveItem(at: pending, to: index)
        } catch {
            // Keep the identity if the file cannot be removed.
            try AudioCopies.removeIfPresent(audio)
            try AudioCopies.removeIfPresent(pending)
            throw error
        }
    }
}

final class Inbox: NSObject, WCSessionDelegate {
    var received: (@MainActor () -> Void)?
    var sessionInfo: (@MainActor (RecordingSession) -> Bool)?
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String:Any]) {
        guard let data = userInfo["recordingSession"] as? Data,
              let record = try? JSONDecoder().decode(RecordingSession.self, from: data), record.valid else { return }
        let requested = userInfo["requestReportAck"] as? Bool == true &&
            userInfo["reportID"] as? String == record.id.uuidString
        Task { @MainActor in
            guard self.sessionInfo?(record) == true, requested,
                  session.activationState == .activated, session.isPaired else { return }
            session.transferUserInfo(["reportAck": record.id.uuidString])
        }
    }
    var status: (@MainActor (WatchConnection) -> Void)?
    var watchReport: (@MainActor (WatchStatus?) -> Void)?
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let item = WatchStatus.read(applicationContext[WatchStatus.contextKey] as? Data) else { return }
        Task { @MainActor in self.watchReport?(item) }
    }
    @MainActor func activate() {
        guard WCSession.isSupported() else { status?(.unsupported); return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor func recheck() {
        guard WCSession.isSupported() else { status?(.unsupported); return }
        let session = WCSession.default
        if session.activationState == .notActivated {
            status?(.starting)
            activate()
        } else {
            status?(connection(session))
        }
    }

    private func connection(_ session: WCSession) -> WatchConnection {
        guard session.activationState == .activated else {
            return session.activationState == .inactive ? .switching : .starting
        }
        return .active(paired: session.isPaired, installed: session.isWatchAppInstalled)
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        update(session, failed: error != nil)
    }
    private func update(_ session: WCSession, failed: Bool = false) {
        let state = failed ? WatchConnection.failed : connection(session)
        let installed = state == .installed
        if installed, session.applicationContext["reportReceipts"] as? Bool != true {
            var context = session.applicationContext
            context["reportReceipts"] = true
            try? session.updateApplicationContext(context)
        }
        let latest = installed ? WatchStatus.read(session.receivedApplicationContext[WatchStatus.contextKey] as? Data) : nil
        Task { @MainActor in
            self.status?(state)
            if latest != nil || !installed { self.watchReport?(latest) }
            self.received?()
        }
    }
    func sessionWatchStateDidChange(_ session: WCSession) { update(session) }
    func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.watchReport?(nil); self.status?(.switching) }
    }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    // The OS removes fileURL when this delegate method returns. Stage both files synchronously.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let info = file.metadata, let raw = info["id"] as? String,
              let id = UUID(uuidString: raw)?.uuidString, let epoch = info["startedAt"] as? Double,
              epoch.isFinite, epoch > 0, let duration = info["duration"] as? Double,
              duration.isFinite, duration > 0 else { return }
        do {
            try Files.prepare()
            let stage = Files.incoming.appending(path: UUID().uuidString)
            let marks = AudioMarks.valid(info[AudioMarks.key] as? [Int], duration: duration)
            let clip = Clip(id: id, start: Date(timeIntervalSince1970: epoch), duration: duration, origin: "Apple Watch",
                            marks: marks.isEmpty ? nil : marks,
                            previousClipID: AudioLink.read(info[AudioLink.key], for: id))
            try Files.stage(file.fileURL, clip: clip, at: stage)
            let current = connection(session)
            Task { @MainActor in self.status?(current); self.received?() }
        } catch {
            Task { @MainActor in self.status?(.storage) }
        }
    }
    func acknowledge(_ id: String) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired else { return false }
        WCSession.default.transferUserInfo(["ack": id])
        return true
    }
}
