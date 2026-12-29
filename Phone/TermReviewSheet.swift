import SwiftUI

struct TermReviewSheet: View {
    let term: String
    let ids: [String]
    let saved: (String) -> Void
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var review: TermReview?
    @State private var selected = Set<Int>()
    @State private var replacement = ""
    @State private var confirm = false
    @State private var issue: String?
    @State private var saveError: String?

    private var value: String { replacement.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canReplace: Bool { !value.isEmpty && TextCorrection.differs(value, term) }

    var body: some View {
        NavigationStack {
            Group {
                if let review {
                    if review.hits.isEmpty {
                        ContentUnavailableView("没有能直接校对的词", systemImage: "text.magnifyingglass",
                            description: Text("请核对大小写和空格。跨段的词或定位损坏的原文需单独校对。"))
                    } else {
                        choices(review)
                    }
                } else if let issue {
                    ContentUnavailableView("请重新打开原文", systemImage: "arrow.clockwise",
                                           description: Text(issue))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("逐处校对")
            .navigationBarTitleDisplayMode(.inline)
            .alert("校对未保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(saveError ?? "") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancelTerm")
                }
            }
        }
        .task {
            let clips = book.archive.clips, ids = ids, word = term
            let work = Task.detached(priority: .userInitiated) { try TermReview(word, ids: ids, in: clips) }
            do {
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                if !Task.isCancelled { review = result }
            } catch where !Task.isCancelled { issue = error.localizedDescription }
            catch {}
        }
    }

    private func choices(_ review: TermReview) -> some View {
        List {
            Section {
                LabeledContent("原词", value: term)
                LabeledContent("改为") {
                    TextField("输入正确写法", text: $replacement)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .accessibilityIdentifier("replacement")
                }
            } footer: {
                Text("仅匹配这次录音中写法完全相同的词。勾选要改的地方，跨段的词请单独校对。")
            }
            Section("已选 \(selected.count) / \(review.hits.count) 处") {
                ForEach(review.hits) { hit in
                    let checked = selected.contains(hit.id)
                    Button {
                        if !selected.insert(hit.id).inserted { selected.remove(hit.id) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(checked ? Palette.ink : Palette.detail)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("第 \(hit.part) 段 · " + (hit.timed ? hit.passage.time : "无段内时间")
                                     + (hit.excluded ? " · 不导出" : ""))
                                    .font(.footnote).monospacedDigit().foregroundStyle(Palette.detail)
                                let word = Text(checked && canReplace ? value : term).bold().foregroundStyle(Palette.ink)
                                Text("\(hit.before)\(word)\(hit.after)").multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(checked ? [.isSelected] : [])
                    .accessibilityIdentifier("termHit-\(hit.id)")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button { confirm = true } label: {
                Text("保存所选 \(selected.count) 处").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).controlSize(.large).disabled(!canReplace || selected.isEmpty)
            .padding(.horizontal, 18).padding(.vertical, 8).accessibilityIdentifier("saveTerms")
            .confirmationDialog("仅修改所选 \(selected.count) 处？", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认校对") {
                    do {
                        try book.saveTerms(review, selected: selected, replacement: value)
                        saved(value)
                        dismiss()
                    } catch PassageCorrection.Issue.stale {
                        self.review = nil
                        issue = PassageCorrection.Issue.stale.localizedDescription
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将「\(term)」改为「\(value)」。录音与时间不变，引用旧原文的日志需要重新整理。")
            }
        }
    }
}
