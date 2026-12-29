import SwiftUI

struct TimelinePage: View {
    @EnvironmentObject var book: JournalStore
    @Binding var detail: Clip?
    @Binding var adding: Bool
    @Binding var files: Bool
    let namespace: Namespace.ID
    @State private var retryReview: TranscriptRetry?
    @State private var showingSessions = false
    @State private var checkingSetup = false
    @State private var period = DayTimeline.Period.day
    @State private var filter = RecordFilter.all
    @AppStorage("timelineNewestFirst") private var newestFirst = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var watchActivity: WatchStatus? {
        guard let report = book.watchReport, Calendar.current.isDateInToday(book.day),
              report.unreadableCount > 0 || (Calendar.current.isDateInToday(report.date) &&
                (report.active || report.pending > 0)) else { return nil }
        return report
    }

    private var showReview: Bool {
        !book.demo && Calendar.current.isDateInToday(book.day) && book.incomingReview.needsAttention
    }

    var body: some View {
        let timeline = book.timeline
        let rows = timeline.rows
        let selected = period != .day || filter != .all
        let fold = !book.demo && !selected
        let visible = timeline.visible(period: period, filter: filter, newestFirst: !book.demo && newestFirst,
                                       foldRecordings: fold)
        let key = book.key
        let sessions = book.demo ? [] : (book.archive.sessions ?? []).filter { $0.day == key }
        // Only the rows are lazy. Two nested height estimates can keep invalidating each other.
        VStack(alignment: .leading, spacing: 18) {
            let review = showReview
            if watchActivity != nil || review {
                NavigationLink {
                    RecordingHistory()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "applewatch").font(.title2.weight(.medium)).foregroundStyle(Palette.ink)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            if let report = watchActivity {
                                let time = Calendar.current.isDateInToday(report.date)
                                    ? Clock.time(report.date) : Clock.format(report.date, "M月d日 HH:mm")
                                Text("手表上次报告 · \(time)")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.detail)
                                if report.active || report.pending > 0 {
                                    Text(report.active
                                         ? "\(report.label) · 待确认 \(report.pending) 段"
                                         : "等待手机确认 \(report.pending) 段")
                                        .font(.headline).foregroundStyle(.primary)
                                }
                                if report.unreadableCount > 0 {
                                    Label("手表上有 \(report.unreadableCount) 段待检查", systemImage: "exclamationmark.circle")
                                        .font(.headline).foregroundStyle(.primary)
                                }
                            }
                            if review {
                                Label(book.incomingReview.title, systemImage: "exclamationmark.circle")
                                    .font(.headline).foregroundStyle(.primary)
                                Text("查看手机接收情况").font(.subheadline).foregroundStyle(Palette.detail)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }.paperPanel(16)
                }.buttonStyle(RowPress())
                    .accessibilityIdentifier(review ? "incomingReview" : "recentWatchReport")
            }
            if !book.demo && book.waitingForModel {
                let waiting = rows.filter { $0.waitingLocally(uploading: book.uploading) }.count
                if waiting > 0 {
                    VStack(alignment: .leading, spacing: 9) {
                        Label(book.model, systemImage: "waveform").font(.headline)
                        Text(book.localModel?.availability == .unavailable
                             ? "\(waiting) 段录音已保存在手机，打开录音可以回听并手动补写。"
                             : "\(waiting) 段录音已保存在手机，模型就绪后会继续转写。")
                            .font(.subheadline).foregroundStyle(Palette.detail)
                        Button("转写设置") { book.tab = 2 }.buttonStyle(.glass)
                    }.paperPanel().accessibilityIdentifier("waitingForLocalModel")
                }
            }
            let waiting = selected ? visible.filter(\.awaitingMac) : timeline.waitingForMac
            if !book.demo, book.uploading, book.waitingForMac, !waiting.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Label("暂时连不上 Mac", systemImage: "wifi.slash").font(.headline)
                    Text("\(waiting.count) 段录音留在手机，连接恢复后继续转写。").font(.subheadline).foregroundStyle(Palette.detail)
                    if let reason = book.connectionIssue {
                        Text(reason).font(.footnote).foregroundStyle(Palette.detail)
                    }
                    MacRetryHint()
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                        : AnyLayout(HStackLayout())
                    layout {
                        Button(book.checkingMac ? "正在重连…" : "现在重连") {
                            Task { await book.checkMacAndResume() }
                        }.buttonStyle(.glass).disabled(book.checkingMac || book.busy)
                        Button("连接设置") { book.tab = 2 }.buttonStyle(.glass)
                    }
                    Button("改为本机转写", systemImage: "iphone") {
                        retryReview = book.reviewRetry(waiting, deviceOnly: true)
                    }.buttonStyle(.glass).accessibilityIdentifier("moveToDevice")
                }.paperPanel()
            }
            if let draft = book.draft, !book.demo, !rows.isEmpty {
                let stamp = Clock.format(draft.date, "M月d日 HH:mm")
                Button { adding = true } label: {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Label("继续写手记", systemImage: "square.and.pencil")
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(stamp).font(.footnote).foregroundStyle(Palette.detail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.glass).controlSize(.large)
                .accessibilityLabel("继续写手记").accessibilityValue(stamp)
            }
            if rows.isEmpty {
                welcome
            } else {
                if !book.demo && rows.contains(where: { $0.hasAudio && $0.origin == "Apple Watch" }) {
                    NavigationLink {
                        ConversationPage(voices: book.conversations)
                    } label: {
                        HStack {
                            Label("我的对话", systemImage: "person.wave.2")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
                        }.padding(.horizontal, 6)
                    }.buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("dayConversations")
                }
                if !book.demo && (rows.count > 1 || selected) {
                    TimelineControls(timeline: timeline, period: $period, filter: $filter, newestFirst: $newestFirst)
                }
                let failures = selected ? visible.filter(\.failedTranscript) : timeline.failedTranscripts
                if !book.demo && !failures.isEmpty {
                    Button {
                        retryReview = book.reviewRetry(failures)
                    } label: {
                        HStack(spacing: 8) {
                            Label("\(failures.count) 段转写失败", systemImage: "arrow.clockwise.circle")
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            Text("选择重试").foregroundStyle(Palette.ink)
                        }.font(.subheadline.weight(.medium)).padding(.horizontal, 5)
                            .frame(minHeight: 44).contentShape(.rect)
                    }.buttonStyle(RowPress()).accessibilityIdentifier("visibleRetries")
                }
                if visible.isEmpty {
                    ContentUnavailableView("没有符合条件的记录", systemImage: "line.3.horizontal.decrease",
                                           description: Text("换个时段或点「重置」查看这一天。"))
                }
                LazyVStack(spacing: 0) {
                    ForEach(visible) { row in
                        Group {
                            if fold, let series = timeline.recordings[row.id] {
                                NavigationLink {
                                    RecordingReview(first: row.id)
                                } label: {
                                    RecordingRow(start: row.start, series: series)
                                }
                                .buttonStyle(RowPress())
                                .accessibilityIdentifier("reviewRecording")
                            } else {
                                TimelineClipButton(row: row) { detail = row }
                                    .matchedTransitionSource(id: row.id, in: namespace)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if row.id != visible.last?.id {
                                Divider().padding(.leading, typeSize.isAccessibilitySize ? 16 : 65)
                            }
                        }
                        .id(row.id)
                    }
                }
                .background(Palette.surface, in: .rect(cornerRadius: 26))
                if !selected && book.entry == nil && rows.contains(where: \.summaryReady) {
                    Button { book.tab = 1 } label: {
                        Label("整理这一天", systemImage: "book.pages")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.primaryAction().controlSize(.large)
                }
            }
            if !book.demo && !sessions.isEmpty {
                DisclosureGroup(isExpanded: $showingSessions) {
                    ForEach(sessions, id: \.id) { session in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("开启 \(Clock.duration(session.elapsed))  ·  保存 \(Clock.duration(session.saved))")
                                if let reduction = session.reduction { Text("跳过约 \(reduction)% 的音频时长") }
                                if let a = session.startPercent, let b = session.endPercent { Text("手表电量  \(a)% → \(b)%") }
                                if let rate = session.drainPerHour {
                                    Text(String(format: "整表平均每小时下降 %.1f 个百分点", rate))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).font(.footnote).foregroundStyle(.secondary)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(Clock.time(session.startedAt))  \(session.continuous ? "完整录音" : "人声筛选")")
                                Text(session.reason).foregroundStyle(session.reason == "手动结束" ? Color.secondary : Color.orange)
                            }.font(.subheadline)
                        }.padding(.top, 10)
                    }
                } label: {
                    Label("录音与耗电", systemImage: "applewatch").font(.headline)
                }.paperPanel()
            }
        }
        .sheet(item: $retryReview) { TranscriptRetrySheet(review: $0) }
        .sheet(isPresented: $checkingSetup) { SetupChecklist() }
        .onChange(of: book.demo) { _, _ in period = .day; filter = .all }
        .onChange(of: book.lastManualInsert) { _, id in
            if selected, let id, !visible.contains(where: { $0.id == id }) {
                period = .day
                filter = .all
            }
        }
    }

    private var welcome: some View {
        let checkWatch = (watchActivity?.unreadableCount ?? 0) > 0
        return VStack(spacing: 18) {
            if !showReview {
                VStack(spacing: 9) {
                    Image(systemName: "applewatch.radiowaves.left.and.right")
                        .symbolRenderingMode(.hierarchical).font(.system(size: 45, weight: .medium)).foregroundStyle(.tint)
                        .padding(.bottom, 5).accessibilityHidden(true)
                    Text(checkWatch ? "在手表上检查录音" : watchActivity != nil ? "等待手表片段" :
                            (Calendar.current.isDateInToday(book.day) ? "今天还没有记录" : "这一天还没有记录"))
                        .font(.title3.weight(.semibold))
                    Text(checkWatch
                         ? "打开手表上的拾声，在「记录与同步」中点「重新检查」。"
                         : watchActivity == nil
                         ? book.watchConnection.hint
                         : "收到手表保存的片段后会显示在这里。\n轻点上次报告，查看同步说明。")
                        .font(.subheadline).lineSpacing(4).foregroundStyle(.primary.opacity(0.68))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button(book.draft == nil ? "写手记" : "继续写手记", systemImage: "square.and.pencil") { adding = true }
                    .primaryAction()
                Button("导入录音", systemImage: "square.and.arrow.down") { files = true }
                    .buttonStyle(.glass).accessibilityHint("选择 M4A、MP3、WAV 或 CAF 录音")
            }.font(.subheadline.weight(.semibold)).controlSize(.large)
            let links = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 20))
            links {
                if !book.demo && watchActivity == nil && !showReview {
                    Button { checkingSetup = true } label: {
                        Text("使用前检查").frame(minHeight: 44).contentShape(.rect)
                    }.accessibilityIdentifier("openSetup")
                    if !typeSize.isAccessibilitySize { Divider().frame(height: 14) }
                }
                Button { book.demo = true; book.tab = 1 } label: {
                    Text("查看示例日记").frame(minHeight: 44).contentShape(.rect)
                }
            }.font(.subheadline)
        }.frame(maxWidth: .infinity).padding(.vertical, 26)
    }
}

struct RowPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.045 : 0), in: .rect(cornerRadius: 22))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.982 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: configuration.isPressed)
    }
}

struct TimelineClipButton: View {
    @EnvironmentObject private var book: JournalStore
    let row: Clip
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            ClipRow(clip: row, working: book.activeID == row.id,
                    progress: book.activeID == row.id ? book.transcriptProgress : nil,
                    waitingForModel: book.waitingForModel && row.waitingLocally(uploading: book.uploading))
        }
        .buttonStyle(RowPress())
        .contextMenu {
            if !book.demo {
                Button(row.favorite == true ? "取消收藏" : "收藏",
                       systemImage: row.favorite == true ? "star.slash" : "star") {
                    book.toggleFavorite(row.id)
                }
                Button(row.participates ? "不参与整理" : "参与整理",
                       systemImage: row.participates ? "text.badge.minus" : "text.badge.plus") {
                    do { try book.setParticipation(!row.participates, ids: [row.id], day: row.day) }
                    catch { book.message = error.localizedDescription }
                }
                if row.ready { ShareLink("分享文字", item: row.text) }
            }
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    let working: Bool
    let progress: Double?
    let waitingForModel: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    private var note: Bool { clip.origin == "手记" }

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: note ? "pencil.line" : clip.origin == "文件导入" ? "square.and.arrow.down" : "waveform")
                    .font(.system(size: 17,weight: .semibold))
                    .foregroundStyle(note ? Color.orange : Palette.ink)
                    .frame(width: 36, height: 36)
                    .background((note ? Color.orange : Palette.ink).opacity(0.10), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text(Clock.time(clip.start)).font(.system(.headline,design: .rounded)).monospacedDigit()
                        .layoutPriority(1)
                    if !clip.participates {
                        Image(systemName: "minus.circle").foregroundStyle(Palette.detail)
                            .font(.caption).accessibilityLabel("不参与整理")
                    }
                    if !clip.markedSeconds.isEmpty {
                        Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.orange)
                            .accessibilityLabel("\(clip.markedSeconds.count) 处重点")
                    }
                    if clip.favorite == true {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("已收藏")
                    }
                    if !typeSize.isAccessibilitySize {
                        Text(clip.origin).font(.caption).foregroundStyle(Palette.detail).lineLimit(1)
                        Spacer(minLength: 0)
                        if clip.duration > 0 {
                            Text(Clock.duration(clip.duration)).font(.caption).foregroundStyle(Palette.detail).lineLimit(1)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                if typeSize.isAccessibilitySize {
                    Text(clip.origin + (clip.duration > 0 ? " · " + Clock.duration(clip.duration) : ""))
                        .font(.caption).foregroundStyle(Palette.detail)
                }
                if let second = clip.resumeAt {
                    Label("续听 " + AudioMarks.time(second), systemImage: "play.circle")
                        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink)
                }
                if clip.ready {
                    Text(clip.preview()).font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                        .lineSpacing(3).foregroundStyle(.primary.opacity(0.73))
                } else if let issue = clip.problem {
                    Label {
                        Text(issue).foregroundStyle(Palette.detail)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    }.font(.subheadline)
                } else {
                    HStack(spacing: 6) {
                        if working, let progress {
                            ProgressView(value: progress).progressViewStyle(.circular).controlSize(.small)
                            Text("正在转写 · \(progress, format: .percent.precision(.fractionLength(0)))").monospacedDigit()
                        } else if working {
                            ProgressView().controlSize(.small)
                            Text("正在转写")
                        } else {
                            Text(waitingForModel ? "等待普通话模型" : clip.pendingNetwork == true ? "等待连接 Mac" : "等待转写")
                        }
                    }.font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 17).padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}
