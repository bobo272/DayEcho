import SwiftUI

/// Changes take effect on disk as soon as a row is toggled.
struct SummaryScope: View {
    let day: String
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var query = ""
    @State private var result: ScopeSearch.Result?
    @State private var window: SummaryWindow?
    @State private var choosingTime = false
    @State private var preview: SourceReview?
    @State private var proposed: ScopeDecision?
    @State private var restoration: ScopeDecision?
    @State private var failure = ""

    var body: some View {
        let rows = !book.demo && book.key == day ? book.rows : book.archive.clips(on: day)
        let search = ScopeSearch(day: day, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                                 revision: book.archiveRevision)
        let found = search.matches(rows, using: result)
        let searching = found == nil
        let matching = found ?? []
        let visible = window.map { matching.filter($0.contains) } ?? matching
        let filtered = window != nil || !search.query.isEmpty
        let selected = visible.filter(\.participates)
        let outside = filtered && !searching ? rows.filter(\.participates).count - selected.count : 0
        let approved = rows.filter(\.summaryReady).count
        NavigationStack {
            List {
                Section {
                    LabeledContent(day, value: "可整理 \(approved) 条")
                    if let window {
                        Button { self.window = nil } label: {
                            HStack {
                                Label(window.label, systemImage: "clock").monospacedDigit()
                                Spacer()
                                Image(systemName: "xmark.circle.fill")
                            }.frame(minHeight: 44)
                        }
                        .accessibilityLabel("清除时段")
                        .accessibilityValue(window.label)
                    }
                    if filtered, !searching, !book.demo, book.ready, book.key == day {
                        let count = selected.filter(\.ready).count
                        if count > 0 {
                            Button {
                                guard let selection = SourceReview(matching: selected, in: book.journalInput) else {
                                    failure = "文字已变化，请重新核对。"
                                    return
                                }
                                preview = selection
                            } label: {
                                Label("本机预览匹配的 \(count) 条", systemImage: "iphone")
                            }
                            .accessibilityIdentifier("previewMatches")
                            .accessibilityHint("只预览已勾选的文字，不更改当天整理范围。")
                        }
                    }
                    if outside > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("还有 \(outside) 条已选记录未显示")
                                .font(.footnote).foregroundStyle(Palette.detail)
                            if !selected.isEmpty {
                                Button("只保留匹配项") {
                                    proposed = ScopeDecision(.keep, matches: visible, in: rows)
                                }.buttonStyle(.borderless).frame(minHeight: 44)
                            }
                        }
                    }
                    if !searching, let restoration, restoration.stillCurrent(rows) {
                        Button("恢复刚移除的 \(restoration.ids.count) 条", systemImage: "arrow.uturn.backward") {
                            proposed = restoration
                        }.frame(minHeight: 44).accessibilityIdentifier("restoreScope")
                    }
                    if book.archive.queuedSummaries?[day] != nil {
                        Label("更改待发文字会取消这次「连接后整理」。", systemImage: "clock")
                            .font(.footnote).foregroundStyle(Palette.detail)
                    }
                } footer: {
                    Text("更改立即保存。未选记录不用于之后的日记、待办和当天原文导出，仍可在本机查找与加密备份。")
                }
                Section {
                    if searching {
                        ProgressView("正在查找…").frame(maxWidth: .infinity)
                    } else if visible.isEmpty {
                        if window != nil {
                            ContentUnavailableView("这个时段没有匹配记录", systemImage: "clock",
                                                   description: Text("试试其他时段，或清除搜索条件。"))
                        } else { ContentUnavailableView.search(text: query) }
                    } else {
                        // A second sheet can expose covered list rows to accessibility during source review.
                        ForEach(preview == nil ? visible : []) { row in
                            Button {
                                change(!row.participates, [row.id])
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: row.participates ? "checkmark.circle.fill" : "circle")
                                        .font(.title2)
                                        .foregroundStyle(row.participates ? Palette.ink : Palette.detail)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("\(Clock.time(row.start))  ·  \(row.origin)")
                                            .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.detail)
                                        Text(row.ready ? row.preview(matching: query) : "等待转写").lineLimit(3)
                                            .foregroundStyle(.primary)
                                    }
                                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .padding(.vertical, 4).contentShape(.rect)
                            }
                            .buttonStyle(RowPress())
                            .accessibilityValue(row.participates ? "参与整理" : "不参与整理")
                            .accessibilityAddTraits(row.participates ? .isSelected : [])
                        }
                    }
                } header: {
                    let layout = size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                        : AnyLayout(HStackLayout())
                    layout {
                        if !searching { Text("已选 \(selected.count) / \(visible.count)") }
                        if !size.isAccessibilitySize { Spacer() }
                        if !visible.isEmpty {
                            if selected.isEmpty {
                                Button(filtered ? "选择匹配项" : "全选") {
                                    proposed = ScopeDecision(.include, matches: visible, in: rows)
                                }.frame(minHeight: 44)
                            } else {
                                Button(filtered ? "取消匹配项" : "全部取消") {
                                    change(false, Set(selected.map(\.id)))
                                }.frame(minHeight: 44)
                            }
                        }
                    }
                } footer: {
                    Text("新收到的片段不会沿用筛选。录音转写方式和已有日志不受影响。已发送的请求无法撤回。")
                }
            }
            .navigationTitle("整理范围")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: size.isAccessibilitySize ? .automatic : .always),
                        prompt: size.isAccessibilitySize ? "查找" : "查找文字、来源或时间")
            .scrollDismissesKeyboard(.interactively)
            .task(id: search) {
                guard !search.query.isEmpty else { result = nil; return }
                let work = Task.detached(priority: .userInitiated) { search.find(in: rows) }
                let value = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                if !Task.isCancelled { result = value }
            }
            .toolbar {
                if Clock.interval(day) != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("时段", systemImage: "clock") { choosingTime = true }
                            .disabled(searching)
                            .accessibilityLabel("按时段筛选").accessibilityIdentifier("scopeTime")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("finishSummaryScope")
                }
            }
            .sheet(isPresented: $choosingTime) {
                if let interval = Clock.interval(day) {
                    ScopeTimeSheet(day: interval, rows: matching, window: $window)
                }
            }
            .sheet(item: $preview) { LocalDigestSheet(selection: $0) }
            .alert(confirmationTitle,
                   isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }),
                   presenting: proposed) { decision in
                Button(decision.kind == .keep ? "确认保留" : "允许参与整理") {
                    guard decision.stillCurrent(book.archive.clips(on: day)) else {
                        failure = "当天记录已变化，请重新核对整理范围。"
                        return
                    }
                    change(decision.kind == .include, decision.ids, restore: decision.restoration)
                }
                Button("取消", role: .cancel) {}
            } message: { decision in
                if decision.kind == .keep {
                    if size.isAccessibilitySize {
                        Text("移除 \(decision.ids.count) 条，不删原文和录音。")
                    } else {
                        Text("从当天整理范围移除 \(decision.ids.count) 条。录音和文字会保留，未选记录仍不参与。")
                    }
                } else {
                    Text("开启文字整理后，选中的文字可在手动整理或已授权的每日自动汇总时发送。")
                }
            }
            .alert("未更改整理范围", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
                Button("好", role: .cancel) {}
            } message: { Text(failure) }
        }
    }

    private var confirmationTitle: String {
        guard let proposed else { return "" }
        if proposed.kind == .keep {
            return size.isAccessibilitySize ? "只保留 \(proposed.kept) 条？" : "只保留匹配的 \(proposed.kept) 条已选记录？"
        }
        return "让这 \(proposed.ids.count) 条记录参与整理？"
    }

    private func change(_ include: Bool, _ ids: Set<String>, restore: ScopeDecision? = nil) {
        do {
            try book.setParticipation(include, ids: ids, day: day)
            restoration = restore
        } catch { failure = error.localizedDescription }
    }
}
