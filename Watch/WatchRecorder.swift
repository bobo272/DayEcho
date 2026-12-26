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
    @Published private(set) var pendingReports = 0
    @Published private(set) var markCount = 0
    @Published private(set) var markHint: String?
    private var markHintUntil = 0.0
    private let reports = SessionOutbox(file: WatchClip.directory.appending(path: "sessions.json"))
    private var sendingReports = Set<String>()
    private var reportRetry = [UUID: Date]()
    @Published private(set) var level = 0.0
    @Published private(set) var status = "准备就绪"
    @Published var errorMessage: String?

    private var currentSession: RecordingSession?
    private var starting = false
    private var restoringOutbox = false
    private var lastStatus: WatchStatus?
    private var failedStatus: WatchStatus?
    private var protectBattery = true
    private var lastPercent: Int? {
        let value = WKInterfaceDevice.current().batteryLevel
        return (0...1).contains(value) ? Int((value * 100).rounded()) : nil
    }
    private var batteryTooLow: Bool {
        guard protectBattery, let level = lastPercent, level <= 15 else { return false }
        return WKInterfaceDevice.current().batteryState != .charging
    }
    private var continuous = false
    private var engine: AVAudioEngine?
    private var pipeline: AudioPipeline?
    private var observers = [NSObjectProtocol]()
    private var outbox = [UUID: WatchClip]()
    private var retryAfter = [UUID: Date]()
    private var watchdog: Task<Void, Never>?
    private var retryWake: Task<Void, Never>?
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
                restoringOutbox = true
                Task {
                    let clips = await Task.detached(priority: .utility) {
                        files.compactMap { try? WatchClip.recover($0) }
                    }.value
                    for clip in clips where fm.fileExists(atPath: clip.file.path) {
                        outbox[clip.id] = clip
                    }
                    restoringOutbox = false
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
            guard !(await RecordingSpace.shouldPause(at: WatchClip.directory, recording: false)) else {
                status = "空间不足"
                errorMessage = "请先同步录音或清理其他文件，手表至少需要 24 MB 可用空间。"
                return
            }
            self.protectBattery = protect
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            guard !batteryTooLow else {
                WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
                status = "低电量保护"
                errorMessage = "电量已低至 15% 或以下，请充电后再开始录音。"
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
                markCount = 0
                markHint = nil
                currentSession = RecordingSession(startedAt: .now, elapsed: 0, saved: 0, continuous: continuous,
                                                  startPercent: lastPercent, reason: "手动结束",
                                                  batteryOnly: WKInterfaceDevice.current().batteryState == .unplugged)
                recording = true
                UserDefaults.standard.set(true, forKey: activeKey)
                status = continuous ? "连续录音" : "检测人声"
                observeInterruptions(source)
                watchInput()
                publishStatus()
            } catch {
                WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
                detachInput()
                pipeline?.finish()
                status = "未开始"
                errorMessage = "无法启动录音，请检查麦克风，或切换连续录音后重试。"
            }
        }
    }

    func mark() {
        guard recording else { return }
        pipeline?.mark()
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
                if WKInterfaceDevice.current().batteryState != .unplugged {
                    self.currentSession?.batteryOnly = false
                }
                if self.batteryTooLow {
                    self.stop("低电量保护")
                    self.errorMessage = "电量已低至 15% 或以下，录音已停止。"
                    WKInterfaceDevice.current().play(.notification)
                    return
                }
                previous = self.elapsed
                if previous >= nextRetry {
                    nextRetry = previous + 60
                    let needsSpace = await RecordingSpace.shouldPause(at: WatchClip.directory, recording: true)
                    guard !Task.isCancelled, self.recording else { return }
                    if needsSpace {
                        // Do not encode capacity or its derived warning into a session report.
                        self.currentSession = nil
                        self.stop()
                        self.errorMessage = "手表空间不足，已停止录音。请打开 iPhone 上的拾声接收已保存的片段。"
                        WKInterfaceDevice.current().play(.notification)
                        return
                    }
                    if !self.outbox.isEmpty { self.flush() }
                    else { self.publishStatus() }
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
            if markHint != nil, time >= markHintUntil { markHint = nil }
            saved = written
            guard recording else { return }
            detectingSpeech = !continuous && writing
            level = amplitude
            status = continuous ? "连续录音" : (writing ? "正在保存人声" : "检测人声")
        case let .mark(issue):
            guard recording else { return }
            if issue == nil { markCount += 1 }
            markHint = issue ?? "已标记 \(markCount) 处重点"
            markHintUntil = elapsed + 2.5
            WKInterfaceDevice.current().play(issue == nil ? .click : .retry)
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
            // The encoder may still be draining after the microphone stops.
            UserDefaults.standard.removeObject(forKey: activeKey)
            if var summary = currentSession {
                summary.elapsed = elapsed
                summary.saved = saved
                summary.endPercent = lastPercent
                if WKInterfaceDevice.current().batteryState != .unplugged { summary.batteryOnly = false }
                do { try reports.append(summary); syncReports() }
                catch { errorMessage = "未能暂存本次耗电统计，已保存的录音不受影响。" }
            }
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
            let noSpeech = currentSession?.reason == "手动结束" && !continuous && elapsed > 0 && saved == 0
            currentSession = nil
            pipeline = nil
            status = noSpeech ? "未检测到人声" : "录音已停止"
            flush()
        }
    }

    func syncReports() {
        do {
            let waiting = try reports.load()
            pendingReports = waiting.count
            let ids = Set(waiting.map(\.id))
            reportRetry = reportRetry.filter { ids.contains($0.key) }
            guard !waiting.isEmpty, let session, session.activationState == .activated else { return }
            // The system may remove a whole batch before delivering its individual callbacks.
            sendingReports.formUnion(session.outstandingUserInfoTransfers.compactMap { $0.userInfo["reportID"] as? String })
            let available = max(0, 4 - sendingReports.count)
            let requestAck = session.receivedApplicationContext["reportReceipts"] as? Bool == true
            let now = Date()
            let next = waiting.reversed().filter {
                !sendingReports.contains($0.id.uuidString) && (reportRetry[$0.id] ?? .distantPast) <= now
            }
            for item in next.prefix(available) {
                let data = try JSONEncoder().encode(item)
                sendingReports.insert(item.id.uuidString)
                var info: [String: Any] = ["reportID": item.id.uuidString, "recordingSession": data]
                if requestAck { info["requestReportAck"] = true }
                session.transferUserInfo(info)
            }
        } catch { errorMessage = "无法读取待传耗电统计，录音同步不受影响。" }
    }

    private func acknowledgeReport(_ id: UUID) {
        do { try reports.remove(id); syncReports() }
        catch { errorMessage = "统计已同步，暂时无法清理手表副本。" }
    }

    func retry() {
        guard let session else { return }
        if session.activationState == .notActivated { session.activate() }
        retryAfter.removeAll()
        reportRetry.removeAll()
        lastStatus = nil
        failedStatus = nil
        syncReports()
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
        syncReports()
        flush()
    }

    private func publishStatus() {
        guard !restoringOutbox, recording || pipeline == nil, let session,
              session.activationState == .activated else { return }
        let mode: WatchStatus.Mode = recording ? (continuous ? .continuous : .speech) : .idle
        let item = WatchStatus(date: .now, mode: mode, elapsed: recording ? Int(elapsed) : 0,
                               saved: recording ? Int(min(elapsed, saved)) : 0, pending: outbox.count)
        guard item.valid(now: .now), item.shouldPublish(after: lastStatus, failed: failedStatus),
              let data = try? JSONEncoder().encode(item) else { return }
        do {
            try session.updateApplicationContext([WatchStatus.contextKey: data])
            lastStatus = item
            failedStatus = nil
        } catch {
            // Retry on an existing callback. Do not keep waking the watch for a status update.
            failedStatus = item
        }
    }

    /// Files are retained until the phone confirms its own durable copy, even after didFinish.
    private func flush() {
        retryWake?.cancel()
        retryWake = nil
        pending = outbox.count
        publishStatus()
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
        // After stop() the recording watchdog is gone. Retry only while a receipt is outstanding.
        if !recording, let next = retryAfter.values.filter({ $0 > now }).min() {
            retryWake = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(next.timeIntervalSince(now))) } catch { return }
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        }
    }

    private func acknowledge(_ id: UUID) {
        let file = WatchClip.directory.appending(path: id.uuidString + ".m4a")
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            try? FileManager.default.removeItem(at: WatchClip.marksURL(for: id))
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
            syncReports()
            flush()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in syncReports(); flush() }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let raw = transfer.userInfo["reportID"] as? String, let id = UUID(uuidString: raw) else { return }
        let failed = error != nil
        let needsAck = transfer.userInfo["requestReportAck"] as? Bool == true
        Task { @MainActor in
            sendingReports.remove(raw)
            guard !failed else { return }
            guard needsAck else { acknowledgeReport(id); return }
            // Retry on an existing wake. Delivery alone does not mean the phone saved the report.
            reportRetry[id] = Date().addingTimeInterval(900)
            syncReports()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if let raw = userInfo["reportAck"] as? String, let id = UUID(uuidString: raw) {
            Task { @MainActor in acknowledgeReport(id) }
            return
        }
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
