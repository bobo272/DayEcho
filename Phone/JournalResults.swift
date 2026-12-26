import SwiftUI

struct JournalResults: View {
    enum Kind: String { case entries = "日志与纪要", tasks = "待办事项" }
    let kind: Kind
    @State var query: String
    let open: (Date) -> Void
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var results = JournalSearch()
    @State private var displayed: Request?
    private struct Request: Equatable { let text: String; let revision: UInt }

    var body: some View {
        let request = Request(text: query, revision: book.archiveRevision)
        List {
            if kind == .entries {
                ForEach(results.entries) { item in
                    Button { open(item.date) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(Clock.format(item.date, "yyyy年M月d日"))
                                if item.outdated { Text("待更新") }
                            }.font(.caption).foregroundStyle(Palette.detail)
                            if item.title != "日志" { Text(item.title).font(.headline) }
                            Text(item.excerpt).lineLimit(typeSize.isAccessibilitySize ? 6 : 3).lineSpacing(3)
                        }
                        .padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("journalMatch")
                    .accessibilityHint("查看当天日志")
                }
            } else {
                let remaining = results.remaining
                if remaining > 0 {
                    Section("未完成 · \(remaining)") {
                        ForEach(results.tasks.prefix(remaining)) { taskRow($0) }
                    }
                }
                if results.tasks.count > remaining {
                    Section("已完成 · \(results.tasks.count - remaining)") {
                        ForEach(results.tasks.dropFirst(remaining)) { taskRow($0) }
                    }
                }
            }
        }
        .disabled(request != displayed)
        .overlay {
            if request != displayed {
                ProgressView().accessibilityLabel("正在查找")
            } else if kind == .entries ? results.entries.isEmpty : results.tasks.isEmpty {
                if !query.isEmpty { ContentUnavailableView.search(text: query) }
                else { ContentUnavailableView("暂无\(kind.rawValue)", systemImage: kind == .tasks ? "checklist" : "book.pages") }
            }
        }
        .navigationTitle(kind.rawValue)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: kind == .tasks ? "事项或日期" : "日志或日期")
        .task(id: request) {
            if !request.text.isEmpty {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            let archive = book.archive
            let work = Task.detached(priority: .userInitiated) { JournalSearch(request.text, in: archive) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, request.revision == book.archiveRevision else { return }
            results = found
            displayed = request
        }
    }

    private func taskRow(_ item: JournalSearch.Item) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                book.toggleTask(item.index, matching: item.task, at: item.day)
            } label: {
                Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.completed ? Palette.ink : Palette.detail)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(item.completed ? "标记为未完成" : "标记为已完成")
            .accessibilityValue(item.task.title).accessibilityIdentifier("taskCheck")
            .sensoryFeedback(.selection, trigger: item.completed)
            Button { open(item.date) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.task.title).strikethrough(item.completed)
                        .foregroundStyle(item.completed ? Palette.detail : .primary)
                    if let due = item.due {
                        Text("截止 \(Clock.format(due, "yyyy年M月d日 HH:mm"))")
                            .font(.subheadline)
                            .foregroundStyle(!item.completed && due < .now ? Color.red : Palette.detail)
                    }
                    Text("\(Clock.format(item.date, "yyyy年M月d日")) 的日志")
                        .font(.caption).foregroundStyle(Palette.detail)
                }
                .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("查看当天日志")
            .accessibilityIdentifier("taskSource")
        }
    }
}
