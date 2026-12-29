import SwiftUI

/// Serialize Core ML work away from SwiftUI. A scan keeps only times for the enrolled speaker.
private actor VoiceReader {
    private var engine: OwnerRecognition?
    private func load() throws -> OwnerRecognition {
        if let engine { return engine }
        try Task.checkCancellation()
        do {
            let url = try VoiceModelStore.manifest().verifiedDirectory()
            let model = try OwnerRecognition(directory: url)
            engine = model
            return model
        } catch { throw OwnerRecognition.Failure.model }
    }

    func enroll(_ url: URL) throws -> OwnerVoice { try load().enroll(url) }
    func matches(_ voice: OwnerVoice, _ url: URL) throws -> [ConversationFocus.Span] {
        try load().find(voice, in: url)
    }
}

@MainActor
final class ConversationStore: ObservableObject {
    private static var template: URL { Files.root.appending(path: "owner-voice-v1.json") }
    @Published private(set) var enrolled = FileManager.default.fileExists(atPath: ConversationStore.template.path)
    @Published private(set) var prepared = VoiceModelStore.available
    @Published private(set) var progress: String?
    @Published private(set) var issue: String?
    @Published private(set) var hits = [String: [ConversationFocus.Span]]()
    @Published private(set) var failures = Set<String>()
    private var task: Task<Void, Never>?
    private var revision = UUID()

    func stop() {
        revision = UUID()
        task?.cancel()
        task = nil
        progress = nil
    }

    private func run(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        issue = nil
        progress = label
        let current = revision
        task = Task {
            defer {
                if current == revision { task = nil; progress = nil }
            }
            do { try await operation() }
            catch where Task.isCancelled { }
            catch let error as OwnerRecognition.Failure { issue = error.localizedDescription }
            catch {
                issue = prepared ? "无法完成本机识别。请检查录音和可用空间，或重新准备模型。"
                    : "模型下载或校验失败，请重试。也可以在 Mac 构建前离线准备模型。"
            }
        }
    }

    func prepare() {
        run("正在准备模型…") { [self] in
            try await VoiceModelStore.manifest().download { [weak self] done, count in
                await self?.updateDownload(done, count)
            }
            prepared = true
        }
    }

    private func updateDownload(_ done: Int, _ count: Int) {
        if !Task.isCancelled { progress = "正在校验模型 \(done) / \(count)" }
    }

    func enroll(_ clip: Clip, book: JournalStore) {
        guard book.ready, !book.demo, !enrolled else { return }
        run("正在提取我的声纹…") { [self] in
            let owner = try await VoiceReader().enroll(Files.audio(clip.id))
            try Task.checkCancellation()
            guard book.ready, !book.demo, book.archive.clips.contains(where: { $0.id == clip.id && $0.hasAudio })
                else { throw OwnerRecognition.Failure.audio }
            try JSONEncoder().encode(owner).write(to: Self.template, options: [.atomic, .completeFileProtection])
            hits = [:]
            failures = []
            enrolled = true
        }
    }

    func scan(_ rows: [Clip], book: JournalStore) {
        guard book.ready, !book.demo, enrolled else { return }
        let day = book.key
        let pending = rows.filter { hits[$0.id] == nil }
        guard !pending.isEmpty else { return }
        run("正在打开声纹…") { [self] in
            let owner = try JSONDecoder().decode(OwnerVoice.self, from: Data(contentsOf: Self.template))
            guard OwnerVoice.normalized(owner.vector) != nil else { throw OwnerRecognition.Failure.sample }
            let reader = VoiceReader()
            for (i, clip) in pending.enumerated() {
                try Task.checkCancellation()
                progress = "正在本机识别 \(i + 1) / \(pending.count)"
                let spans: [ConversationFocus.Span]?
                do { spans = try await reader.matches(owner, Files.audio(clip.id)) }
                catch OwnerRecognition.Failure.model { throw OwnerRecognition.Failure.model }
                catch { spans = nil }
                try Task.checkCancellation()
                guard book.ready, !book.demo, book.key == day else { return }
                guard book.archive.clips.contains(where: { $0.id == clip.id && $0.hasAudio }) else { continue }
                if let spans {
                    hits[clip.id] = spans
                    failures.remove(clip.id)
                } else {
                    failures.insert(clip.id)
                }
            }
        }
    }

    func discard(_ ids: Set<String>) {
        for id in ids where hits[id] != nil { hits[id] = nil }
        failures.subtract(ids)
    }

    func forget() {
        stop()
        do {
            try FileManager.default.removeItem(at: Self.template)
            hits = [:]
            failures = []
            enrolled = false
            issue = nil
        } catch { issue = "无法删除声纹，请解锁手机后重试。" }
    }

    func removeModels() {
        guard VoiceModelStore.bundled == nil, task == nil else { return }
        do {
            try FileManager.default.removeItem(at: VoiceModelStore.local)
            prepared = false
            issue = nil
        } catch { issue = "无法移除模型，请稍后重试。" }
    }
}
