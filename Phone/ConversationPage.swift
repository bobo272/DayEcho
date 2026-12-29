import AVFoundation
import SwiftUI

struct ConversationPage: View {
    @ObservedObject var voices: ConversationStore
    @EnvironmentObject private var book: JournalStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var chosenMode: Mode?
    @State private var window: SummaryWindow?
    @State private var choosingTime = false
    @State private var sample: Clip?
    @State private var forget = false
    @State private var destination: Destination?
    @StateObject private var player = ConversationPlayer()
    @State private var listenFailed = false
    @State private var markedOnly = false
    @State private var markIssue: String?
    private enum Mode: String, CaseIterable {
        case exchange = "有来回", context = "前后文", mine = "可能是我", review = "待核对"
        var canListen: Bool { self == .exchange || self == .mine }
        var explanation: String {
            switch self {
            case .exchange: "附近至少出现两次交替发言。无法判断双方是否在交谈，电视或路人也可能被计入。"
            case .context: "在同一次连续录音里，向前保留 30 秒、向后保留 60 秒。点开定位到起点，播放时可继续回听整段。"
            case .mine: "估算的发言时间，不能用来确认身份。重叠或过短的声音可能无法匹配。"
            case .review: "已分析但未匹配本人或上下文的整段录音。其他片段仍在时间线中。"
            }
        }
    }
    private struct Destination: Identifiable {
        let clip: Clip
        let time: Double?
        var id: String { clip.id }
    }

    private var rows: [Clip] { book.rows.filter { $0.hasAudio && $0.origin == "Apple Watch" } }

    @ViewBuilder var body: some View {
        if book.ready && !book.demo {
            content
        } else {
            ContentUnavailableView("当前无法使用我的对话", systemImage: "waveform")
        }
    }

    private var content: some View {
        List {
            if !voices.prepared {
                Section {
                    Button("下载声纹模型（约 14 MB）", systemImage: "arrow.down.circle") {
                        voices.prepare()
                    }.disabled(voices.progress != nil).accessibilityIdentifier("prepareVoice")
                } footer: {
                    Text("从 Hugging Face 下载并校验模型。之后在 iPhone 本机识别，无需上传录音。")
                }
            }
            if let progress = voices.progress {
                Section {
                    HStack {
                        ProgressView()
                        Text(progress)
                        Spacer()
                        Button("停止") { voices.stop() }
                    }
                }
            }
            if let issue = voices.issue { Section { Text(issue).foregroundStyle(.red) } }
            if voices.prepared {
                if voices.enrolled { results(rows) }
                else { enrollment }
            }
            Section {
                if voices.enrolled {
                    Button("删除我的声纹", role: .destructive) { player.stop(); forget = true }
                        .accessibilityIdentifier("forgetVoice")
                }
                if VoiceModelStore.bundled == nil && voices.prepared {
                    Button("移除下载的模型", role: .destructive) { voices.removeModels() }
                        .disabled(voices.progress != nil)
                }
            } footer: {
                Text("仅供本人回顾，可能漏掉短句或误认旁人和视频。筛选不改变原录音、日志范围或已有上传授权。")
            }
        }
        .navigationTitle("我的对话")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $destination) { target in
            ClipEditor(clip: target.clip, focusTime: target.time)
        }
        .sheet(isPresented: $choosingTime) {
            if let day = Clock.interval(book.key) {
                ScopeTimeSheet(day: day, rows: rows, window: $window, forVoice: true)
            }
        }
        .alert("用这段录音建立我的声纹？", isPresented: Binding(
            get: { sample != nil }, set: { if !$0 { sample = nil } }
        ), presenting: sample) { clip in
            Button("确认是我独自说话") { voices.enroll(clip, book: book) }
            Button("取消", role: .cancel) {}
        } message: { clip in
            Text("\(Clock.format(clip.start, "M月d日 HH:mm")) · 只分析前 60 秒。声纹单独保存在这部手机上，删除录音不会删除声纹。")
        }
        .confirmationDialog("删除我的声纹和本次识别结果？", isPresented: $forget, titleVisibility: .visible) {
            Button("确认删除声纹", role: .destructive) { voices.forget() }
        } message: { Text("原录音、转写和日志都会保留。") }
        .alert("暂时无法试听", isPresented: $listenFailed) {
            Button("好", role: .cancel) {}
        } message: { Text("请点时间打开原录音，检查对应的片段是否完整。") }
        .alert("未能标记重点", isPresented: Binding(
            get: { markIssue != nil }, set: { if !$0 { markIssue = nil } }
        )) { Button("好") {} } message: { Text(markIssue ?? "") }
        .onChange(of: phase) { _, state in
            if state != .active { player.stop() }
            if state == .background { voices.stop() }
        }
        .onChange(of: book.archiveRevision) { _, _ in player.stop() }
        .onChange(of: chosenMode) { _, _ in player.stop(); markedOnly = false }
        .onChange(of: markedOnly) { _, _ in player.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { _ in
            player.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { event in
            if event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                player.stop()
            }
        }
        .onChange(of: book.key) { _, _ in
            player.stop()
            voices.stop()
            choosingTime = false
            window = nil
            markedOnly = false
            chosenMode = nil
        }
        .onChange(of: window) { _, _ in player.stop(); chosenMode = nil; markedOnly = false }
        .onChange(of: voices.enrolled) { _, _ in player.stop(); chosenMode = nil; markedOnly = false }
        .onDisappear { player.stop(); voices.stop() }
    }

    @ViewBuilder private var enrollment: some View {
        Section {
            Label("录入我的声纹", systemImage: "waveform").font(.headline)
            Text("戴好手表，在安静处用拾声完整录制 30 到 60 秒自己的朗读。同步后选择只有你说话的一段。")
            if book.uploading || book.cloudText {
                Text("已开启云端转写或文字整理。新录音仍按原设置处理。若只想保存在手机上，请先关闭相应授权再试录。")
                    .foregroundStyle(.orange)
            }
        } footer: {
            Text("声纹不加入备份，不发送给 Mac 或 AI 服务。只录入自己的声音。")
        }
        let choices = book.archive.clips.filter {
            $0.hasAudio && $0.origin == "Apple Watch" && $0.duration >= 20
        }.sorted { $0.start > $1.start }.prefix(30)
        Section("最近的手表录音 · 至少 20 秒") {
            if choices.isEmpty { Text("等待合适的手表录音").foregroundStyle(.secondary) }
            ForEach(choices) { clip in
                HStack {
                    Button {
                        destination = Destination(clip: clip, time: nil)
                    } label: {
                        Label(Clock.format(clip.start, "M月d日 HH:mm") + " · " + Clock.duration(clip.duration),
                              systemImage: "headphones")
                    }.accessibilityHint("打开原录音核对")
                    Spacer()
                    Button("选用") { sample = clip }.accessibilityIdentifier("voiceSample-" + clip.id)
                }.buttonStyle(.borderless).disabled(voices.progress != nil)
            }
        }
    }

    @ViewBuilder private func results(_ all: [Clip]) -> some View {
        let clips = window.map { all.filter($0.contains) } ?? all
        let waiting = clips.filter { voices.hits[$0.id] == nil }
        let failed = waiting.filter { voices.failures.contains($0.id) }.count
        Section {
            if all.count > 1 || window != nil {
                Button {
                    player.stop()
                    choosingTime = true
                } label: {
                    HStack {
                        Label(window?.label ?? "按时段筛选", systemImage: "clock")
                        Spacer()
                        Text(Clock.duration(clips.reduce(0) { $0 + $1.duration }))
                            .font(.subheadline).foregroundStyle(Palette.detail)
                    }
                }
                .disabled(voices.progress != nil).accessibilityIdentifier("voiceTime")
                if window != nil {
                    Button("查看全天") { window = nil }
                        .disabled(voices.progress != nil).accessibilityIdentifier("voiceAll")
                }
            }
            if clips.isEmpty {
                Text(window == nil ? "当天没有可识别的手表录音。可返回时间线换一天。" : "这个时段没有开始录制的片段。")
            } else if !waiting.isEmpty {
                let button = window == nil ? "识别当天剩余 \(waiting.count) 段" : "识别所选时段剩余 \(waiting.count) 段"
                Button(button, systemImage: "waveform") {
                    player.stop()
                    markedOnly = false
                    voices.scan(clips, book: book)
                }.disabled(voices.progress != nil).accessibilityIdentifier("scanVoices")
                if failed > 0 { Text("\(failed) 段暂时无法识别，可重试或到时间线回听。").foregroundStyle(.secondary) }
            } else {
                Label("已在本机分析 \(clips.count) 段", systemImage: "checkmark.circle")
            }
        } header: {
            Text(Clock.format(book.day, "yyyy 年 M 月 d 日") + " · 已录入声纹")
        } footer: {
            Text("按开始时间选中整段录音，已完成的片段不会重复分析。结果暂存在内存中，离开此页或切到后台将停止处理。")
        }
        if clips.count > waiting.count {
            let groups = ConversationFocus.project(rows: clips, hits: voices.hits.mapValues(\.owner),
                                                   different: voices.hits.mapValues(\.different))
            let hasExchange = groups.values.contains { !$0.exchanges.isEmpty }
            let mode = chosenMode ?? (hasExchange ? .exchange : .context)
            let results = locations(clips, groups: groups, mode: mode)
            let marked = results.filter(\.marked)
            let filterable = mode.canListen && !marked.isEmpty && marked.count < results.count
            let items = markedOnly && filterable ? marked : results
            let picker = Picker("显示范围", selection: Binding(get: { mode }, set: { chosenMode = $0 })) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Section {
                if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) }
                else { picker.pickerStyle(.segmented) }
                if filterable {
                    Toggle("只看重点 · \(marked.count) 处", isOn: $markedOnly)
                        .accessibilityIdentifier("markedVoices")
                }
                if mode == .exchange {
                    if items.isEmpty {
                        Text("暂未找到明显的接话，可到「前后文」回听。").foregroundStyle(.secondary)
                    } else {
                        Label("疑似交谈 · \(items.count) 处", systemImage: "bubble.left.and.bubble.right")
                            .font(.headline).accessibilityIdentifier("voiceExchanges")
                    }
                } else if items.isEmpty {
                    Text(mode == .review ? "已分析的录音中暂无待核对片段。" : "暂未匹配到你的声音，原录音仍可回听。")
                        .foregroundStyle(.secondary)
                }
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    HStack {
                        Button {
                            player.stop()
                            destination = Destination(clip: item.clip, time: item.range.start)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(item.label, systemImage: item.marked ? "bookmark.fill" : "headphones")
                                    .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink)
                                let first = i == 0 || items[i - 1].clip.id != item.clip.id
                                if let snippet = item.snippet(firstInFile: first) {
                                    Text(snippet).font(.subheadline).foregroundStyle(Palette.detail).lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("voiceResult-\(i)")
                        if mode.canListen {
                            listen(item, in: clips).accessibilityIdentifier("listenTurn-\(i)")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if mode.canListen && !item.marked && voices.progress == nil {
                            Button("标记开头", systemImage: "bookmark") { mark(item) }
                                .tint(Palette.ink).disabled(book.busy || book.demo)
                        }
                    }
                }
            } footer: {
                let hint = mode.canListen && !items.isEmpty
                    ? "\n点右侧按钮试听开头，最多 15 秒，不改变续听位置。点时间打开原录音，左滑未标记的结果可标记开头。" : ""
                Text(mode.explanation + hint)
            }
        }
    }

    private func mark(_ item: Location) {
        player.stop()
        do {
            guard phase == .active, book.ready, !book.busy, voices.progress == nil,
                  voices.hits[item.clip.id] != nil, window?.contains(item.clip) != false,
                  rows.contains(where: { $0.id == item.clip.id && $0.start == item.clip.start && $0.duration == item.clip.duration })
            else { throw AudioMarks.Issue.unavailable }
            try book.changeMark(item.clip.id, at: item.range.start)
        } catch { markIssue = error.localizedDescription }
    }

    private func listen(_ item: Location, in clips: [Clip]) -> some View {
        let first = player.active?.parts.first
        let active = first?.id == item.clip.id && first?.start == item.range.start
        return Button {
            player.stop()
            guard !active, phase == .active, voices.enrolled, voices.progress == nil else { return }
            let analyzed = Set(clips.lazy.map(\.id).filter { voices.hits[$0] != nil })
            guard let excerpt = ConversationExcerpt(id: item.clip.id, span: item.range, in: rows, analyzed: analyzed)
                else { listenFailed = true; return }
            do { try player.play(excerpt, url: Files.audio) }
            catch { listenFailed = true }
        } label: {
            Image(systemName: active ? "stop.fill" : "play.fill")
                .font(.body.weight(.medium))
                .foregroundStyle(active ? Color.red : Palette.ink)
                .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain).disabled(voices.progress != nil)
        .accessibilityLabel(active ? "停止试听" : "试听开头")
        .accessibilityValue(item.label)
    }

    private struct Location {
        let clip: Clip
        let range: ConversationFocus.Span
        let marked: Bool
        var label: String {
            let a = Clock.format(clip.start.addingTimeInterval(range.start), "HH:mm:ss")
            let b = Clock.format(clip.start.addingTimeInterval(range.end), "HH:mm:ss")
            return "\(a) – \(b)" + (marked ? " · 有重点" : "")
        }
        func snippet(firstInFile: Bool) -> String? {
            guard clip.ready else { return firstInFile ? "回听原声" : nil }
            let passages = clip.passages()
            if let match = passages.last(where: { $0.start <= range.start && range.start - $0.start <= 12 })
                ?? passages.first(where: { $0.start > range.start && $0.start - range.start <= 12 }),
               match.start < range.end {
                return "附近原文 · " + match.text
            }
            guard firstInFile else { return nil }
            return passages.isEmpty ? "整段摘录 · " + clip.preview() : "回听原声"
        }
    }

    private func locations(_ clips: [Clip], groups: [String: ConversationFocus.Result], mode: Mode) -> [Location] {
        var items: [Location] = []
        for clip in clips {
            guard let group = groups[clip.id] else { continue }
            let spans: [ConversationFocus.Span]
            switch mode {
            case .exchange: spans = group.exchanges
            case .context: spans = group.conversations
            case .mine: spans = group.owner
            case .review: spans = group.conversations.isEmpty ? [.init(start: 0, end: clip.duration)] : []
            }
            items += spans.map { Location(clip: clip, range: $0, marked: group.isMarked($0)) }
        }
        return items
    }
}
