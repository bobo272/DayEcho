import AVFoundation
import Combine
import SwiftUI

struct ClipEditor: View {
    let clip: Clip?
    var search = ""
    var focusTime: TimeInterval? = nil
    private struct Sections: Identifiable {
        let id: String
        let rows: [TranscriptPassage]
        let initial: String
    }
    @State private var sections: Sections?
    @State private var retryReview: TranscriptRetry?
    @State private var macRequest: OneTimeTranscription?
    @State private var showingMarks = false
    @State private var showingParts = false
    @State private var activePart: Clip?
    @State private var series: PlaybackSeries?
    @State private var approved = [String]()
    @State private var completion = PlaybackCompletion()
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject var book: JournalStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var correction = TextCorrection()
    private var text: String { correction.text }
    private var changedText: Bool { TextCorrection.differs(text, current?.text ?? "") }
    private var needsReview: Bool { current.map { correction.needsReview($0.text) } ?? false }
    @State private var date = Date()
    @State private var draftID = UUID()
    @State private var includeText = true
    @State private var initialized = false
    @State private var closing = false
    @State private var draftFailed = false
    @State private var player: AVAudioPlayer?
    @State private var position = 0.0
    @State private var resumed = false
    @State private var playing = false
    @State private var seeking = false
    @AppStorage("playbackRate") private var speed = 1.0
    private let rates = [0.75, 1.0, 1.25, 1.5, 2.0]
    @State private var deletion = false
    @State private var discard = false
    @State private var error = ""
    @FocusState private var editing: Bool
    @State private var selectedIndex: Int?
    private var current: Clip? {
        guard let clip = activePart ?? clip else { return nil }
        let rows = book.archive.clips
        if let selectedIndex, rows.indices.contains(selectedIndex), rows[selectedIndex].id == clip.id {
            return rows[selectedIndex]
        }
        return rows.first { $0.id == clip.id } ?? clip
    }
    private var transcribing: Bool { clip != nil && book.activeID == (activePart ?? clip)?.id }
    private var draft: NoteDraft? {
        guard clip == nil, !book.demo, book.canStoreDraft, initialized, !closing else { return nil }
        return NoteDraft(id: draftID, date: date, text: text, excludedFromSummary: includeText ? nil : true)
    }
    private var hasChanges: Bool {
        !book.demo && (changedText || (clip == nil && book.draft?.id == draftID))
    }
    private var canSave: Bool {
        !book.demo && !transcribing && changedText && !needsReview &&
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let row = current {
                        metadata(row)
                        if row.hasAudio { playback(row).id(row.id) }
                    } else {
                        DatePicker(selection: $date) {
                            Label("记录时间", systemImage: "calendar")
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    if !book.demo {
                        VStack(alignment: .leading, spacing: 5) {
                            Toggle("文字参与整理", isOn: participation)
                                .font(.subheadline.weight(.medium))
                                .accessibilityIdentifier("clipParticipation")
                            if !participation.wrappedValue {
                                Text(clip == nil ? "保留在本机和备份中，不参与日记或批量导出。" :
                                     "不用于之后的日记、待办和当天原文导出。已生成的日志和转写设置保持不变。")
                                    .font(.footnote).foregroundStyle(Palette.detail)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Divider()
                    editor
                    if let row = current, !book.demo { deleteButton(row) }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(hasChanges)
            .navigationTitle(clip == nil ? "写手记" : "记录详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") {
                        if hasChanges { discard = true }
                        else { dismiss() }
                    }
                        .labelStyle(.iconOnly).accessibilityLabel("关闭")
                        .accessibilityIdentifier("clipEditorClose")
                        .alert(clip == nil ? "手记还未保存" : "要放弃未保存的更改吗？", isPresented: $discard) {
                            if let draft, !draft.isEmpty {
                                Button("存为草稿") { closeNote(keeping: draft) }
                            }
                            Button("放弃更改", role: .destructive) { closeNote(keeping: nil) }
                            Button("继续编辑", role: .cancel) {}
                        }
                }
                if !book.demo {
                    if let row = current {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(row.favorite == true ? "取消收藏" : "收藏",
                                   systemImage: row.favorite == true ? "star.fill" : "star") {
                                book.toggleFavorite(row.id)
                            }
                            .tint(row.favorite == true ? .orange : .primary)
                            .sensoryFeedback(.selection, trigger: row.favorite)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存", systemImage: "checkmark", action: save)
                            .labelStyle(.iconOnly).accessibilityLabel("保存")
                            .primaryAction()
                            .disabled(!canSave)
                    }
                }
            }
            .sheet(item: $retryReview) { TranscriptRetrySheet(review: $0) }
            .sheet(isPresented: $showingParts) {
                if let series, let row = current {
                    ContinuousPlayback(series: series, selection: row.id, approved: $approved) { id, offset in
                        showingParts = false
                        switchPart(id, autoplay: offset != nil, from: offset)
                    }
                    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.82), .large])
                    .presentationBackground(.regularMaterial)
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showingMarks) {
                if let row = current {
                    PlaybackMarks(id: row.id, showText: !changedText) { point in
                        showingMarks = false
                        guard let fresh = current, fresh.markedSeconds.contains(point) else { return }
                        seek(by: AudioMarks.playbackStart(point) - position, in: fresh)
                        if !playing { play(fresh) }
                    }
                    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
                    .presentationBackground(.regularMaterial)
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(item: $macRequest) { request in
                MacTranscriptSheet(request: request)
            }
            .sheet(item: $sections) { data in
                PlaybackSections(rows: data.rows, position: position, query: data.initial) { passage in
                    sections = nil
                    guard let row = current, row.hasAudio, row.id == data.id, !changedText else { return }
                    seek(by: passage.start - position, in: row)
                    if !playing { play(row) }
                }
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.72), .large])
                .presentationBackground(.regularMaterial)
                .presentationDragIndicator(.visible)
            }
            .alert("拾声", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
                Button("好", role: .cancel) {}
            } message: { Text(error) }
        }
        .onAppear {
            guard !initialized else { return }
            if let clip { selectedIndex = book.archive.clips.firstIndex { $0.id == clip.id } }
            if clip == nil, !book.demo, let note = book.draft {
                draftID = note.id
                correction.text = note.text
                date = note.date
                includeText = note.excludedFromSummary != true
            } else {
                correction = TextCorrection(current?.text ?? "")
                if let focusTime, let row = current, (0..<row.duration).contains(focusTime) {
                    position = focusTime
                } else if let seconds = current?.resumeAt {
                    position = Double(seconds)
                    resumed = true
                }
                date = Calendar.current.isDateInToday(book.day) ? .now : book.day
            }
            initialized = true
        }
        .task(id: draft) {
            guard let value = draft, !value.isEmpty, value != book.draft else { return }
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            guard !Task.isCancelled, draft == value else { return }
            persistDraft(value)
        }
        .onChange(of: phase) { _, next in
            if next != .active, let draft, !draft.isEmpty { persistDraft(draft) }
            if next != .active { approved = [] }
            if next == .background { finishListening() }
        }
        .task {
            guard clip == nil, !book.demo else { return }
            // Let the sheet acquire its final safe area before presenting the keyboard.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            editing = true
        }
        .onChange(of: current?.text) { _, updated in
            if let updated { correction.receive(updated) }
        }
        .onChange(of: book.archiveRevision, initial: true) { _, _ in refreshSeries() }
        .onChange(of: editing) { _, focused in if focused { approved = [] } }
        .onChange(of: hasChanges) { _, changed in if changed { approved = [] } }
        .onReceive(completion.events) { completed($0) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                suspendPlayback()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                suspendPlayback()
            }
        }
        .task(id: playing) {
            while playing, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard let player, playing, !Task.isCancelled else { return }
                if seeking { continue }
                if player.isPlaying {
                    position = player.currentTime
                } else {
                    // Leave a natural ending to the delegate. A stopped player is never permission to advance.
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    if self.player === player && playing && !player.isPlaying { suspendPlayback() }
                }
            }
        }
        .onDisappear { suspendPlayback() }
    }

    private func metadata(_ row: Clip) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            let icon = row.origin == "Apple Watch" ? "applewatch" : (row.duration > 0 ? "waveform" : "pencil.line")
            Label(row.origin, systemImage: icon).foregroundStyle(Palette.ink)
            if !typeSize.isAccessibilitySize { Spacer() }
            Text(Clock.format(row.start, "M 月 d 日  HH:mm")).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.subheadline.weight(.medium))
    }

    private func playback(_ row: Clip) -> some View {
        let points = row.markedSeconds
        return VStack(alignment: .leading, spacing: 14) {
            GeometryReader { frame in
                PlaybackWaveform(url: Files.audio(row.id), progress: position / max(row.duration, 0.01))
                    .frame(width: frame.size.width, height: frame.size.height)
                    .overlay {
                        Canvas { context, size in
                            for point in points {
                                let x = min(size.width - 3, max(3, size.width * Double(point) / row.duration))
                                context.fill(Path(CGRect(x: x - 1, y: 5, width: 2, height: size.height - 8)),
                                             with: .color(.orange.opacity(0.8)))
                                context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 0, width: 6, height: 6)), with: .color(.orange))
                            }
                        }.allowsHitTesting(false)
                    }
                    .contentShape(.rect)
                    .onTapGesture { point in
                        guard frame.size.width > 0 else { return }
                        let fraction = min(1, max(0, point.x / frame.size.width))
                        seek(by: row.duration * fraction - position, in: row)
                    }
            }
            .frame(height: 56).accessibilityHidden(true)
            HStack(spacing: 16) {
                Button { play(row) } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.title3.weight(.semibold)).frame(width: 28, height: 28)
                        .contentTransition(.symbolEffect(.replace))
                }
                .primaryAction().buttonBorderShape(.circle)
                .controlSize(.large)
                .accessibilityLabel(playing ? "暂停" : "播放")
                VStack(spacing: 2) {
                    Slider(value: $position, in: 0...max(row.duration, 0.01)) { dragging in
                        seeking = dragging
                        if dragging { resumed = false }
                        if !dragging { player?.currentTime = position }
                    }
                    .accessibilityLabel("录音进度")
                    .accessibilityValue(Clock.duration(position))
                    HStack {
                        Text(timecode(position))
                        Spacer()
                        Text(row.duration < 1 ? Clock.duration(row.duration) : timecode(row.duration.rounded()))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 9) {
                Button("后退 10 秒", systemImage: "gobackward.10") { seek(by: -10, in: row) }
                    .labelStyle(.iconOnly).disabled(position <= 0)
                Button("前进 10 秒", systemImage: "goforward.10") { seek(by: 10, in: row) }
                    .labelStyle(.iconOnly).disabled(position >= row.duration)
                if !book.demo {
                    let marked = points.contains(Int(exactly: min(position, row.duration.nextDown).rounded(.down)) ?? -1)
                    Button {
                        do { try book.changeMark(row.id, at: playing ? (player?.currentTime ?? position) : position) }
                        catch { self.error = error.localizedDescription }
                    } label: {
                        Image(systemName: marked ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(marked ? Color.orange : Palette.ink)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .disabled(marked || seeking)
                    .accessibilityLabel(marked ? "此处已标记" : "标记重点")
                    .accessibilityIdentifier("addMark")
                    .sensoryFeedback(.selection, trigger: points.count) { old, new in new > old }
                }
                Spacer(minLength: 1)
                Menu {
                    Picker("播放速度", selection: $speed) {
                        ForEach(rates, id: \.self) { rate in
                            Text(rate.formatted() + "×").tag(rate)
                        }
                    }
                } label: {
                    Text(speed.formatted() + "×").monospacedDigit().font(.subheadline.weight(.semibold))
                        .frame(minWidth: 42)
                }.accessibilityLabel("播放速度").accessibilityValue(speed.formatted() + " 倍")
            }
            .buttonStyle(.glass).controlSize(.large)
            .onChange(of: speed) { _, rate in player?.rate = Float(rate) }
            if resumed, !playing {
                HStack {
                    Text("上次听到 \(timecode(position))").foregroundStyle(.secondary)
                    Spacer()
                    Button("回到开头") {
                        seek(by: -position, in: row)
                        book.rememberPlayback(row.id, at: 0)
                    }
                }.font(.subheadline)
            }
            if let series, let index = series.rows.firstIndex(where: { $0.id == row.id }) {
                Button {
                    if playing { finishListening() }
                    showingParts = true
                } label: {
                    HStack {
                        Label(approved.isEmpty ? "连续片段" : "已开连播", systemImage: "list.bullet")
                        Spacer()
                        Text("\(index + 1) / \(series.rows.count)").monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.medium))
                    }.frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(RowPress()).disabled(hasChanges || seeking)
                .accessibilityIdentifier("openParts")
                .accessibilityValue("第 \(index + 1) 段，共 \(series.rows.count) 段")
                if hasChanges {
                    Text("校对尚未保存，已暂停切换片段。").font(.footnote).foregroundStyle(Palette.detail)
                }
            }
            if !points.isEmpty {
                Button { showingMarks = true } label: {
                    HStack {
                        Label("录音重点", systemImage: "bookmark.fill")
                        Spacer()
                        Text("\(points.count) 处").monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.medium))
                    }.frame(minHeight: 44).contentShape(.rect)
                }.buttonStyle(RowPress()).accessibilityIdentifier("openMarks")
            }
            if let cues = row.cues, cues.count >= 2 {
                if !changedText {
                    Button {
                        let rows = row.passages()
                        guard !rows.isEmpty else { error = "未能读取分段位置。仍可使用波形或进度条回听。"; return }
                        let term = search.split(whereSeparator: \.isWhitespace).map(String.init).first {
                            row.text.localizedStandardContains($0)
                        } ?? ""
                        sections = Sections(id: row.id, rows: rows, initial: term)
                    } label: {
                        HStack {
                            Label(search.isEmpty ? "按段回听" : "定位搜索结果", systemImage: "text.magnifyingglass")
                            Spacer()
                            Text("\(cues.count) 段").monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.medium))
                        }.frame(minHeight: 44).contentShape(.rect)
                    }.buttonStyle(RowPress()).accessibilityIdentifier("playbackSections")
                } else if initialized {
                    Text("保存校对后，原文的分段定位将移除。仍可使用波形回听。")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
            }
            if !book.demo {
                SaveRecording(clip: row, onBegin: suspendPlayback)
                    .font(.subheadline.weight(.medium)).buttonStyle(.glass)
                    .controlSize(.regular).frame(minHeight: 44)
            }
            if let issue = row.problem {
                Label {
                    Text(issue).foregroundStyle(Palette.detail)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }.font(.footnote)
            }
            if !row.ready {
                if transcribing {
                    if let progress = book.transcriptProgress {
                        ProgressView(value: progress) {
                            Text("正在本机转写")
                        } currentValueLabel: {
                            Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                        }
                    } else {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在转写…")
                        }.font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if book.waitingForModel && row.waitingLocally(uploading: book.uploading) {
                    Text(book.model).font(.footnote).foregroundStyle(.secondary)
                    LocalModelControls()
                } else {
                    Button("重试转写", systemImage: "arrow.clockwise") {
                        guard let review = book.reviewRetry([row]) else { return }
                        if review.onlineItems(in: review.initial).isEmpty {
                            do { try book.retry(review, selected: review.initial, useCloud: false) }
                            catch { self.error = error.localizedDescription }
                        } else { retryReview = review }
                    }.disabled(book.activeID == row.id || book.demo)
                        .accessibilityIdentifier("retryOne")
                    if book.uploading && row.canRetryOnline {
                        Text("可以在 iPhone 转写。选择云端会另行确认。").font(.footnote).foregroundStyle(.secondary)
                    } else if row.localOnly == true {
                        Text("这份录音仅在 iPhone 上转写。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !transcribing, !changedText, !needsReview, book.canOfferMacTranscript(row) {
                    Button("在 Mac 本机转写…", systemImage: "desktopcomputer") {
                        suspendPlayback()
                        if let current { macRequest = book.reviewMacTranscript(current) }
                    }.frame(minHeight: 44).accessibilityIdentifier("reviewMacTranscript")
                }
            }
        }
        .animation(.snappy, value: transcribing)
    }

    private func timecode(_ seconds: TimeInterval) -> String {
        AudioMarks.time(Int(exactly: seconds.rounded(.down)) ?? 0)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(clip == nil || current?.origin == "手记" ? "手记" : "原文").font(.title3.bold())
                if book.demo {
                    Label("示例只读", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                } else if clip == nil && (draftFailed || !book.canStoreDraft) {
                    Text("未能存稿，请手动保存").font(.caption).foregroundStyle(.orange)
                } else if let draft, !draft.isEmpty, book.draft == draft {
                    Text("草稿已存到本机").font(.caption).foregroundStyle(.secondary)
                } else if current != nil && !transcribing {
                    Text("可校对").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if editing {
                    Button("收起键盘", systemImage: "keyboard.chevron.compact.down") { editing = false }
                        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                } else if !text.isEmpty {
                    ShareLink(item: text) { Label("分享文字", systemImage: "square.and.arrow.up") }
                        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                        .accessibilityLabel("分享文字")
                }
            }
            .frame(minHeight: 42)
            if let row = current, needsReview {
                VStack(alignment: .leading, spacing: 10) {
                    Label("转写有更新，请先核对", systemImage: "text.badge.checkmark")
                        .font(.headline)
                    Text(row.text).textSelection(.enabled)
                    Text("下面保留了你正在编辑的内容。保存校对会替换这份新原文。")
                        .font(.footnote).foregroundStyle(Palette.detail)
                    Button("已核对，继续编辑") { correction.reviewed(row.text) }
                        .buttonStyle(.glass).accessibilityIdentifier("reviewNewTranscript")
                }
                .padding().background(.thinMaterial, in: .rect(cornerRadius: 18))
            }
            TextEditor(text: $correction.text)
                .focused($editing)
                .font(.body).lineSpacing(6)
                .scrollContentBackground(.hidden)
                .frame(minHeight: clip == nil && editing ? 150 : 260)
                .disabled(book.demo || transcribing)
                .accessibilityLabel(clip == nil ? "手记" : "原文")
                .overlay(alignment: .topLeading) {
                    if text.isEmpty && !transcribing {
                        Text(clip == nil ? "写下此刻的想法…" : "可在这里补写原文…")
                            .foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, -5)
        }
        .animation(.snappy, value: text.isEmpty)
    }

    private func deleteButton(_ row: Clip) -> some View {
        Button("删除…", systemImage: "trash", role: .destructive) { deletion = true }
            .font(.subheadline).frame(minHeight: 44)
            .disabled(book.activeID == row.id || book.writingDay != nil)
            .confirmationDialog("删除整条会一并移除引用它的日志。已加入系统日历的事件不会删除。", isPresented: $deletion, titleVisibility: .visible) {
                if row.hasAudio && row.ready {
                    Button("只删除本机录音，保留原文", role: .destructive) {
                        stop(); book.delete(row, audioOnly: true); dismiss()
                    }
                }
                Button("删除整条记录", role: .destructive) { stop(); book.delete(row, audioOnly: false); dismiss() }
                Button("取消", role: .cancel) {}
            }
    }

    private var participation: Binding<Bool> {
        Binding(get: { current?.participates ?? includeText }, set: { include in
            guard let row = current else { includeText = include; return }
            do { try book.setParticipation(include, ids: [row.id], day: row.day) }
            catch { self.error = error.localizedDescription }
        })
    }

    private func persistDraft(_ value: NoteDraft) {
        do { try book.saveDraft(value); draftFailed = false }
        catch { draftFailed = true }
    }

    private func closeNote(keeping value: NoteDraft?) {
        do {
            if let value { try book.saveDraft(value) }
            else if clip == nil { try book.discardDraft(draftID) }
            closing = true
            dismiss()
        } catch { self.error = "草稿操作未完成，请检查存储空间。" }
    }

    private func save() {
        guard canSave else { return }
        do {
            try book.saveText(text, for: current, date: date, draftID: clip == nil ? draftID : nil, includeText: includeText)
            closing = true
            dismiss()
        }
        catch { self.error = "保存未完成。\(error.localizedDescription)" }
    }

    private func refreshSeries() {
        guard let row = current, !book.demo, row.hasAudio, row.origin == "Apple Watch" else {
            series = nil
            return
        }
        series = PlaybackSeries(around: row.id, in: book.archive.clips)
        if series == nil { approved = []; showingParts = false }
    }

    private func switchPart(_ id: String, autoplay: Bool, from offset: TimeInterval? = nil) {
        guard !hasChanges, !editing, let live = current,
              let chain = PlaybackSeries(around: live.id, in: book.archive.clips),
              chain.rows.contains(where: { $0.id == id }),
              let i = book.archive.clips.firstIndex(where: { $0.id == id && $0.hasAudio }) else {
            approved = []
            return
        }
        let target = book.archive.clips[i]
        if !autoplay || offset != nil { finishListening() }
        activePart = target
        selectedIndex = i
        correction = TextCorrection(target.text)
        seeking = false
        resumed = !autoplay && target.resumeAt != nil
        position = resumed ? Double(target.resumeAt ?? 0) : (offset ?? 0)
        series = chain
        if autoplay { play(target) }
    }

    private func completed(_ event: PlaybackCompletion.End) {
        guard player === event.player, playing, let row = current else { return }
        guard event.success else {
            suspendPlayback()
            error = "播放中断，请检查这段录音。"
            return
        }
        stop()
        position = 0
        book.rememberPlayback(row.id, at: 0)
        guard !approved.isEmpty, !editing, !seeking, !hasChanges, !deletion, !discard,
              !showingParts, !showingMarks, sections == nil, error.isEmpty, phase == .active,
              let next = series?.next(after: row.id, approved: approved) else {
            approved = []
            return
        }
        switchPart(next.id, autoplay: true)
    }

    private func suspendPlayback() {
        approved = []
        finishListening()
    }

    private func finishListening() {
        if playing, !seeking, let player, player.isPlaying { position = player.currentTime }
        let recordPosition = focusTime == nil || player != nil || activePart != nil
        stop()
        if let row = current, row.hasAudio, recordPosition {
            book.rememberPlayback(row.id, at: position)
        }
    }

    private func seek(by interval: TimeInterval, in row: Clip) {
        resumed = false
        position = min(row.duration, max(0, position + interval))
        player?.currentTime = position
    }

    private func play(_ row: Clip) {
        if playing {
            player?.pause()
            position = player?.currentTime ?? position
            playing = false
            book.rememberPlayback(row.id, at: position)
            return
        }
        do {
            if player == nil { player = try AVAudioPlayer(contentsOf: Files.audio(row.id)) }
            resumed = false
            if position >= row.duration { position = 0 }
            player?.delegate = completion
            player?.enableRate = true
            player?.rate = Float(rates.contains(speed) ? speed : 1)
            player?.currentTime = position
            playing = player?.play() == true
            if !playing { approved = []; error = "无法播放该录音。" }
        } catch {
            approved = []
            self.error = "无法打开这段录音，请检查文件是否完整。"
        }
    }
    private func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
        playing = false
    }
}
