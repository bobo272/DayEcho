import AVFoundation
import Combine
import WatchConnectivity
import WatchKit

@MainActor
final class WatchRecorder: NSObject, ObservableObject {
    @Published private(set) var recording = false
    private(set) var limit: RecordingLimit = .manual
    private(set) var keepsMarkedAudio = false
    private var meterMode: RecordingMeter.Mode = .background
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var saved: TimeInterval = 0
    @Published private(set) var pending = 0
    @Published private(set) var pendingReports = 0
    @Published private(set) var markCount = 0
    @Published private(set) var markHint: String?
    private var markHintUntil = 0.0
    private let reports = SessionOutbox(file: WatchClip.directory.appending(path: "sessions.json"))
    private var reportDelivery = WatchDelivery(limit: 4)
    @Published private(set) var syncDelayed = false
    @Published private(set) var connectionPending = false
    @Published private(set) var level = 0.0
    @Published private(set) var status = "准备就绪"
    @Published var errorMessage: String?

    private var currentSession: RecordingSession?
    @Published private var preparation: Task<Void, Never>?
    var starting: Bool { preparation != nil }
    var saving: Bool { !recording && pipeline != nil }
    @Published private(set) var restoringOutbox = false
    @Published private(set) var directoryUnavailable = false
    @Published private var unreadableFiles = Set<URL>()
    var unreadable: Int { unreadableFiles.count }
    var needsReview: Bool { directoryUnavailable || unreadable > 0 }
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
    private var outbox = RecordingOutbox<WatchClip>(start: \.startedAt)
    private var audioDelivery = WatchDelivery(limit: 8)
    private var wakeAt: Date?
    private var watchdog: Task<Void, Never>?
    private var retryWake: Task<Void, Never>?
    private let activeKey = "DayEchoRecordingInProgress"
    private let session = WCSession.isSupported() ? WCSession.default : nil

    override init() {
        super.init()
        if UserDefaults.standard.bool(forKey: activeKey) {
            UserDefaults.standard.removeObject(forKey: activeKey)
            status = "上次意外中断"
            errorMessage = "上次录音意外结束，最后一段可能不完整。请手动重新开始。"
        }
        loadOutbox()
        session?.delegate = self
        session?.activate()
    }

    private func finishRecovery(_ restored: [(file: URL, clip: WatchClip?)]) {
        // A receipt can arrive while AVAudioFile is reopening the previous session.
        var damaged = Set<URL>()
        for entry in restored where FileManager.default.fileExists(atPath: entry.file.path) {
            if let clip = entry.clip { outbox[clip.id] = clip }
            else { damaged.insert(entry.file) }
        }
        unreadableFiles = damaged
        restoringOutbox = false
        if !damaged.isEmpty && errorMessage == nil {
            errorMessage = "有片段暂时无法读取。原件已保留，可在「记录与同步」重新检查。"
        }
    }

    private func loadOutbox() {
        guard !starting, pipeline == nil, !restoringOutbox else { return }
        do {
            let fm = FileManager.default
            var directory = WatchClip.directory
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "m4a" }
            directoryUnavailable = false
            recover(files)
        } catch {
            directoryUnavailable = true
            if errorMessage == nil {
                errorMessage = "暂时无法打开录音目录。请检查手表可用空间，再到「记录与同步」重新检查。"
            }
        }
    }

    private func recover(_ files: [URL]) {
        guard !restoringOutbox, !files.isEmpty else { return }
        restoringOutbox = true
        Task {
            let restored = await Task.detached(priority: .utility) {
                files.map { file in
                    autoreleasepool { (file: file, clip: try? WatchClip.recover(file)) }
                }
            }.value
            finishRecovery(restored)
            flush()
        }
    }

    func recheckUnreadable() {
        if directoryUnavailable {
            loadOutbox()
            if !directoryUnavailable { resumeSync() }
        } else {
            // A directory rescan could try to transfer a still-open recording.
            recover(Array(unreadableFiles))
        }
    }

    func start(continuous: Bool = false, protect: Bool = true, limit: RecordingLimit = .manual,
               keepMarkedAudio: Bool = false) {
        guard !starting, pipeline == nil else { return }
        if directoryUnavailable {
            loadOutbox()
            guard !directoryUnavailable else { return }
        }
        errorMessage = nil
        status = "正在准备"
        preparation = RecordingPreparation.check(
            permission: { await AVAudioApplication.requestRecordPermission() },
            lowSpace: { await RecordingSpace.shouldPause(at: WatchClip.directory, recording: false) }
        ) { [weak self] result in
            guard let self else { return }
            defer { preparation = nil }
            switch result {
            case .denied:
                status = "未授权"
                errorMessage = "请在隐私设置中允许访问麦克风。"
                return
            case .lowSpace:
                status = "空间不足"
                errorMessage = "请先同步录音或清理其他文件，手表至少需要 24 MB 可用空间。"
                return
            case .ready: break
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
                let capture = try AudioPipeline(input: input.outputFormat(forBus: 0), continuous: continuous,
                                                limit: limit, keepMarkedAudio: keepMarkedAudio) { [weak self] event in
                    DispatchQueue.main.async { [weak self] in self?.handle(event) }
                }
                capture.setMeterMode(meterMode)
                try capture.install(on: input)
                engine = source
                pipeline = capture
                try source.start()
                self.continuous = continuous
                self.limit = limit
                elapsed = 0
                saved = 0
                markCount = 0
                markHint = nil
                currentSession = RecordingSession(startedAt: .now, elapsed: 0, saved: 0, continuous: continuous,
                                                  startPercent: lastPercent, reason: "手动结束",
                                                  batteryOnly: WKInterfaceDevice.current().batteryState == .unplugged)
                keepsMarkedAudio = !continuous && keepMarkedAudio
                recording = true
                scheduleRetry()
                UserDefaults.standard.set(true, forKey: activeKey)
                status = RecordingDisplay.status(continuous: continuous, writing: false)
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

    func setMeterMode(_ mode: RecordingMeter.Mode) {
        guard mode != meterMode else { return }
        meterMode = mode
        pipeline?.setMeterMode(mode)
    }

    func mark() {
        guard recording else { return }
        if !continuous {
            markHint = "正在确认重点"
            markHintUntil = elapsed + 2.5
        }
        pipeline?.mark()
    }

    func stop(_ reason: String = "手动结束") {
        if let preparation, !recording {
            preparation.cancel()
            self.preparation = nil
            status = "已取消"
            return
        }
        guard recording else { return }
        currentSession?.finish(reason)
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
                    if self.pendingReports > 0 { self.syncReports() }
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
            if saved != written { saved = written }
            guard recording else { return }
            if level != amplitude { level = amplitude }
            let next = RecordingDisplay.status(continuous: continuous, writing: writing)
            if status != next { status = next }
        case let .mark(issue):
            guard recording else { return }
            if issue == nil { markCount += 1 }
            markHint = issue ?? (keepsMarkedAudio ? "已留原声 · \(markCount) 处" : "已标记 \(markCount) 处重点")
            markHintUntil = elapsed + 2.5
            WKInterfaceDevice.current().play(issue == nil ? .click : .retry)
        case let .closed(clip):
            outbox[clip.id] = clip
            pending = outbox.count
            flush()
        case let .failure(reason):
            currentSession?.finish("录音异常")
            detachInput()
            status = "正在保存"
            errorMessage = reason
            WKInterfaceDevice.current().play(.failure)
        case .limitReached:
            guard recording else { return }
            stop("到时停止")
            WKInterfaceDevice.current().play(.stop)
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
            let timed = currentSession?.reason == "到时停止"
            let noSpeech = (timed || currentSession?.reason == "手动结束") && !continuous && elapsed > 0 && saved == 0
            if let summary = currentSession, let stopped = summary.interruptionDetectedAt {
                status = summary.reason + " · " + Clock.time(stopped)
            } else {
                status = noSpeech ? "未检测到人声" : (timed ? "已到设定时长" : "录音已停止")
            }
            currentSession = nil
            pipeline = nil
            flush()
        }
    }

    func resumeSync() {
        guard let session else { return }
        if session.activationState == .notActivated { session.activate() }
        syncReports()
        flush()
    }

    private func syncReports() {
        guard !directoryUnavailable else { return }
        defer { scheduleRetry() }
        do {
            let waiting = try reports.load()
            if pendingReports != waiting.count { pendingReports = waiting.count }
            reportDelivery.retain(Set(waiting.map(\.id)))
            guard !waiting.isEmpty, let session, session.activationState == .activated else { return }
            let active = Set(session.outstandingUserInfoTransfers.compactMap {
                ($0.userInfo["reportID"] as? String).flatMap(UUID.init(uuidString:))
            })
            let requestAck = session.receivedApplicationContext["reportReceipts"] as? Bool == true
            let next = reportDelivery.reserve(waiting.reversed().map(\.id), outstanding: active, now: Date())
            for id in next {
                guard let item = waiting.first(where: { $0.id == id }) else { continue }
                let data = try JSONEncoder().encode(item)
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
        audioDelivery = WatchDelivery(limit: 8)
        reportDelivery = WatchDelivery(limit: 4)
        lastStatus = nil
        failedStatus = nil
        resumeSync()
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
        guard !directoryUnavailable, !restoringOutbox, recording || pipeline == nil, let session,
              session.activationState == .activated else { return }
        let mode: WatchStatus.Mode = recording ? (continuous ? .continuous : .speech) : .idle
        let item = WatchStatus(date: .now, mode: mode, elapsed: recording ? Int(elapsed) : 0,
                               saved: recording ? Int(min(elapsed, saved)) : 0, pending: outbox.count,
                               unreadable: unreadable > 0 ? unreadable : nil)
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
        defer { scheduleRetry() }
        if pending != outbox.count { pending = outbox.count }
        publishStatus()
        guard !outbox.isEmpty, let session, session.activationState == .activated else { return }
        let busy = Set(session.outstandingFileTransfers.compactMap {
            ($0.file.metadata?["id"] as? String).flatMap(UUID.init(uuidString:))
        })
        let next = audioDelivery.reserve(outbox.oldestFirst(), outstanding: busy, now: Date())
        for id in next {
            if let clip = outbox[id] { session.transferFile(clip.file, metadata: clip.metadata) }
        }
    }

    /// Reuse the recording watchdog during capture. One cancellable delay covers both queues
    /// while the app can run. On resume, recheck deadlines without bypassing the backoff.
    private func scheduleRetry() {
        let delayed = audioDelivery.hasFailure || reportDelivery.hasFailure
        if delayed != syncDelayed { syncDelayed = delayed }
        let now = Date()
        let canWait = !recording && session?.activationState == .activated
        let next = canWait ? [audioDelivery.next(after: now), reportDelivery.next(after: now)]
            .compactMap { $0 }.min() : nil
        guard next != wakeAt else { return }
        retryWake?.cancel()
        retryWake = nil
        wakeAt = next
        guard let next else { return }
        retryWake = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(next.timeIntervalSince(now))) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.wakeAt = nil
            self.retryWake = nil
            self.resumeSync()
        }
    }

    private func acknowledge(_ id: UUID) {
        let file = WatchClip.directory.appending(path: id.uuidString + ".m4a")
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            try? FileManager.default.removeItem(at: WatchClip.marksURL(for: id))
            if unreadableFiles.contains(file) { unreadableFiles.remove(file) }
            outbox[id] = nil
            audioDelivery.forget(id)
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
            connectionPending = failed || session.activationState != .activated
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
            reportDelivery.finished(id, failed: failed, now: Date())
            if !failed && !needsAck { acknowledgeReport(id); return }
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
                audioDelivery.finished(id, failed: failed, now: Date())
            }
            flush()
        }
    }
}
