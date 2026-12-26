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
    static func load() throws -> Archive {
        try prepare()
        guard fm.fileExists(atPath: archive.path) else { return Archive() }
        return try JSONDecoder().decode(Archive.self, from: Data(contentsOf: archive))
    }
    static func save(_ value: Archive) throws {
        try JSONEncoder().encode(value).write(to: archive, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func safeCopy(_ source: URL, to destination: URL) throws {
        let bytes = (try source.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard bytes > 0 && bytes <= 25_000_000 else { throw Notice("录音为空或大于 25 MB，请拆分后重试。") }
        try Data(contentsOf: source, options: .mappedIfSafe).write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func stage(_ source: URL, clip: Clip, at stage: URL) throws {
        let data = try JSONEncoder().encode(clip)
        let audio = stage.appendingPathExtension("m4a")
        try safeCopy(source, to: audio)
        do {
            // The JSON file publishes this item to ingest(). Never leave an unindexed copy on failure.
            try data.write(to: stage.appendingPathExtension("json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            try? fm.removeItem(at: audio)
            throw error
        }
    }
}

final class Inbox: NSObject, WCSessionDelegate {
    var received: (@MainActor () -> Void)?
    var sessionInfo: (@MainActor (RecordingSession) -> Void)?
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String:Any]) {
        guard let data = userInfo["recordingSession"] as? Data,
              let record = try? JSONDecoder().decode(RecordingSession.self, from: data), record.valid else { return }
        Task { @MainActor in self.sessionInfo?(record) }
    }
    var status: (@MainActor (String) -> Void)?
    var watchReport: (@MainActor (WatchStatus?) -> Void)?
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let item = WatchStatus.read(applicationContext[WatchStatus.contextKey] as? Data) else { return }
        Task { @MainActor in self.watchReport?(item) }
    }
    func activate() {
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        update(session)
    }
    private func update(_ session: WCSession) {
        let message = session.activationState != .activated ? "连接准备中" :
            !session.isPaired ? "尚未配对手表" : !session.isWatchAppInstalled ? "等待手表安装" : "手表已配对"
        let installed = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
        let latest = installed ? WatchStatus.read(session.receivedApplicationContext[WatchStatus.contextKey] as? Data) : nil
        Task { @MainActor in
            self.status?(message)
            if latest != nil || !installed { self.watchReport?(latest) }
            self.received?()
        }
    }
    func sessionWatchStateDidChange(_ session: WCSession) { update(session) }
    func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.watchReport?(nil); self.status?("正在切换手表") }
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
            let clip = Clip(id: id, start: Date(timeIntervalSince1970: epoch), duration: duration, origin: "Apple Watch")
            try Files.stage(file.fileURL, clip: clip, at: stage)
            Task { @MainActor in self.received?() }
        } catch {
            Task { @MainActor in self.status?("接收失败，请检查存储空间并重试") }
        }
    }
    func acknowledge(_ id: String) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired else { return false }
        WCSession.default.transferUserInfo(["ack": id])
        return true
    }
}
