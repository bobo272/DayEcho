import SwiftUI

struct JournalShareSheet: View {
    let share: JournalShare
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<JournalShare.Item>
    @State private var choosing: Bool
    @State private var markdown = false

    init(share: JournalShare) {
        self.share = share
        _selected = State(initialValue: share.items.contains(share.initial) ? [share.initial] : [])
        _choosing = State(initialValue: share.initial == .journal)
    }

    var body: some View {
        NavigationStack {
            if share.isCurrent(in: book.archive, demo: book.demo) {
                selection
            } else {
                ContentUnavailableView("内容已变化", systemImage: "arrow.clockwise",
                                       description: Text("请关闭预览，在日志里重新核对内容和整理范围。"))
                    .toolbar { close }
            }
        }
    }

    private var selection: some View {
        let items = share.items
        let preview = markdown ? share.markdown(selected) : share.plainText(selected)
        return Form {
            Section {
                DisclosureGroup(isExpanded: $choosing) {
                    Button(selected.count == items.count ? "取消全选" : "全选") {
                        selected = selected.count == items.count ? [] : Set(items)
                    }.accessibilityIdentifier("selectAllJournal")
                    ForEach(items, id: \.self) { item in
                        choice(item)
                    }
                } label: {
                    LabeledContent("分享内容", value: "\(selected.count) / \(items.count) 项")
                }
            } footer: {
                if share.entry.outdated == true {
                    Label("原文已校对，预览仍是校对前的日志。请核实内容。", systemImage: "info.circle")
                }
            }
            Section("文字预览") {
                Picker("格式", selection: $markdown) {
                    Text("纯文本").tag(false)
                    Text("Markdown").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                if let preview {
                    Text(preview).lineSpacing(5).textSelection(.enabled)
                        .accessibilityIdentifier("journalPreview")
                } else {
                    Text("请选择要分享的内容。").foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let preview {
                ShareLink(item: preview) {
                    Label("分享所选文字", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .primaryAction()
                .accessibilityIdentifier("sendJournalSelection")
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
        }
        .navigationTitle("分享预览")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { close }
    }

    private var close: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("关闭", systemImage: "xmark") { dismiss() }
                .accessibilityIdentifier("closeJournalShare")
        }
    }

    private func choice(_ item: JournalShare.Item) -> some View {
        let digest = share.entry.digest
        let (category, title, id): (String, String, String) = switch item {
        case .journal: ("日记", "日记正文", "journal")
        case .note(let i): ("纪要", digest.notes[i].title, "note-\(i)")
        case .task(let i): ("待办", digest.tasks[i].title, "task-\(i)")
        case .plan(let i): ("日程", digest.plan[i].title, "plan-\(i)")
        }
        let on = selected.contains(item)
        return Button {
            if on { selected.remove(item) } else { selected.insert(item) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? Palette.ink : .secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if item != .journal { Text(category).font(.caption).foregroundStyle(.secondary) }
                    Text(title).foregroundStyle(.primary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityValue(on ? "已选" : "未选")
        .accessibilityIdentifier("journalItem-\(id)")
        .sensoryFeedback(.selection, trigger: on)
    }
}
