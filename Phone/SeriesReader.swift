import SwiftUI

struct SeriesReader: View {
    let selection: String
    @State var original: [String]
    let play: (String, TimeInterval) -> Void
    @EnvironmentObject private var book: JournalStore
    @State private var query = ""
    @State private var transcript: SeriesTranscript?
    @State private var matches = [SeriesTranscript.Line]()
    @State private var reviewing: Search?
    @State private var shown: Search?
    private struct Search: Equatable, Identifiable {
        let revision: UInt
        let term: String
        var id: String { term }
    }

    var body: some View {
        let request = Search(revision: book.archiveRevision, term: query.trimmingCharacters(in: .whitespacesAndNewlines))
        ScrollViewReader { proxy in
            List {
                if let transcript, shown == request {
                    Section {
                        ForEach(matches) { line in
                            Button {
                                guard shown?.revision == book.archiveRevision else { return }
                                play(line.clip, line.offset)
                            } label: {
                                passage(line, term: request.term)
                            }
                            .buttonStyle(RowPress())
                            .accessibilityIdentifier("passage-\(line.number)-\(Int(line.offset * 1000))")
                            .accessibilityHint(line.timed ? "从这句原文回听" : "从这段录音开头回听")
                        }
                    } header: {
                        if request.term.isEmpty {
                            Text("共 \(transcript.count) 段 · \(transcript.missing) 段待转写")
                        } else if !matches.isEmpty {
                            Text("匹配 \(matches.count) 条原文")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if shown != request { ProgressView() }
                else if transcript == nil {
                    ContentUnavailableView("连续片段已变化", systemImage: "arrow.clockwise",
                                           description: Text("请返回片段列表重新打开全文。"))
                } else if matches.isEmpty {
                    if request.term.isEmpty {
                        ContentUnavailableView("暂时没有原文", systemImage: "text.quote")
                    } else { ContentUnavailableView.search(text: request.term) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if shown == request, request.term.isEmpty, let transcript {
                    export(transcript)
                } else if shown == request, !book.demo, !request.term.isEmpty, matches.contains(where: {
                    !$0.continuesIntoNextPart && $0.text.range(of: request.term, options: .literal) != nil
                }) {
                    Button {
                        reviewing = request
                    } label: {
                        Label("逐处校对这个词", systemImage: "pencil")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.glass).padding(.horizontal, 18).padding(.vertical, 8)
                    .accessibilityIdentifier("reviewTerm")
                }
            }
            .sheet(item: $reviewing) { search in
                TermReviewSheet(term: search.term, ids: original) { query = $0 }
            }
            .task(id: request) {
                let cached = shown?.revision == request.revision ? transcript : nil
                if !request.term.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                }
                let current = selection, snapshot = original
                let clips = book.archive.clips
                let work = Task.detached(priority: .userInitiated) {
                    let view = cached ?? PlaybackSeries(around: current, in: clips).flatMap {
                        SeriesTranscript($0, original: snapshot)
                    }
                    return (view, view?.matches(request.term) ?? [])
                }
                let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled, request.revision == book.archiveRevision else { return }
                let changedTerm = shown?.term != request.term
                transcript = result.0
                matches = result.1
                shown = request
                if changedTerm, let first = matches.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "查找原文或录制时间")
        .navigationTitle("连续原文")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func passage(_ line: SeriesTranscript.Line, term: String) -> some View {
        let words = term.split(whereSeparator: \.isWhitespace).map(String.init)
        let text = words.isEmpty ? line.text : JournalSearch.excerpt(line.text, words: words)
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { stamp(line); status(line) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 9) { stamp(line) }
                    HStack(spacing: 9) { status(line) }
                }
                VStack(alignment: .leading, spacing: 5) { stamp(line); status(line) }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.detail)
            Text.highlighting(text, words: words).lineSpacing(4).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .contentShape(.rect)
    }

    @ViewBuilder private func stamp(_ line: SeriesTranscript.Line) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "play.circle.fill").accessibilityHidden(true)
            Text(line.time).monospacedDigit()
        }.foregroundStyle(Palette.ink).fixedSize()
        Text(line.continuesIntoNextPart ? "第 \(line.number)–\(line.number + 1) 段" : "第 \(line.number) 段")
            .fixedSize()
    }

    @ViewBuilder private func status(_ line: SeriesTranscript.Line) -> some View {
        if !line.timed { Text("从段首听").fixedSize() }
        if line.excluded {
            HStack(spacing: 4) {
                Image(systemName: "lock").accessibilityHidden(true)
                Text("不导出")
            }.fixedSize()
        }
    }

    private func export(_ view: SeriesTranscript) -> some View {
        VStack(spacing: 6) {
            if let text = view.export {
                ShareLink(item: text) {
                    Label("导出 \(view.exportCount) 段原文", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(.glass).accessibilityIdentifier("shareSeries")
            }
            if view.excluded > 0 {
                Text("已排除的 \(view.excluded) 段仅在本机显示").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

extension Text {
    static func highlighting(_ text: String, words: [String]) -> Text {
        guard !words.isEmpty else { return Text(text) }
        var value = AttributedString(text)
        for word in words {
            if let range = value.range(of: word, options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]) {
                value[range].backgroundColor = .yellow.opacity(0.35)
                value[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return Text(value)
    }
}
