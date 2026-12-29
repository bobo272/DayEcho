import SwiftUI

/// Build the potentially large export only when a share target requests plain text.
private struct OriginalText: Transferable {
    let input: DigestRequest
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (item: OriginalText) in item.input.plainText })
    }
}

struct DigestPage: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var detail: Clip?
    @State private var appointment: Appointment?
    @State private var planSource: PlanSource?
    @State private var deferredRequest: DigestRequest?
    @State private var retryRequest: DigestRequest?
    @State private var choosingScope = false
    @State private var reviewing: SourceReview?
    @State private var preview: SourceReview?
    @State private var sharing: JournalShare?

    var body: some View {
        let rows = book.rows
        let included = rows.filter(\.participates)
        let day = book.key
        VStack(alignment: .leading, spacing: 22) {
            if let entry = book.entry {
                let privateSources = !book.demo && book.archive.includesExcludedText(entry)
                if privateSources {
                    Label("这篇日志曾使用已排除的记录。为避免误分享，请先按新范围重新整理。", systemImage: "hand.raised")
                        .font(.subheadline).foregroundStyle(Palette.detail)
                } else if entry.outdated == true {
                    Label("原文已校对。请核对旧日志或重新整理。", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(Palette.detail)
                } else if Set(entry.ids) != Set(included.map(\.id)) {
                    Label("有新内容或转写尚未完成，日志未覆盖全部记录。", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(Palette.detail)
                }
                VStack(alignment: .leading, spacing: 18) {
                    Text(entry.digest.journal)
                        .font(.system(.body, design: .serif)).lineSpacing(7).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("请核对重要信息").foregroundStyle(Palette.detail).font(.footnote)
                        Spacer()
                        if !privateSources {
                            Button {
                                sharing = JournalShare(day: day, entry: entry, demo: book.demo, initial: .journal)
                            } label: {
                                Label("分享", systemImage: "square.and.arrow.up").font(.subheadline.weight(.medium))
                            }.buttonStyle(.glass)
                        }
                    }
                }.paperPanel()
                let notes = entry.digest.notes
                if !notes.isEmpty {
                    section("课程与对话") {
                        ForEach(notes.indices, id: \.self) { i in
                            if i > 0 { Divider().padding(.vertical, 16) }
                            HStack(alignment: .firstTextBaseline) {
                                Text(notes[i].title).font(.headline)
                                Spacer(minLength: 8)
                                if !privateSources {
                                    Button {
                                        sharing = JournalShare(day: day, entry: entry, demo: book.demo, initial: .note(i))
                                    } label: {
                                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                                    }
                                    .accessibilityLabel("分享纪要，\(notes[i].title)")
                                    .accessibilityIdentifier("shareNote-\(i)")
                                }
                            }.padding(.bottom, 4)
                            Text(notes[i].body).lineSpacing(4).textSelection(.enabled)
                                .foregroundStyle(.primary.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
                            sources(notes[i].sourceIDs, rows)
                        }
                    }
                }
                if !entry.digest.tasks.isEmpty {
                    section("待办事项") {
                        ForEach(entry.digest.tasks.indices, id: \.self) { i in
                            let todo = entry.digest.tasks[i]
                            let done = entry.completed.contains(i)
                            if i > 0 { Divider().padding(.vertical, 14) }
                            Button { book.toggleTask(i, matching: todo, at: day) } label: {
                                HStack(alignment: .top, spacing: 11) {
                                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).foregroundStyle(done ? Palette.ink : .secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(todo.title).strikethrough(done).foregroundStyle(done ? Palette.detail : .primary)
                                        Text(todo.due ?? "未设截止时间").font(.footnote).foregroundStyle(Palette.detail)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(RowPress()).disabled(book.demo)
                            .accessibilityValue(done ? "已完成" : "未完成")
                            .sensoryFeedback(.selection, trigger: done)
                            .animation(reduceMotion ? nil : .snappy, value: done)
                            sources(todo.sourceIDs, rows).padding(.leading, 34)
                        }
                    }
                }
                if !entry.digest.plan.isEmpty {
                    TimelineView(.everyMinute) { context in
                        plans(entry, day: day, privateSources: privateSources, now: context.date)
                    }
                    Text("这里显示原草案时间。实际安排以系统日历为准，拾声不会读取日历。")
                        .font(.footnote).foregroundStyle(Palette.detail).padding(.horizontal, 6)
                }
            }
            if !book.demo {
                if !rows.isEmpty {
                    Button { choosingScope = true } label: {
                        HStack(spacing: 8) {
                            let label = Label("整理范围", systemImage: "checklist")
                            let count = Text("\(included.count) / \(rows.count) 条").monospacedDigit()
                                .foregroundStyle(Palette.detail)
                            ViewThatFits(in: .horizontal) {
                                HStack {
                                    label.fixedSize()
                                    Spacer()
                                    count.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    label.labelStyle(.titleOnly)
                                    count.font(.subheadline)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        }.frame(minHeight: 44).paperPanel(14)
                    }.buttonStyle(RowPress()).accessibilityIdentifier("summaryScope")
                        .accessibilityLabel("整理范围")
                        .accessibilityValue("已选 \(included.count) 条，共 \(rows.count) 条")
                }
                actions(day: day, rows: rows, included: included, input: book.journalInput)
            }
        }
        .sheet(isPresented: $choosingScope) { SummaryScope(day: day) }
        .sheet(item: $reviewing) { SourceReviewPage(review: $0) }
        .sheet(item: $preview) { LocalDigestSheet(selection: $0) }
        .sheet(item: $sharing) { JournalShareSheet(share: $0) }
        .planEditor($appointment, in: book)
        .sheet(item: $planSource) { source in
            ClipEditor(clip: source.clip, search: source.quote, focusTime: source.offset)
        }
        .alert("再次提交整理？", isPresented: Binding(
            get: { retryRequest != nil }, set: { if !$0 { retryRequest = nil } }
        ), presenting: retryRequest) { input in
            Button("取消", role: .cancel) {}
            Button("确认重试") { send(input) }
        } message: { input in
            Text("上次提交后未能保存新日志。将重新发送 \(input.date) 的 \(input.clips.count) 条文字，可能再次消耗额度。")
        }
        .alert("连接 Mac 后整理一次？", isPresented: Binding(
            get: { deferredRequest != nil }, set: { if !$0 { deferredRequest = nil } }
        ), presenting: deferredRequest) { input in
            Button("连接后整理") { book.queueSummary(input) }
            Button("取消", role: .cancel) {}
        } message: { input in
            let caution = book.archive.unconfirmedSummaries?[input.date]?.holds(input) == true
                ? "重试可能再次消耗额度。" : ""
            Text("将在 24 小时内，拾声打开且连上 Mac 时，把 \(input.date) 的 \(input.clips.count) 条文字经 Mac 提交给 Codex。使用订阅额度，不发送录音。文字或授权改变后自动取消。\(caution)")
        }
    }

    private func submit(_ input: DigestRequest) {
        if book.archive.unconfirmedSummaries?[input.date]?.holds(input) == true {
            retryRequest = input
        } else { send(input) }
    }

    private func send(_ input: DigestRequest) {
        Task {
            guard book.key == input.date else { return }
            await book.makeDigest(input.date, reviewed: input)
        }
    }

    private func plans(_ entry: JournalEntry, day: String, privateSources: Bool, now: Date) -> some View {
        section("日程草案") {
            ForEach(entry.digest.plan.indices, id: \.self) { i in
                let plan = entry.digest.plan[i]
                let start = Clock.parse(plan.start)
                let state = CalendarDraft(plan, start: start, saved: entry.scheduled.contains(i),
                                          outdated: privateSources || entry.outdated == true, now: now)
                if i > 0 { Divider().padding(.vertical, 15) }
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(plan.title).font(.headline)
                        if state == .saved {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                        }
                    }
                    Text("\(plan.start) · \(plan.minutes) 分钟 · \(state.label(for: plan))")
                        .font(.footnote).foregroundStyle(Palette.detail)
                    if !privateSources && entry.outdated != true && plan.evidence != nil {
                        PlanSourceLink(plan: plan, day: day, selection: $planSource)
                    }
                    if let start {
                        CalendarAction(item: .init(id: i, day: day, plan: plan, start: start),
                                       state: state, identifier: "journalCalendar", selection: $appointment)
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(day: String, rows: [Clip], included: [Clip], input: DigestRequest) -> some View {
        let ready = input.clips
        if rows.contains(where: { $0.restored != nil }) {
            Label("这一天有从备份恢复的文字。每日自动汇总会跳过这一天，手动整理时只使用选中的文字。", systemImage: "lock.doc")
                .font(.footnote).foregroundStyle(Palette.detail)
        }
        if !ready.isEmpty && ready.count < included.count {
            Text("选中记录中有 \(included.count-ready.count) 条未转写，本次只整理已有文字。")
                .font(.footnote).foregroundStyle(Palette.detail)
        }
        if !ready.isEmpty {
            Button { preview = .init(input: input) } label: {
                Label("本机摘要预览", systemImage: "iphone")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("localPreview")
            .accessibilityHint("仅在这台 iPhone 上生成，不替换日志")
        }
        if ready.isEmpty {
            ContentUnavailableView {
                Label("还没有可整理的文字", systemImage: "book.pages")
            } description: {
                Text(!rows.isEmpty && included.isEmpty ? "已排除所有记录。可在整理范围中重新选择。" : "先写一条手记，或等选中的录音转写完成。")
            } actions: {
                Button("查看时间线") { book.tab = 0 }.primaryAction()
            }
        } else if !book.cloudText {
            DigestSetup(input: input)
        } else {
            let prior = book.archive.unconfirmedSummaries?[day]
            let retry = prior?.holds(input) == true
            let recoverable = prior.map { book.canRetrieve($0, for: input) } ?? false
            if book.writingDay == nil, let prior, retry {
                VStack(alignment: .leading, spacing: 6) {
                    Label("上次整理未保存", systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                    Group {
                        if recoverable && book.localNetworkDenied {
                            Text("请先允许拾声访问本地网络，再从 Mac 取回日志。")
                        } else if recoverable {
                            Text("Mac 可能已完成整理。取回时只查询编号，不重发原文，也不消耗模型额度。")
                        } else if !book.autoJournal {
                            Text("请先核对已有日志。重试可能再次使用额度。")
                        } else if Date.now < prior.resumeAfter {
                            let until = Clock.format(prior.resumeAfter, "M月d日 HH:mm")
                            Text("这一天的自动整理暂停至 \(until)。相同文字仍需手动重试。")
                        } else {
                            Text("已暂停自动重发。请核对文字后手动重试。")
                        }
                    }.font(.footnote).foregroundStyle(Palette.detail)
                    if recoverable && book.localNetworkDenied {
                        Button("连接设置") { book.tab = 2 }
                            .buttonStyle(.glass).controlSize(.large).padding(.top, 6)
                            .accessibilityIdentifier("retrieveSettings")
                    } else if recoverable {
                        Button { Task { await book.retrieve(prior, for: input) } } label: {
                            Label("从 Mac 取回", systemImage: "arrow.down.doc")
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }.primaryAction().accessibilityIdentifier("retrieveJournal")
                            .padding(.top, 6)
                        Button { submit(input) } label: {
                            Text("重试整理…").font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.accessibilityIdentifier("submitJournal")
                            .accessibilityHint("重新提交文字，可能再次消耗额度")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).paperPanel(16)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("summaryRetryNotice")
            } else if book.autoJournal, book.archive.attemptedToday(day), book.writingDay == nil,
               book.entry?.outdated == true || Set(book.entry?.ids ?? []) != Set(ready.map(\.id)) {
                Label("今天已尝试自动整理。仍可手动重试。", systemImage: "clock")
                    .font(.footnote).foregroundStyle(Palette.detail)
            }
            if let pending = book.archive.queuedSummaries?[day] {
                VStack(alignment: .leading, spacing: 12) {
                    Label(book.localNetworkDenied ? "需要本地网络权限" : "等待连接 Mac",
                          systemImage: book.localNetworkDenied ? "exclamationmark.circle" : "clock.arrow.circlepath")
                        .font(.headline)
                    Text("\(pending.count) 条文字 · \(Clock.format(pending.expires, "M月d日 HH:mm")) 前有效。保持拾声打开，连上后自动整理一次。")
                        .font(.subheadline).foregroundStyle(Palette.detail)
                    if book.autoJournal {
                        Text("取消本次请求不影响每日自动汇总。").font(.footnote).foregroundStyle(Palette.detail)
                    }
                    if let reason = book.connectionIssue {
                        Text(reason).font(.footnote).foregroundStyle(Palette.detail)
                    }
                    MacRetryHint()
                    let controls = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    controls {
                        if book.localNetworkDenied {
                            LocalNetworkSettingsButton().buttonStyle(.glass)
                        } else if book.writingDay == nil {
                            Button(book.checkingMac ? "正在重连…" : "重连并继续") {
                                Task { await book.checkMacAndResume() }
                            }.buttonStyle(.glass).disabled(book.checkingMac)
                                .accessibilityIdentifier("resumeQueued")
                        }
                        Button("取消等待") { book.cancelSummary(day, id: pending.id) }.buttonStyle(.glass)
                    }.controlSize(.large)
                }.paperPanel()
            } else if let writing = book.writingDay {
                ProgressView(book.retrievingResult ? "正在取回 \(writing) 的日志…" : "正在整理 \(writing) 的记录…")
                    .frame(maxWidth: .infinity)
            } else if !recoverable, book.connected, book.health == nil, book.approvedSummary == "codex" {
                VStack(alignment: .leading, spacing: 12) {
                    let title = book.localNetworkDenied ? "需要本地网络权限" : "Mac 暂时离线"
                    Label(book.checkingMac ? "正在连接 Mac" : title, systemImage: "laptopcomputer")
                        .font(.headline)
                    if !book.checkingMac {
                        Text(book.connectionIssue ?? "可先导出原文，或约定在 Mac 连上后用 Codex 整理。")
                            .font(.subheadline).foregroundStyle(Palette.detail)
                    }
                    MacRetryHint()
                    if book.localNetworkDenied {
                        LocalNetworkSettingsButton().buttonStyle(.glass)
                    }
                    Button {
                        deferredRequest = input
                    } label: {
                        Label("连接后整理", systemImage: "clock").frame(maxWidth: .infinity)
                    }.primaryAction().controlSize(.large)
                    Button(retry ? "现在重试…" : "现在重试") { submit(input) }
                        .frame(maxWidth: .infinity).disabled(book.checkingMac)
                }.paperPanel()
            } else if !recoverable {
                Button { submit(input) } label: {
                    let title = book.entry == nil ? "生成日记和计划" : "重新整理当天记录"
                    Label(retry ? "重试整理…" : title, systemImage: retry ? "arrow.clockwise" : "book.pages")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.primaryAction().controlSize(.large).accessibilityIdentifier("submitJournal")
                if let budget = book.health?.digestBudget,
                   budget.remaining <= 3 || input.clips.reduce(0, { $0 + $1.text.utf8.count }) >= 40_000 {
                    Label(budget.availability, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Palette.detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        if !ready.isEmpty {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Button { reviewing = SourceReview(input: input) } label: {
                    Label("核对原文", systemImage: "doc.text.magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.accessibilityIdentifier("openSourceReview")
                let name = included.count == rows.count ? "导出当天原文" : "导出所选原文"
                ShareLink(item: OriginalText(input: input), preview: SharePreview(Text(name))) {
                    Label(typeSize.isAccessibilitySize ? "导出原文" : name, systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel(Text(name))
                }
            }.font(.subheadline.weight(.medium))
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.leading, 5).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: content).paperPanel()
        }
    }

    private func sources(_ ids: [String], _ rows: [Clip]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 15) {
                ForEach(rows.filter { ids.contains($0.id) }) { clip in
                    Button { detail = clip } label: {
                        Label("原文 \(Clock.time(clip.start))", systemImage: "text.quote")
                            .font(.footnote.weight(.medium)).frame(minHeight: 44).contentShape(.rect)
                    }
                }
            }
        }.padding(.top, 3).padding(.bottom, -6)
    }
}
