import SwiftUI

struct SourceReviewPage: View {
    let review: SourceReview
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if !book.demo && book.ready && review.isCurrent(book.journalInput) {
            NavigationStack {
                let rows = book.rows
                let excluded = rows.filter { !$0.participates }.count
                ReviewedLines(review: review, excluded: excluded,
                              pending: rows.count - excluded - review.input.clips.count)
                    .navigationTitle("核对原文").navigationBarTitleDisplayMode(.inline)
                    .toolbar { close }
            }
        } else {
            // Replace the whole stack, including an open full-text detail.
            NavigationStack {
                ContentUnavailableView("原文已变化", systemImage: "arrow.clockwise",
                                       description: Text("请返回日志，重新核对当天的整理范围和文字。"))
                    .toolbar { close }
            }
        }
    }

    private var close: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("完成") { dismiss() }.accessibilityIdentifier("closeSourceReview")
        }
    }
}

// Keep typing, search results and character counting independent of archive validation.
private struct ReviewedLines: View {
    let review: SourceReview
    let excluded: Int
    let pending: Int
    @Environment(\.dynamicTypeSize) private var size
    @State private var details: SourceReview.Details?
    @State private var query = ""
    @State private var shown = ""
    @State private var matches = [Int]()

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = term.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let lines = review.input.clips
        let indices = term.isEmpty ? Array(lines.indices) : matches
        return List {
            if term.isEmpty {
                Section {
                    if let issue = details?.limitIssue {
                        Label(issue, systemImage: "exclamationmark.circle")
                    }
                    LabeledContent(review.input.date, value: "\(lines.count) 条原文")
                    if let details { LabeledContent("原文字符数", value: details.characters.formatted()) }
                    if !review.isFilteredPreview {
                        if pending > 0 { LabeledContent("已选待转写", value: "\(pending) 条") }
                        if excluded > 0 { LabeledContent("已排除", value: "\(excluded) 条") }
                    }
                } footer: {
                    Text(review.isFilteredPreview
                         ? "这里只显示本次预览的原文。当天整理范围不变。"
                         : "仅在本机预览。整理时会附上日期、时间和记录编号，不含录音。")
                }
            }
            Section {
                if !term.isEmpty && shown != term {
                    ProgressView().frame(maxWidth: .infinity)
                } else if indices.isEmpty {
                    ContentUnavailableView.search(text: term)
                } else {
                    ForEach(indices, id: \.self) { index in
                        let line = lines[index]
                        NavigationLink {
                            FullSourceLine(line: line, words: words)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(line.time).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                Text.highlighting(JournalSearch.excerpt(line.text, words: words), words: words)
                                    .lineLimit(3)
                            }.frame(minHeight: 44).padding(.vertical, 3)
                        }.accessibilityIdentifier("reviewLine-\(index)")
                    }
                }
            } header: {
                if term.isEmpty { Text("点开查看完整文字") }
                else if shown == term { Text("匹配 \(matches.count) 条 · 查找不会更改整理范围") }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(
            displayMode: size.isAccessibilitySize ? .automatic : .always
        ), prompt: size.isAccessibilitySize ? "查找" : "查找原文或时间")
        .scrollDismissesKeyboard(.interactively)
        .task {
            let source = review
            let value = await Task.detached(priority: .userInitiated) { source.details() }.value
            if !Task.isCancelled { details = value }
        }
        .task(id: term) {
            guard !term.isEmpty, shown != term else { return }
            do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            let source = review
            let work = Task.detached(priority: .userInitiated) { source.matching(term) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            matches = found
            shown = term
        }
    }
}

private struct FullSourceLine: View {
    let line: DigestRequest.Line
    let words: [String]
    @State private var reading = SourceReview.Reading()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(reading.pages.indices, id: \.self) { i in
                        Text.highlighting(String(reading.pages[i]), words: words)
                            .textSelection(.enabled).lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .id(i)
                    }
                }.padding()
            }
            .onChange(of: reading.focus) { _, page in
                if let page { proxy.scrollTo(page, anchor: .top) }
            }
        }
        .navigationTitle(line.time).navigationBarTitleDisplayMode(.inline)
        .task {
            let text = line.text
            let terms = words
            let work = Task.detached(priority: .userInitiated) { SourceReview.reading(text, words: terms) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { reading = result }
        }
    }
}
