import AVFoundation
import Combine
import WatchConnectivity
import WatchKit

@MainActor
final class WatchRecorder: NSObject, ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var detectingSpeech = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var saved: TimeInterval = 0
    @Published private(set) var pending = 0
    @Published private(set) var level = 0.0
    @Published private(set) var status = "准备就绪"
    @Published var errorMessage: String?

    private var currentSession: RecordingSession?
    private var starting = false
    private var protectBattery = true
    private var lastPercent: Int? {
        let value = WKInterfaceDevice.current().batteryLevel
        return value < 0 ? nil : Int((value * 100).rounded())
    }
    private var continuous = false
    private var engine: AVAudioEngine?
    private var pipeline: AudioPipeline?
    private var observers = [NSObjectProtocol]()
    private var outbox = [UUID: WatchClip]()
    private var retryAfter = [UUID: Date]()
    private var watchdog: Task<Void, Never>?
    private let activeKey = "DayEchoRecordingInProgress"
    private let session = WCSession.isSupported() ? WCSession.default : nil

    override init() {
        super.init()
        if UserDefaults.standard.bool(forKey: activeKey) {
            UserDefaults.standard.removeObject(forKey: activeKey)
            errorMessage = "上次录音意外结束，最后一段可能不完整。请手动重新开始。"
        }
        do {
            let fm = FileManager.default
            var directory = WatchClip.directory
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "m4a" }
            if !files.isEmpty {
                Task {
                    let clips = await Task.detached(priority: .utility) {
                        files.compactMap { try? WatchClip.recover($0) }
                    }.value
                    for clip in clips where fm.fileExists(atPath: clip.file.path) {
                        outbox[clip.id] = clip
                    }
                    if clips.count != files.count { errorMessage = "有未完整保存的片段，已保留在手表。" }
                    flush()
                }
            }
        } catch {
            errorMessage = "无法读取录音目录，请检查可用空间。"
        }
        session?.delegate = self
        session?.activate()
    }

    func start(continuous: Bool = false, protect: Bool = true) {
        guard !starting, pipeline == nil else { return }
        starting = true
        errorMessage = nil
        status = "正在准备"
        Task { [self] in
            defer { starting = false }
            guard await AVAudioApplication.requestRecordPermission() else {
                status = "未授权"
                errorMessage = "请在隐私设置中允许访问麦克风。"
                return
            }
            do {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.record, mode: .default)
                try audio.setActive(true)
                let source = AVAudioEngine()
                let input = source.inputNode
                let capture = try AudioPipeline(input: input.outputFormat(forBus: 0), continuous: continuous) { [weak self] event in
                    DispatchQueue.main.async { [weak self] in self?.handle(event) }
                }
                try capture.install(on: input)
                engine = source
                pipeline = capture
                try source.start()
                self.continuous = continuous
                elapsed = 0
                saved = 0
                self.protectBattery = protect
                WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
                currentSession = RecordingSession(startedAt: .now, elapsed: 0, saved: 0, continuous: continuous,
                                                  startPercent: lastPercent, reason: "手动结束")
                recording = true
                UserDefaults.standard.set(true, forKey: activeKey)
                status = continuous ? "连续录音" : "检测人声"
                observeInterruptions(source)
                watchInput()
            } catch {
                detachInput()
                pipeline?.finish()
                status = "未开始"
                errorMessage = "无法启动录音，请检查麦克风，或切换连续录音后重试。"
            }
        }
    }

    func stop(_ reason: String = "手动结束") {
        guard recording else { return }
        currentSession?.reason = reason
        detachInput()
        status = "正在保存"
        pipeline?.finish()
    }

    private func detachInput() {
        watchdog?.cancel()
        watchdog = nil
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false)
        recording = false
        UserDefaults.standard.removeObject(forKey: activeKey)
        detectingSpeech = false
        level = 0
    }

    /// A stalled engine produces no callbacks, so check the sample clock independently.
    private func watchInput() {
        watchdog = Task { [weak self] in
            var previous: TimeInterval = 0
            var nextRetry: TimeInterval = 60
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self, self.recording else { return }
                guard self.engine?.isRunning == true, self.elapsed > previous else {
                    self.stop("音频断流")
                    self.errorMessage = "麦克风已停止，请重新开始。"
                    WKInterfaceDevice.current().play(.failure)
                    return
                }
                if self.protectBattery, let level = self.lastPercent, level <= 15,
                   WKInterfaceDevice.current().batteryState != .charging {
                    self.stop("低电量保护")
                    self.errorMessage = "电量已低至 15% 或以下，录音已停止。"
                    WKInterfaceDevice.current().play(.notification)
                    return
                }
                previous = self.elapsed
                if previous >= nextRetry {
                    nextRetry = previous + 60
                    if !self.outbox.isEmpty { self.flush() }
                }
            }
        }
    }

    private func observeInterruptions(_ source: AVAudioEngine) {
        let center = NotificationCenter.default
        let notices: [Notification.Name] = [
            AVAudioSession.interruptionNotification,
            AVAudioSession.mediaServicesWereResetNotification,
            .AVAudioEngineConfigurationChange
        ]
        observers = notices.map { name in
            center.addObserver(forName: name, object: name == .AVAudioEngineConfigurationChange ? source : nil,
                               queue: .main) { [weak self, weak source] note in
                if name == AVAudioSession.interruptionNotification,
                   let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   kind != AVAudioSession.InterruptionType.began.rawValue { return }
                Task { @MainActor [weak self, weak source] in
                    guard let self, let source, self.engine === source, self.recording else { return }
                    self.stop("系统中断")
                    self.errorMessage = "录音被系统中断，请重新点按开始。"
                    WKInterfaceDevice.current().play(.failure)
                }
            }
        }
    }

    private func handle(_ event: AudioPipeline.Event) {
        switch event {
        case let .progress(time, written, writing, amplitude):
            elapsed = time
            saved = written
            guard recording else { return }
            detectingSpeech = !continuous && writing
            level = amplitude
            status = continuous ? "连续录音" : (writing ? "正在保存人声" : "检测人声")
        case let .closed(clip):
            outbox[clip.id] = clip
            pending = outbox.count
            flush()
        case let .failure(reason):
            currentSession?.reason = "录音异常"
            detachInput()
            errorMessage = reason
            WKInterfaceDevice.current().play(.failure)
        case .finished:
            if var summary = currentSession {
                summary.elapsed = elapsed
                summary.saved = saved
                summary.endPercent = lastPercent
                if let data = try? JSONEncoder().encode(summary), session?.activationState == .activated {
                    session?.transferUserInfo(["recordingSession": data])
                }
            }
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
            currentSession = nil
            pipeline = nil
            status = "录音已停止"
            flush()
        }
    }

    func retry() {
        guard let session else { return }
        if session.activationState == .notActivated { session.activate() }
        retryAfter.removeAll()
        flush()
    }

    func handleConnectivityWake() async {
        guard let session else { return }
        if session.activationState == .notActivated { session.activate() }
        for _ in 0..<80 {
            if Task.isCancelled { return }
            if session.activationState == .activated && !session.hasContentPending { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        await Task.yield()
        flush()
    }

    /// Files are retained until the phone confirms its own durable copy, even after didFinish.
    private func flush() {
        pending = outbox.count
        guard !outbox.isEmpty, let session, session.activationState == .activated else { return }
        let busy = Set(session.outstandingFileTransfers.compactMap { $0.file.metadata?["id"] as? String })
        let now = Date()
        let available = max(0, 8 - busy.count)
        guard available > 0 else { return }
        let candidates = outbox.values.filter { clip in
            !busy.contains(clip.id.uuidString) && (retryAfter[clip.id] ?? .distantPast) <= now
        }.sorted { $0.startedAt < $1.startedAt }
        for clip in candidates.prefix(available) {
            retryAfter[clip.id] = now.addingTimeInterval(900)
            session.transferFile(clip.file, metadata: clip.metadata)
        }
    }

    private func acknowledge(_ id: UUID) {
        let file = WatchClip.directory.appending(path: id.uuidString + ".m4a")
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            outbox[id] = nil
            retryAfter[id] = nil
            flush()
        } catch {
            errorMessage = "手机已接收，但手表副本暂时无法清除。"
        }
    }
}

extension WatchRecorder: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let failed = error != nil
        Task { @MainActor in
            if failed { errorMessage = "手机连接尚未激活，录音将暂存在手表。" }
            flush()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in flush() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let value = userInfo["ack"] as? String, let id = UUID(uuidString: value) else { return }
        Task { @MainActor in acknowledge(id) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard let value = fileTransfer.file.metadata?["id"] as? String, let id = UUID(uuidString: value) else { return }
        let failed = error != nil
        Task { @MainActor in
            if outbox[id] != nil {
                retryAfter[id] = Date().addingTimeInterval(failed ? 120 : 900)
                if failed { errorMessage = "片段已保存在手表，可稍后重试同步。" }
            }
            flush()
        }
    }
}
