import SwiftUI

/// Changes take effect on disk as soon as a row is toggled.
struct SummaryScope: View {
    let day: String
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var query = ""
    @State private var proposed = Set<String>()
    @State private var confirm = false
    @State private var failure = ""

    var body: some View {
        let rows = book.archive.clips(on: day)
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(SearchTerm.init)
        let visible = terms.isEmpty ? rows : rows.filter { row in terms.allSatisfy { $0.matches(row) } }
        let selected = visible.filter(\.participates)
        let approved = rows.filter(\.summaryReady).count
        NavigationStack {
            List {
                Section {
                    LabeledContent(day, value: "可整理 \(approved) 条")
                    if book.archive.queuedSummaries?[day] != nil {
                        Label("更改待发文字会取消这次「连接后整理」。", systemImage: "clock")
                            .font(.footnote).foregroundStyle(Palette.detail)
                    }
                } footer: {
                    Text("更改立即保存。未选记录不用于之后的日记、待办和当天原文导出，仍可在本机查找与加密备份。")
                }
                Section {
                    if visible.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        ForEach(visible) { row in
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
                        Text("已选 \(selected.count) / \(visible.count)")
                        if !size.isAccessibilitySize { Spacer() }
                        if !visible.isEmpty {
                            if selected.isEmpty {
                                Button(terms.isEmpty ? "全选" : "选择匹配项") {
                                    proposed = Set(visible.map(\.id))
                                    confirm = true
                                }.frame(minHeight: 44)
                            } else {
                                Button(terms.isEmpty ? "全部取消" : "取消匹配项") {
                                    change(false, Set(selected.map(\.id)))
                                }.frame(minHeight: 44)
                            }
                        }
                    }
                } footer: {
                    Text("仅更改上方列出的记录。新收到的片段、录音转写方式和已生成的日志不受影响。已发送的请求无法撤回。")
                }
            }
            .navigationTitle("整理范围")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: size.isAccessibilitySize ? "查找" : "查找文字、来源或时间")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("finishSummaryScope")
                }
            }
            .alert("让这 \(proposed.count) 条记录参与整理？", isPresented: $confirm) {
                Button("允许参与整理") { change(true, proposed) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("开启文字整理后，选中的文字可在手动整理或已授权的每日自动汇总时发送。")
            }
            .alert("未更改整理范围", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
                Button("好", role: .cancel) {}
            } message: { Text(failure) }
        }
    }

    private func change(_ include: Bool, _ ids: Set<String>) {
        do { try book.setParticipation(include, ids: ids, day: day) }
        catch { failure = error.localizedDescription }
    }
}
