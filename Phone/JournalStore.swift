import SwiftUI
import AVFoundation
import BackgroundTasks

@MainActor
final class JournalStore: ObservableObject {
    private(set) var archiveRevision: UInt = 0
    @Published var archive = Archive() {
        didSet {
            archiveRevision &+= 1
            cachedTimeline = nil
            transcriptHistory = nil
            incomingHistory = nil
        }
    }
    @Published var day = Date.now
    @Published private(set) var lastManualInsert: String?
    private var lastToday = Clock.day(.now)
    func checkDay(_ now: Date = .now) {
        let current = Clock.day(now)
        if key == lastToday && current != lastToday { day = now }
        lastToday = current
    }
    @Published var message: String?
    @Published private(set) var draft: NoteDraft?
    private let draftStore = NoteDraftStore(file: Files.root.appending(path: "note-draft.json"))
    private(set) var canStoreDraft = false
    @Published private(set) var watchConnection = WatchConnection.starting
    var watch: String { watchConnection.rawValue }
    func checkWatch() {
        guard !demo, ready else { return }
        inbox.recheck()
    }
    @Published private var lastReport: WatchStatus?
    var watchReport: WatchStatus? {
        guard !demo, let lastReport, lastReport.valid(now: .now) else { return nil }
        return lastReport
    }
    @Published var activeID: String?
    @Published var writingDay: String?
    @Published private(set) var retrievingResult = false
    @Published var service: Pairing?
    @Published private(set) var localModel: SpeechModel?
    @Published private(set) var preparingModel = false
    @Published private(set) var modelProgress: Progress?
    @Published private(set) var modelIssue: String?
    @Published private(set) var transcriptProgress: Double?
    private var modelRequest: Task<Void, Never>?
    private var modelRevision = UUID()
    var waitingForModel: Bool { localModel?.ready == false }
    var model: String {
        if preparingModel { return "正在准备普通话模型" }
        return localModel?.label ?? "检查普通话模型…"
    }
    @Published var demo = false {
        didSet { if demo { processing.cancel() } else { enqueue() } }
    }
    @Published var tab = 0
    @Published var health: Gateway.Health?
    @Published var connectionIssue: String?
    @Published var localNetworkDenied = false
    @Published var lastMacContact: Date?
    @Published var checkingMac = false
    @Published var macRetry: MacProbeSchedule.Retry?
    var monitorID: UUID?
    var macFailureChanged: (() -> Void)?
    var routeCheck: Task<(Pairing, Gateway.Health), Error>?
    var routeRevision = UUID()
    var approvedSummary: String {
        get { UserDefaults.standard.string(forKey: "summaryRoute") ?? "codex" }
        set { UserDefaults.standard.set(newValue, forKey: "summaryRoute") }
    }
    // A later opt-in cannot revive work that was in flight before a revocation.
    private var audioRevision = UUID()
    private var uncommittedRevocation = false
    @Published var uploading: Bool = UserDefaults.standard.bool(forKey: "audio") {
        didSet {
            RecordingConsent.update(uploading && ready && !uncommittedRevocation)
            if !uploading && ready {
                audioRevision = UUID()
                waitingForMac = false
                lastFailure = nil
                revokeAudioUploads()
                enqueue()
            }
        }
    }
    private var textRevision = UUID()
    private var eveningRevision = UUID()
    @Published private(set) var digestSchedule = DigestSchedule.read()
    @Published private(set) var scheduleRevision = UUID()
    @Published private(set) var scheduleIssue: String?
    var foregroundScheduleID: UUID? {
        autoJournal && cloudText && connected && !demo ? scheduleRevision : nil
    }
    @Published var autoJournal: Bool = UserDefaults.standard.bool(forKey: "evening") {
        didSet {
            if !autoJournal { eveningRevision = UUID() }
            UserDefaults.standard.set(autoJournal, forKey: "evening")
            schedule()
        }
    }
    @Published var cloudText: Bool = UserDefaults.standard.bool(forKey: "text") {
        didSet {
            UserDefaults.standard.set(cloudText, forKey: "text")
            if !cloudText {
                textRevision = UUID()
                autoJournal = false
                UserDefaults.standard.removeObject(forKey: "summaryConsentID")
                refreshSummaryQueue()
            }
        }
    }
    @Published private(set) var archiveIssue: JournalIndex.Issue? = .unavailable
    var ready: Bool { archiveIssue == nil }
    private let inbox = Inbox()
    private let processing = TranscriptionWorker()
    private var transcriptHistory: JournalHistory?
    private var reuseHistory = true
    func releaseCaches() {
        cachedTimeline = nil
        transcriptHistory = nil
        if activeID != nil { reuseHistory = false }
        incomingHistory = nil
        if intake != nil { reuseIncoming = false }
    }
    func cancelBackground() { processing.cancel() }
    static let taskID = (Bundle.main.bundleIdentifier ?? "DayEcho") + ".evening"
    var key: String { Clock.day(day) }
    // Transcription progress updates both tabs. Reuse one day's rows until the
    // archive, local calendar day or time zone changes.
    private var cachedTimeline: (key: String, zone: TimeZone, value: DayTimeline, input: DigestRequest?)?
    var timeline: DayTimeline {
        if demo { return DayTimeline(rows: Sample.clips(day)) }
        let date = key, zone = TimeZone.current
        if let saved = cachedTimeline, saved.key == date, saved.zone == zone { return saved.value }
        let value = DayTimeline(rows: archive.clips(on: date))
        cachedTimeline = (date, zone, value, nil)
        return value
    }
    /// Only for rendering. The submit path rebuilds from the archive after Mac preflight.
    var journalInput: DigestRequest {
        let current = timeline // Validates date, time zone and archive revision before reuse.
        if !demo, let input = cachedTimeline?.input { return input }
        let input = DigestRequest(day: key, clips: current.rows)
        if !demo { cachedTimeline?.input = input }
        return input
    }
    var rows: [Clip] { timeline.rows }
    var entry: JournalEntry? { demo ? Sample.entry(day) : archive.entries[key] }
    var busy: Bool { activeID != nil || writingDay != nil }
    var connected: Bool { service != nil }

    init() {
        inbox.received = { [weak self] in Task { await self?.ingest() } }
        inbox.sessionInfo = { [weak self] record in
            guard let self, ready, record.valid else { return false }
            if let saved = archive.sessions?.first(where: { $0.id == record.id }) { return saved == record }
            var next = archive
            next.addSession(record)
            do { try commit(next); return true }
            catch {
                message = "本次耗电数据保存失败。"
                return false
            }
        }
        inbox.status = { [weak self] next in
            guard let self, self.watchConnection != next else { return }
            self.watchConnection = next
        }
        inbox.watchReport = { [weak self] item in
            guard let self else { return }
            if let item {
                if item.supersedes(lastReport) { lastReport = item }
            } else { lastReport = nil }
        }

        #if DEBUG && targetEnvironment(simulator)
        demo = ProcessInfo.processInfo.arguments.contains("-example")
        if ProcessInfo.processInfo.arguments.contains("-journal") { tab = 1 }
        if ProcessInfo.processInfo.arguments.contains("-settings") { tab = 2 }
        #endif
        openArchive()
        if ready { Task { await self.ingest() } }
    }

    func retryOpening() {
        guard !ready else { return }
        openArchive()
        guard ready else { return }
        checkDay()
        Task { await self.catchUp() }
    }

    private func openArchive() {
        do {
            archive = try Files.load(allowNew: archiveIssue != .damaged)
        } catch {
            // Never turn a known broken index into a fresh journal on the next retry.
            if archiveIssue != .damaged { archiveIssue = error as? JournalIndex.Issue ?? .unavailable }
            return
        }
        service = Connection.read()
        archiveIssue = nil
        RecordingConsent.update(uploading)
        if !uploading { revokeAudioUploads() }
        do { try AudioCopies.recoverPending(in: Files.incoming) }
        catch { message = "有中断的录音传输未能恢复。原件仍保留在手表上，请检查存储空间。" }
        let removed = archive.deleted.union(archive.clips.lazy.filter { $0.refusesAudioCopy && $0.duration > 0 }.map(\.id))
        do { try AudioCopies.remove(removed, root: Files.root, incoming: Files.incoming) }
        catch { message = "有已删除的录音副本未能清理，请重新打开应用。" }
        do {
            draft = try draftStore.restore(excluding: archive)
            canStoreDraft = true
        } catch { message = "上次的草稿无法读取，暂时停用自动存稿。原文件已保留。" }
        refreshSummaryQueue()
        inbox.activate()
    }

    private func revokeAudioUploads() {
        var value = archive
        var changed = false
        for i in value.clips.indices where value.clips[i].cloudAllowed == true || value.clips[i].pendingNetwork == true {
            value.clips[i].cloudAllowed = false
            value.clips[i].pendingNetwork = nil
            changed = true
        }
        guard changed else { return }
        do { try commit(value) }
        catch {
            // Even if storage is full, continue to enforce revocation in memory.
            uncommittedRevocation = true
            archive = value
            message = "已停用录音上传，未能保存队列变更。请检查存储空间。"
        }
    }

    private func commit(_ updated: Archive, appendingTo prefix: JournalHistory? = nil) throws {
        guard ready else { throw Notice("本机存储暂不可用。") }
        var next = updated
        if next.queuedSummaries != nil { next.pruneSummaries(consent: summaryConsentID) }
        let append = try prefix?.appending(next, after: archive.clips.count, revision: archiveRevision)
        if let append { try Files.save(encoded: append.data) }
        else { try Files.save(next) }
        didSave(next)
        incomingHistory = append?.history
    }

    private func didSave(_ next: Archive) {
        archive = next
        // Switching the last waiting item to iPhone must not hold up local work or the next digest.
        if waitingForMac && !next.clips.contains(where: { $0.awaitingTranscript && $0.canUpload(enabled: uploading) }) {
            waitingForMac = false
            lastFailure = nil
        }
        if uncommittedRevocation {
            uncommittedRevocation = false
            RecordingConsent.update(uploading)
        }
    }

    private func commitTranscript(_ result: Clip, original: Clip, upload: UUID?) async throws {
        let snapshot = archive, revision = archiveRevision, consent = summaryConsentID
        let history = transcriptHistory, reuse = reuseHistory
        let prepared = try await Task.detached(priority: .userInitiated) {
            let allowed = reuse && JournalHistory.allowsReuse(of: Files.archive, count: snapshot.clips.count)
            return try JournalIndex.TranscriptSave(result, original: original, in: snapshot,
                                                   revision: revision, consent: consent,
                                                   history: history, reuseHistory: allowed)
        }.value
        guard let prepared, ready, upload == nil || upload == audioRevision else { return }
        if prepared.stillCurrent(revision: archiveRevision, consent: summaryConsentID) {
            // No suspension between checking the revision and replacing the protected index.
            try Files.save(encoded: prepared.data)
            didSave(prepared.archive)
            if reuseHistory { transcriptHistory = prepared.history }
        } else {
            // Merge into the latest state once. Edits, deletion and revoked permissions win.
            var next = archive
            guard next.applyTranscript(result, original: original) else { return }
            try commit(next)
        }
    }

    @Published private(set) var incomingReview = IncomingReview()
    private var incomingHistory: JournalHistory?
    private var reuseIncoming = true
    private var intake: Task<Void, Never>?
    private var rescan = false

    /// A receipt is safe only after both the recording and the journal are durable.
    func ingest() async {
        guard ready else { return }
        if let intake {
            rescan = true
            await intake.value
            return
        }
        let task = Task { @MainActor in
            defer {
                incomingHistory = nil
                reuseIncoming = true
                intake = nil
                enqueue()
            }
            repeat {
                rescan = false
                var scan = IncomingReceipts()
                defer {
                    if incomingReview != scan.review { incomingReview = scan.review }
                }
                let incoming = Files.incoming
                let listing = Task.detached(priority: .userInitiated) { try AudioCopies.batches(in: incoming) }
                guard let batches = try? await listing.value else {
                    scan.storageFailed()
                    return
                }
                for batch in batches {
                    guard await ingestBatch(batch, scan: &scan) else { return }
                    await Task.yield()
                }
            } while rescan
        }
        intake = task
        await task.value
    }

    private func ingestBatch(_ indexes: [URL], scan: inout IncomingReceipts) async -> Bool {
        let snapshot = archive, root = Files.root, consent = uploading ? audioRevision : nil
        let revision = archiveRevision, previousHistory = incomingHistory, reuse = reuseIncoming
        let (checked, prefix) = await Task.detached(priority: .userInitiated) {
            let allowed = reuse && JournalHistory.allowsReuse(of: Files.archive, count: snapshot.clips.count)
            let checked = AudioCopies.inspect(indexes, root: root, archive: snapshot, indexed: allowed)
            let appends = checked.contains { value in
                guard case let .ready(file)? = value else { return false }
                return file.priorPosition == nil && file.copyNeeded
            }
            let prefix = allowed && appends
                ? JournalHistory.prepareAppend(snapshot, revision: revision, previous: previousHistory) : nil
            return (checked, prefix)
        }.value
        var next = archive
        let current = uploading && consent == audioRevision ? RecordingConsent.current() : nil
        var receipts = [String: [URL]]()
        var attached = false
        for (index, value) in zip(indexes, checked) {
            let file: AudioCopies.Candidate
            switch value {
            case let .ready(valid): file = valid
            case let .incomplete(id):
                scan.hold(index, for: id)
                continue
            case nil:
                scan.damagedIndex()
                continue
            }
            do {
                var clip = file.row
                let position: Int?
                if revision == archiveRevision {
                    // The batch can only append or replace rows. Old positions stay valid.
                    position = file.priorPosition ?? next.clips[snapshot.clips.count...].firstIndex { $0.id == clip.id }
                } else {
                    position = next.clips.firstIndex { $0.id == clip.id }
                }
                let previous = position.map { next.clips[$0] }
                // Deletions and disabled uploads during inspection take precedence.
                if next.deleted.contains(clip.id) || previous?.refusesAudioCopy == true {
                    try AudioCopies.removeIfPresent(file.part)
                } else {
                    // All copies were inspected against the same snapshot. Once a copy
                    // succeeds in this batch, keep its bytes and collect every receipt.
                    if file.copyNeeded && receipts[clip.id] == nil {
                        let destination = Files.audio(clip.id)
                        try Files.safeCopy(file.part, to: destination)
                        guard Files.fm.contentsEqual(atPath: file.part.path, andPath: destination.path) else {
                            scan.storageFailed()
                            continue
                        }
                    }
                    if previous == nil {
                        clip.cloudAllowed = file.record.authorized(by: current)
                        next.clips.append(clip)
                    } else if previous?.restored == .awaitingWatchAudio,
                              let i = position {
                        next.clips[i].hasAudio = true
                        next.clips[i].restored = .text
                        next.clips[i].marks = clip.marks
                        next.clips[i].previousClipID = clip.previousClipID
                        attached = true
                    }
                }
                receipts[clip.id, default: []].append(file.index)
            } catch { scan.storageFailed() }
        }
        if next.clips.count != archive.clips.count || attached {
            do { try commit(next, appendingTo: attached || !reuseIncoming ? nil : prefix) }
            catch {
                scan.storageFailed()
                return false
            }
        }
        scan.confirm(receipts, send: inbox.acknowledge) { index in
            try AudioCopies.removeIfPresent(index.deletingPathExtension().appendingPathExtension("m4a"))
            try AudioCopies.removeIfPresent(index)
        }
        return true
    }

    func importAudio(_ file: AudioImport, at start: Date, cloud: Bool, includeText: Bool = true,
                     progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }) async throws {
        let route = routeRevision, consent = audioRevision
        func allowed() -> Bool {
            ready && !demo && (!cloud || (uploading && file.supportsCloud &&
                                          route == routeRevision && consent == audioRevision))
        }
        guard allowed() else { throw AudioImport.Failure.cloudUnavailable }
        let row = Clip(id: UUID().uuidString, start: start, duration: file.duration, origin: "文件导入",
                       cloudAllowed: cloud, localOnly: !cloud, excludedFromSummary: includeText ? nil : true)
        let destination = Files.audio(row.id)
        try Task.checkCancellation()
        let copy = Task.detached(priority: .userInitiated) {
            try file.copy(to: destination, report: { value in
                Task { @MainActor in progress(value) }
            })
        }
        try await withTaskCancellationHandler { try await copy.value } onCancel: { copy.cancel() }
        do {
            try Task.checkCancellation()
            guard allowed() else { throw AudioImport.Failure.cloudUnavailable }
            var next = archive
            next.clips.append(row)
            try commit(next)
            day = start
            lastManualInsert = row.id
            enqueue()
        } catch {
            try? AudioCopies.removeIfPresent(destination)
            throw error
        }
    }

    func restoreBackup(_ preview: TextBackup.Preview) throws {
        guard ready, !demo, !busy, !preview.empty else { throw TextBackup.Failure.changed }
        var next = archive
        try next.restore(preview, revision: archiveRevision)
        try commit(next)
    }

    func saveDraft(_ value: NoteDraft) throws {
        guard !value.isEmpty, draft != value else { return }
        guard !demo, canStoreDraft, draft == nil || draft?.id == value.id,
              !archive.knows(value.id.uuidString) else { throw Notice("暂时无法存为草稿。") }
        try draftStore.save(value)
        draft = value
    }

    func discardDraft(_ id: UUID) throws {
        guard draft?.id == id else { return }
        try draftStore.remove()
        draft = nil
    }

    func saveText(_ text: String, for clip: Clip?, date: Date, draftID: UUID? = nil, includeText: Bool = true) throws {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !demo && !result.isEmpty else { throw Notice("请先退出示例并填写内容。") }
        var next = archive
        if let clip {
            guard let index = next.clips.firstIndex(where: { $0.id == clip.id }) else { throw Notice("该记录已移除。") }
            let saved = next.clips[index].text
            guard TextCorrection.differs(saved, result) else { return }
            guard !TextCorrection.differs(saved, clip.text) else { throw Notice("原文已更新，请先核对。") }
            next.clips[index].cues = nil
            next.clips[index].text = result
            next.clips[index].problem = nil
            for day in next.entries.keys where next.entries[day]?.ids.contains(clip.id) == true {
                next.entries[day]?.outdated = true
            }
        } else {
            let id = (draftID ?? UUID()).uuidString
            guard !next.knows(id) else { throw Notice("这条手记已处理，请返回时间线查看。") }
            next.clips.append(Clip(id: id, start: date, duration: 0, origin: "手记", hasAudio: false,
                                   text: result, excludedFromSummary: includeText ? nil : true))
        }
        try commit(next)
        if clip == nil {
            day = date
            lastManualInsert = next.clips.last?.id
            if let draftID {
                do { try discardDraft(draftID) }
                catch { draft = nil; message = "手记已保存，旧草稿将在下次启动时清理。" }
            }
        }
    }

    /// Only act on the records the user saw. Newly arrived clips are never selected by a stale sheet.
    func setParticipation(_ include: Bool, ids: Set<String>, day: String) throws {
        guard ready, !demo, !ids.isEmpty else { throw Notice("当前无法更改整理范围。") }
        var next = archive
        let indexes = next.clips.indices.filter { i in
            ids.contains(next.clips[i].id) && next.clips[i].day == day
        }
        guard indexes.count == ids.count else { throw Notice("记录已变化，请重新选择。") }
        guard indexes.contains(where: { next.clips[$0].participates != include }) else { return }
        for i in indexes { next.clips[i].excludedFromSummary = include ? nil : true }
        // Even an immediate re-enable must not accept a previously revoked response.
        if writingDay == day { textRevision = UUID() }
        do { try commit(next) }
        catch {
            if !include && cloudText {
                cloudText = false
                throw Notice("保存失败，已关闭文字整理和每日自动汇总。请检查存储空间，再重新选择。")
            }
            throw Notice("更改未保存。请检查存储空间，再重新选择。")
        }
    }

    func rememberPlayback(_ id: String, at position: Double) {
        guard !demo, let index = archive.clips.firstIndex(where: { $0.id == id && $0.hasAudio }) else { return }
        let seconds = archive.clips[index].checkpoint(position)
        guard seconds != archive.clips[index].resumeSeconds else { return }
        var next = archive
        next.clips[index].resumeSeconds = seconds
        do { try commit(next) } catch { message = "未能保存播放位置，请检查储存空间。" }
    }

    func changeMark(_ id: String, at position: Double, removing: Bool = false) throws {
        guard !demo, let i = archive.clips.firstIndex(where: { $0.id == id && $0.hasAudio }) else {
            throw AudioMarks.Issue.unavailable
        }
        var next = archive
        let row = next.clips[i]
        var points = row.markedSeconds
        if removing {
            guard let point = Int(exactly: position), points.contains(point) else { return }
            points.removeAll { $0 == point }
        } else {
            points = try AudioMarks.adding(at: position, to: points, duration: row.duration)
        }
        next.clips[i].marks = points.isEmpty ? nil : points
        try commit(next)
    }

    func toggleFavorite(_ id: String) {
        guard !demo, let index = archive.clips.firstIndex(where: { $0.id == id }) else { return }
        var next = archive
        next.clips[index].favorite = next.clips[index].favorite != true
        do { try commit(next) } catch { message = "收藏未能保存，请检查存储空间。" }
    }

    func removeReviewedAudio(_ review: AudioStorage.Review, revision: UInt) async throws {
        guard ready, !demo, !busy, revision == archiveRevision else { throw AudioStorage.Failure.changed }
        let root = Files.root, incoming = Files.incoming
        try await Task.detached(priority: .userInitiated) { try review.verify(at: root) }.value
        try Task.checkCancellation()
        guard !demo, !busy, revision == archiveRevision else { throw AudioStorage.Failure.changed }
        let next = try review.applying(to: archive)
        // Commit the refusal of later Watch copies before removing any audio. Startup
        // retries this cleanup if iOS terminates the app between these two steps.
        try commit(next)
        do {
            try await Task.detached(priority: .userInitiated) {
                try AudioCopies.remove(review.ids, root: root, incoming: incoming)
            }.value
        } catch { throw AudioStorage.Failure.incomplete }
    }

    func delete(_ clip: Clip, audioOnly: Bool) {
        guard !demo, activeID != clip.id else { return }
        var next = archive
        if audioOnly {
            guard let i = next.clips.firstIndex(where: { $0.id == clip.id }),
                  next.clips[i].ready, next.clips[i].hasAudio else { return }
            next.clips[i].discardAudio()
        } else { next.remove(clip.id) }
        do {
            try commit(next)
            try AudioCopies.remove([clip.id], root: Files.root, incoming: Files.incoming)
        } catch { message = "删除未完整执行。\(error.localizedDescription)" }
    }

    func refreshModel() async {
        guard !preparingModel else { return }
        let revision = modelRevision
        let current = await LocalTranscriber.check()
        guard revision == modelRevision, !Task.isCancelled else { return }
        applyModel(current)
    }

    private func applyModel(_ value: SpeechModel) {
        let resume = waitingForModel
        modelRevision = UUID()
        localModel = value
        guard value.ready, ready, !demo else { return }
        modelIssue = nil
        var next = archive
        let recovered = next.resumeLocalModelFailures()
        if recovered > 0 {
            do { try commit(next) } catch { message = "未能恢复本地转写队列，请检查存储空间。" }
        }
        if resume || recovered > 0 { enqueue() }
    }

    func prepareModel() {
        guard !preparingModel, !demo else { return }
        modelRevision = UUID()
        modelIssue = nil
        preparingModel = true
        modelRequest = Task { [weak self] in
            guard let self else { return }
            defer {
                self.preparingModel = false
                self.modelProgress = nil
                self.modelRequest = nil
            }
            do {
                try await LocalTranscriber.prepare { [weak self] progress in
                    self?.modelProgress = progress
                }
                try Task.checkCancellation()
                let current = await LocalTranscriber.check()
                try Task.checkCancellation()
                self.applyModel(current)
            } catch {
                guard !Task.isCancelled else { return }
                if let blocked = error as? SpeechModel.Blocked { self.applyModel(blocked.model) }
                self.modelIssue = error.localizedDescription
            }
        }
    }

    func cancelModel() { modelRequest?.cancel() }

    private var retryApproval: UUID? {
        uploading && connected && !uncommittedRevocation ? audioRevision : nil
    }

    func canOfferMacTranscript(_ clip: Clip) -> Bool {
        guard ready, !demo, !uploading, !uncommittedRevocation, activeID != clip.id,
              let service, health?.localWhisper == true, OneTimeTranscription.eligible(clip, waitingForModel: waitingForModel)
        else { return false }
        return Gateway(pairing: service, verified: health).localWhisper
    }

    func reviewMacTranscript(_ clip: Clip) -> OneTimeTranscription? {
        guard canOfferMacTranscript(clip) else { return nil }
        return OneTimeTranscription(clip: clip, waitingForModel: waitingForModel,
                                    route: routeRevision, consent: audioRevision)
    }

    func currentMacTranscript(_ request: OneTimeTranscription) -> Bool {
        ready && !demo && !uploading && connected && !uncommittedRevocation &&
            request.current(in: archive, activeID: activeID, route: routeRevision, consent: audioRevision)
    }

    func transcribeOnce(_ request: OneTimeTranscription) async throws -> Clip {
        guard currentMacTranscript(request), !request.used else { throw Notice("录音或配对已改变，请重新选择。") }
        let clip = request.clip
        let payload = Task.detached(priority: .userInitiated) {
            try AudioImport.uploadData(Files.audio(clip.id), duration: clip.duration)
        }
        let data = try await withTaskCancellationHandler { try await payload.value } onCancel: { payload.cancel() }
        try Task.checkCancellation()
        let (endpoint, status) = try await verifiedMac()
        try Task.checkCancellation()
        guard currentMacTranscript(request),
              request.claim(in: archive, activeID: activeID, route: routeRevision, consent: audioRevision, status: status)
        else { throw Notice("录音、授权或 Mac 模式已改变，未发送录音。") }
        let result = try await Gateway(pairing: endpoint, verified: status).transcribeOnMac(data, clip: clip)
        try Task.checkCancellation()
        guard currentMacTranscript(request) else { throw Notice("原录音或配对已改变，未采用结果。") }
        return result
    }

    func acceptMacTranscript(_ result: Clip, for request: OneTimeTranscription) throws {
        var next = archive
        guard request.used, currentMacTranscript(request), result.ready,
              next.applyTranscript(result, original: request.clip) else {
            throw Notice("录音或授权已改变，请返回原录音核对。")
        }
        try commit(next)
    }

    func reviewRetry(_ rows: [Clip], deviceOnly: Bool = false) -> TranscriptRetry? {
        guard ready, !demo else { return nil }
        return TranscriptRetry(rows, approval: deviceOnly ? nil : retryApproval)
    }

    func retry(_ review: TranscriptRetry, selected: Set<String>, useCloud: Bool) throws {
        guard ready, !demo else { throw TranscriptRetry.Failure.changed }
        var next = archive
        try review.apply(to: &next, selected: selected, useCloud: useCloud,
                         approval: retryApproval, activeID: activeID)
        try commit(next)
        if useCloud { reconnect() } else { enqueue() }
    }

    @Published var waitingForMac = false
    private var lastFailure: Date?
    func reconnect() {
        lastFailure = nil
        waitingForMac = false
        enqueue()
    }
    func enqueue() {
        guard ready, !demo else { return }
        processing.enqueue { [weak self] in
            guard let self, ready, !demo else { return }
            defer {
                self.transcriptHistory = nil
                self.reuseHistory = true
                self.activeID = nil
                self.transcriptProgress = nil
            }
            if !uploading || (lastFailure?.timeIntervalSinceNow ?? -90) <= -60 { waitingForMac = false }
            while !demo, !Task.isCancelled,
                  let clip = archive.nextTranscription(uploading: uploading, waitingForMac: waitingForMac,
                                                       waitingForModel: waitingForModel) {
                transcriptProgress = nil
                activeID = clip.id
                let file = Files.audio(clip.id)
                let online = clip.canUpload(enabled: uploading)
                let consent = audioRevision
                var result = clip
                var submitted = false
                do {
                    result.pendingNetwork = nil
                    if online {
                        guard let service else { throw Notice("请先配对 Mac，或切回本地转写。") }
                        let mode: Gateway.Health
                        let endpoint: Pairing
                        do { (endpoint, mode) = try await verifiedMac() }
                        catch {
                            guard !Task.isCancelled else { break }
                            guard uploading, consent == audioRevision else { continue }
                            // Permission, pairing and transport failures apply to the whole batch.
                            // The POST below is deliberately outside this retry path.
                            lastFailure = .now
                            waitingForMac = true
                            var deferred = archive
                            if deferred.deferOnlineTranscripts() {
                                do { try commit(deferred) }
                                catch { message = "未能保存等待状态，请检查储存空间。录音仍在手机上。" }
                            }
                            continue
                        }
                        try Task.checkCancellation()
                        guard uploading, consent == audioRevision, archive.clips.contains(where: {
                            $0.id == clip.id && $0.canUpload(enabled: true)
                        }) else { continue }
                        guard mode.mode == "live", mode.audioEnabled == true, !demo, self.service?.token == service.token else {
                            throw Notice("未开启正式转写服务，录音留在手机。")
                        }
                        let payload = Task.detached(priority: .userInitiated) {
                            try AudioImport.uploadData(file, duration: clip.duration)
                        }
                        let data = try await withTaskCancellationHandler { try await payload.value } onCancel: { payload.cancel() }
                        try Task.checkCancellation()
                        guard !demo, uploading, consent == audioRevision, self.service?.token == service.token,
                              archive.clips.contains(where: { $0.id == clip.id && $0.canUpload(enabled: true) })
                        else { continue }
                        submitted = true
                        result.text = try await Gateway(pairing: endpoint, verified: mode).transcribe(data, id: clip.id)
                    } else {
                        let value = try await LocalTranscriber.transcribe(file) { [weak self] fraction in
                            guard self?.activeID == clip.id else { return }
                            self?.transcriptProgress = fraction
                        }
                        result.text = value.text
                        result.cues = value.cues.isEmpty ? nil : value.cues
                    }
                } catch let issue as SpeechModel.Blocked {
                    if Task.isCancelled { break }
                    applyModel(issue.model)
                    continue
                } catch {
                    if Task.isCancelled && !submitted { break }
                    // Cancellation after a POST began cannot establish that the Mac rejected it.
                    result.problem = submitted && Task.isCancelled
                        ? "转写已中断，Mac 可能已收到录音。请核对后手动重试。"
                        : error.localizedDescription
                }
                guard !online || consent == audioRevision else { continue }
                do { try await commitTranscript(result, original: clip, upload: online ? consent : nil) }
                catch { message = "未能保存转写，请检查存储空间。"; break }
            }
        }
    }

    private var summaryConsentID: UUID? {
        guard cloudText, connected, approvedSummary == "codex",
              let id = UserDefaults.standard.string(forKey: "summaryConsentID") else { return nil }
        return UUID(uuidString: id)
    }

    func refreshSummaryQueue() {
        guard ready, archive.queuedSummaries != nil else { return }
        var next = archive
        next.pruneSummaries(consent: summaryConsentID)
        guard next.queuedSummaries != archive.queuedSummaries else { return }
        do { try commit(next) } catch { message = "更新待整理记录失败，请检查存储空间。" }
    }

    func queueSummary(_ input: DigestRequest) {
        guard !demo, cloudText, approvedSummary == "codex", connected,
              writingDay == nil, archive.queuedSummaries?[input.date] == nil else { return }
        guard input.matches(archive.clips) else { message = "文字发生变化，请重新确认。"; return }
        let consent = summaryConsentID ?? UUID()
        guard let item = QueuedSummary(input, consent: consent) else {
            do { _ = try input.encodedBody() } catch { message = error.localizedDescription }
            return
        }
        UserDefaults.standard.set(consent.uuidString, forKey: "summaryConsentID")
        var next = archive
        if next.queuedSummaries == nil { next.queuedSummaries = [:] }
        next.queuedSummaries?[input.date] = item
        do { try commit(next) } catch { message = "无法保存待整理请求，请检查存储空间。" }
    }

    func cancelSummary(_ day: String, id: UUID) {
        var next = archive
        guard next.removeSummary(for: day, id: id) else { return }
        do { try commit(next) } catch { message = "取消失败，请关闭文字整理或检查存储空间。" }
    }

    /// An approved one-shot request is independent of daily scheduling.
    func resumeSummaries() async {
        guard let items = archive.queuedSummaries else { return }
        for (day, item) in items.sorted(by: { $0.value.created < $1.value.created }) {
            guard !Task.isCancelled, !demo, writingDay == nil,
                  health?.mode == "live", health?.summary == "codex", approvedSummary == "codex" else { return }
            await makeDigest(day, trigger: .queued(item.id))
        }
    }

    func reviewQuestion(_ input: RecordingQuestion, route: UUID) async throws -> OneTimeQuestion {
        let choice = OneTimeQuestion(input, route: route, consent: textRevision)
        guard currentQuestion(choice) else { throw Notice("连接或原文已改变，请重新选择。") }
        let (_, status) = try await verifiedMac()
        try Task.checkCancellation()
        guard status.questions else { throw Notice("请更新 Mac 上的拾声服务，使用 Codex 订阅模式。") }
        guard currentQuestion(choice) else { throw Notice("连接或原文已改变，请重新选择。") }
        return choice
    }

    func currentQuestion(_ choice: OneTimeQuestion) -> Bool {
        ready && connected && !demo && choice.current(route: routeRevision, consent: textRevision, clips: archive.clips)
    }

    func askOnce(_ choice: OneTimeQuestion) async throws -> [RecordingQuestion.Citation] {
        guard currentQuestion(choice) else { throw Notice("连接或原文已改变，请重新选择。") }
        let (endpoint, status) = try await verifiedMac()
        try Task.checkCancellation()
        guard ready, !demo, connected, choice.claim(route: routeRevision, consent: textRevision,
                                                   clips: archive.clips, status: status) else {
            throw Notice("服务、授权或原文已改变，未提交问题。")
        }
        let points = try await Gateway(pairing: endpoint, verified: status).ask(choice.input)
        try Task.checkCancellation()
        guard currentQuestion(choice) else { throw Notice("来源或授权已改变，已隐藏回答。") }
        return points
    }

    func reviewOnce(_ input: DigestRequest) -> OneTimeSummary? {
        guard ready, !demo, connected, !cloudText, !autoJournal, writingDay == nil,
              key == input.date, input.matches(rows), archive.queuedSummaries?[input.date] == nil else { return nil }
        return OneTimeSummary(input, route: routeRevision, consent: textRevision, health: health)
    }

    func summarizeOnce(_ choice: OneTimeSummary) async {
        guard choice.claim(day: key, route: routeRevision, consent: textRevision, health: health),
              ready, !cloudText, !autoJournal, !demo, connected, writingDay == nil,
              choice.input.matches(rows), archive.queuedSummaries?[choice.input.date] == nil else {
            message = "日期、连接或授权已改变，请重新核对。"
            return
        }
        await generateDigest(choice.input.date, trigger: .manual, reviewed: choice.input, once: true)
    }

    private func saveDigest(_ value: Digest, for input: DigestRequest) throws {
        var next = archive
        var entry = JournalEntry(digest: value, ids: input.clips.map(\.id))
        if let old = next.entries[input.date] { entry.restoreProgress(from: old) }
        next.entries[input.date] = entry
        next.finishSubmission(input.date)
        try commit(next)
    }

    func canRetrieve(_ marker: SubmittedSummary, for input: DigestRequest) -> Bool {
        guard ready, !demo, cloudText, let service, archive.queuedSummaries?[input.date] == nil,
              archive.unconfirmedSummaries?[input.date] == marker else { return false }
        return marker.canRecover(input, mac: service, provider: approvedSummary)
    }

    /// A failed lookup never falls through to generation, even on an older server.
    func retrieve(_ marker: SubmittedSummary, for input: DigestRequest) async {
        guard writingDay == nil, key == input.date else { return }
        let route = routeRevision, consent = textRevision, provider = approvedSummary
        func current() -> Bool {
            guard route == routeRevision, consent == textRevision, approvedSummary == provider else { return false }
            let latest = DigestRequest(day: input.date, clips: archive.clips)
            return input.clips == latest.clips && canRetrieve(marker, for: latest)
        }
        guard current() else { message = "文字、配对或授权已变化，请重新核对。"; return }
        writingDay = input.date
        retrievingResult = true
        defer { retrievingResult = false; writingDay = nil }
        do {
            let (endpoint, status) = try await verifiedMac()
            try Task.checkCancellation()
            guard current() else { return }
            guard status.textProvider == provider, status.resultLookup else {
                throw Notice("这个 Mac 服务暂不支持取回结果。没有重新提交。")
            }
            let value = try await Gateway(pairing: endpoint, verified: status)
                .recover(marker, for: input, using: provider)
            try Task.checkCancellation()
            guard current() else { return }
            try saveDigest(value, for: input)
        } catch {
            guard !Task.isCancelled, current() else { return }
            let detail = error is URLError || error is LocalNetworkDenied
                ? Gateway.diagnostic(error) : error.localizedDescription
            message = "未取回结果，没有重新提交文字。\n\(detail)"
        }
    }

    func makeDigest(_ forDay: String, trigger: SummaryTrigger = .manual, reviewed: DigestRequest? = nil) async {
        await generateDigest(forDay, trigger: trigger, reviewed: reviewed, once: false)
    }

    private func generateDigest(_ forDay: String, trigger: SummaryTrigger, reviewed: DigestRequest?, once: Bool) async {
        let automatic = trigger == .automatic
        let provider = once ? "codex" : approvedSummary
        // A one-time request never switches the persistent grant on, even during the POST.
        func permitted() -> Bool {
            if once { return !cloudText && !autoJournal && trigger == .manual && reviewed != nil }
            return cloudText && approvedSummary == provider
        }
        guard !demo, permitted(), connected, writingDay == nil, !automatic || autoJournal else { return }
        if automatic && !archive.canSummarizeAutomatically(forDay, schedule: digestSchedule) { return }
        if case let .queued(id) = trigger {
            guard archive.queuedSummaries?[forDay]?.id == id else { return }
        } else if archive.queuedSummaries?[forDay] != nil { return }
        let route = routeRevision, consent = textRevision, evening = eveningRevision
        let planned = scheduleRevision
        func authorized() -> Bool {
            !Task.isCancelled && !demo && permitted() && connected &&
            route == routeRevision && consent == textRevision &&
            (!automatic || (autoJournal && evening == eveningRevision))
        }
        let input = DigestRequest(day: forDay, clips: archive.clips)
        if let reviewed, reviewed.date != forDay || reviewed.clips != input.clips {
            message = "记录或整理范围发生变化，请重新核对。"
            return
        }
        guard !input.clips.isEmpty else { return }
        writingDay = forDay
        defer { writingDay = nil }
        var refreshBudget = false
        var checkingConnection = true
        do {
            let (endpoint, status) = try await verifiedMac()
            checkingConnection = false
            let client = Gateway(pairing: endpoint, verified: status)
            try Task.checkCancellation()
            guard authorized() else { return }
            guard status.mode == "live" else {
                throw Notice("演示服务不接收个人资料，请开启正式模式。")
            }
            guard status.summary == provider else {
                throw Notice("Mac 汇总方式已改变，请在设置中重新确认。")
            }
            // A newly arrived recording has no text yet, so matching the reviewed text alone is insufficient.
            if automatic && (planned != scheduleRevision ||
                !archive.canSummarizeAutomatically(forDay, schedule: digestSchedule)) { return }
            guard input.matches(archive.clips) else { throw Notice("记录已修改，本次没有发送文字。请重新整理。") }
            guard ["api", "codex"].contains(provider) else { throw Notice("不支持此汇总方式。") }
            let packet = try Gateway.Submission(input)
            // A one-time approval never creates a lookup receipt.
            let receipt = !once && status.resultLookup ? SummaryReceipt(mac: endpoint, provider: provider) : nil
            guard let submission = try archive.prepareSubmission(
                input, body: packet.body, trigger: trigger, autoJournal: autoJournal,
                queueConsent: status.summary == "codex" ? summaryConsentID : nil,
                receipt: receipt, persist: { try commit($0) }
            ) else {
                refreshSummaryQueue()
                return
            }
            refreshBudget = status.digestBudget != nil
            let value: Digest
            do {
                value = try await client.digest(packet, using: provider, receipt: receipt)
            } catch let refusal as Gateway.InitialBudgetRefusal {
                if let next = archive.undoRefusedSubmission(submission) { try commit(next) }
                throw refusal
            }
            guard authorized() else { return }
            guard input.matches(archive.clips) else { throw Notice("整理期间记录有变动，请重新整理。") }
            try saveDigest(value, for: input)
        } catch {
            // Automatic requests remain eligible after a failed preflight. Show the cause
            // inline in Settings and let the foreground monitor retry on reconnection.
            if authorized(), trigger == .manual || !checkingConnection {
                let detail = checkingConnection ? Gateway.diagnostic(error) : error.localizedDescription
                message = "汇总未完成，已保留原文。\n\(detail)"
            }
        }
        if refreshBudget && authorized() {
            // Update counts after successes and failures without delaying the journal or retrying a POST.
            Task { [weak self] in
                guard let self, self.routeRevision == route, !self.demo else { return }
                _ = try? await self.verifiedMac()
            }
        }
    }
    func toggleTask(_ index: Int, matching task: Digest.Todo, at date: String) {
        var next = archive
        guard var entry = next.entries[date], entry.digest.tasks.indices.contains(index),
              entry.digest.tasks[index] == task else { return }
        if entry.completed.contains(index) { entry.completed.remove(index) } else { entry.completed.insert(index) }
        next.entries[date] = entry
        do { try commit(next) } catch { message = error.localizedDescription }
    }
    func markScheduled(_ plan: Digest.Plan, at date: String) {
        var next = archive
        guard var entry = next.entries[date], entry.markScheduled(plan) else { return }
        next.entries[date] = entry
        do { try commit(next) } catch { message = error.localizedDescription }
    }
    func pair(_ p: Pairing, action: PairingUpdate) async throws {
        guard !busy, !demo else { throw Notice("请先退出示例，等当前任务完成后再配对。") }
        let revision = routeRevision
        if action == .refresh && !p.matchesService(service) {
            throw Notice("配对信息已变化，请重新核对 Mac。")
        }
        let (verified, status) = try await Gateway(pairing: p).resolve()
        try Task.checkCancellation()
        guard revision == routeRevision, !demo, !busy else {
            throw Notice("当前连接或工作状态已改变，请重新核对 Mac。")
        }
        guard action.accepts(verified, replacing: service, health: status, text: cloudText,
                             summary: approvedSummary, audio: uploading) else {
            throw Notice(action == .refresh
                ? "Mac 身份或处理方式已改变，未更新地址。请核对 Mac 的服务设置，或选择重新配对。"
                : "服务或配对状态已改变，请重新核对 Mac。")
        }
        try Connection.save(verified)
        resetRoute()
        if action != .refresh {
            uploading = false
            cloudText = false
        }
        service = verified
        health = status
        lastMacContact = .now
    }

    func forget() {
        do {
            try Connection.clear()
            resetRoute()
            uploading = false; cloudText = false
            service = nil; health = nil
        } catch { message = error.localizedDescription }
    }

    func updateSchedule(_ value: DigestSchedule) {
        guard value != digestSchedule else { return }
        value.save()
        digestSchedule = value
        scheduleRevision = UUID()
        schedule()
    }

    func clockChanged() {
        checkDay()
        scheduleRevision = UUID()
        schedule()
    }

    /// Background scheduling is best effort. An open app can wait directly for its next cutoff.
    func waitForDigestTime() async {
        while !Task.isCancelled, foregroundScheduleID != nil {
            let now = Date()
            let delay = digestSchedule.nextStart(after: now).timeIntervalSince(now)
            guard delay > 0, delay <= 172_800 else { return }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled, foregroundScheduleID != nil else { return }
            await catchUp()
        }
    }

    func schedule() {
        guard ready else { return }
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: Self.taskID)
        scheduleIssue = nil
        guard autoJournal && cloudText else { return }
        let job = BGProcessingTaskRequest(identifier: Self.taskID)
        job.requiresNetworkConnectivity = true
        let now = Date()
        let next = digestSchedule.nextStart(after: now)
        let pending = archive.pendingDigests(now: now, schedule: digestSchedule)
            .contains { !archive.attemptedToday($0, now: now) }
        job.earliestBeginDate = pending ? min(next, now.addingTimeInterval(3600)) : next
        do { try scheduler.submit(job) }
        catch { scheduleIssue = "系统暂时无法安排后台汇总，打开拾声时会按设置补做。" }
    }

    func catchUp() async {
        guard ready else { return }
        if waitingForModel || (localModel == nil && archive.clips.contains(where: { $0.problem != nil })) {
            await refreshModel()
        }
        guard !Task.isCancelled else { return }
        await ingest()
        guard !Task.isCancelled else { return }
        enqueue()
        await processing.waitUntilIdle()
        guard autoJournal && cloudText && !demo && !Task.isCancelled else { return }
        let planned = scheduleRevision
        let todo = archive.pendingDigests(now: .now, schedule: digestSchedule)
        for date in todo.reversed() where !archive.attemptedToday(date) {
            guard !demo && !Task.isCancelled && autoJournal && planned == scheduleRevision && !waitingForMac else { break }
            await makeDigest(date, trigger: .automatic)
            if health == nil { break }
        }
    }
}
