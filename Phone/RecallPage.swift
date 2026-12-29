import SwiftUI

struct RecallPage: View {
    @State var question: String
    var recordingIDs: [String]? = nil
    @State private var recording: RecordingSearch?
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var manualScope: Recall.Scope?
    @State private var displayed: Lookup?
    @State private var hits = [Recall.Hit]()
    @State private var words = [String]()
    @State private var opened: Recall.Hit?
    @State private var selection: QuestionReview.Selection?
    @State private var showPartial = false
    @FocusState private var typing: Bool

    private struct Lookup: Equatable {
        let text: String
        let scope: Recall.Scope
        let period: DateInterval?
        let recordingIDs: [String]?
        let revision: UInt
        var tooLong: Bool { text.count > 256 || text.utf8.count > 1024 }
    }

    var body: some View {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = recordingIDs == nil ? (manualScope ?? Recall.Scope.suggested(for: text)) : .all
        let request = Lookup(text: text, scope: scope, period: scope.interval(selected: book.day),
                             recordingIDs: recordingIDs, revision: book.archiveRevision)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                input(scope)
                if !book.ready || book.demo {
                    ContentUnavailableView("暂时无法查找", systemImage: "lock")
                } else if recordingIDs != nil && displayed?.revision != book.archiveRevision {
                    ProgressView("正在核对录音…")
                } else if recordingIDs != nil && recording == nil {
                    ContentUnavailableView("连续片段已变化", systemImage: "arrow.clockwise",
                                           description: Text("请返回片段列表重新打开全文。"))
                } else if recording?.clips.isEmpty == true {
                    ContentUnavailableView("没有可查的原文", systemImage: "text.quote",
                                           description: Text("仅查已转写且允许参与整理的片段。"))
                } else if text.isEmpty {
                    examples
                } else if request.tooLong {
                    Text("请把问题缩短到 256 字以内。").foregroundStyle(Palette.detail)
                } else if displayed != request {
                    ProgressView("正在本机查找…").frame(maxWidth: .infinity).padding(.top, 42)
                } else if hits.isEmpty {
                    ContentUnavailableView("没有找到相关原文", systemImage: "text.magnifyingglass",
                                           description: Text(words.isEmpty ? "加上课程名、人名或一件具体的事。" :
                                               recordingIDs == nil ? "试试原话里的词，或换个录音日期。" : "试试这次录音里提到的词。"))
                } else {
                    results
                }
            }.padding(18).frame(maxWidth: 680)
        }
        .background(Palette.paper)
        .accessibilityHidden(selection != nil || opened != nil)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(recordingIDs == nil ? "问记录" : "问这次录音")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if typing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("收起键盘", systemImage: "keyboard.chevron.compact.down") { typing = false }
                        .accessibilityIdentifier("endRecallTyping")
                }
            }
        }
        .sheet(item: $opened) { hit in
            ClipEditor(clip: hit.clip, search: hit.highlights(words).joined(separator: " "), focusTime: hit.offset)
        }
        .sheet(item: $selection) { selection in
            QuestionReview(selection: selection)
        }
        .task(id: request) {
            showPartial = false
            guard !book.demo, book.ready, request.scope == .all || request.period != nil else {
                words = []; hits = []; recording = nil; displayed = request
                return
            }
            let originals = book.archive.clips
            if let ids = request.recordingIDs,
               displayed?.revision != request.revision || displayed?.recordingIDs != ids {
                let current = await Task.detached(priority: .userInitiated) {
                    RecordingSearch(ids: ids, in: originals)
                }.value
                guard !Task.isCancelled, book.archiveRevision == request.revision else { return }
                recording = current
            } else if request.recordingIDs == nil {
                recording = nil
            }
            let candidates = request.recordingIDs == nil ? originals : (recording?.clips ?? [])
            guard !request.text.isEmpty, !request.tooLong, !candidates.isEmpty else {
                words = []; hits = []; displayed = request
                return
            }
            do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
            let work = Task.detached(priority: .userInitiated) {
                let recall = Recall(request.text)
                return (recall.words, recall.find(in: candidates, during: request.period))
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, book.archiveRevision == request.revision else { return }
            words = result.0
            hits = result.1
            displayed = request
        }
    }

    private func input(_ scope: Recall.Scope) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                TextField("想找回哪句话？", text: $question, axis: .vertical)
                    .focused($typing).font(.title3.weight(.medium)).lineLimit(1...4)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("recallQuestion")
                if !question.isEmpty {
                    Button("清空问题", systemImage: "xmark.circle.fill") {
                        question = ""
                        typing = true
                    }.labelStyle(.iconOnly).foregroundStyle(Palette.detail)
                }
            }.frame(minHeight: 44)
            Divider()
            if recordingIDs != nil {
                Label("只在这次录音中查找", systemImage: "waveform").font(.subheadline.weight(.medium))
                if let recording, displayed?.revision == book.archiveRevision {
                    Text(Clock.format(recording.start, "M月d日 HH:mm") + " · 可查 \(recording.clips.count) 段" +
                         " · 待转写 \(recording.missing) 段 · 已排除 \(recording.excluded) 段")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
            } else {
                dateScope(scope)
            }
        }.paperPanel(16)
    }

    private func dateScope(_ scope: Recall.Scope) -> some View {
        Group {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Menu {
                    Button("按问题自动判断") { typing = false; manualScope = nil }
                    ForEach(Recall.Scope.allCases, id: \.self) { item in
                        Button { typing = false; manualScope = item } label: {
                            if item == scope { Label(title(item), systemImage: "checkmark") }
                            else { Text(title(item)) }
                        }.accessibilityIdentifier("recallScope-\(item.rawValue)")
                    }
                } label: {
                    Label(title(scope), systemImage: "calendar")
                }.accessibilityLabel("录音日期").accessibilityValue(title(scope)).accessibilityIdentifier("recallScope")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Label("本机查找", systemImage: "iphone").foregroundStyle(Palette.detail)
            }.font(.subheadline.weight(.medium))
            Text("只查允许参与整理的录音原文和手记。").font(.footnote).foregroundStyle(Palette.detail)
        }
    }

    private func title(_ scope: Recall.Scope) -> String {
        scope == .selected ? Clock.format(book.day, "yyyy年M月d日") : scope.rawValue
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("试着问").font(.headline)
            let questions = recordingIDs == nil ? ["作业什么时候交？", "上次会议定在哪里？", "昨天讨论了哪些实验？"]
                : ["作业什么时候交？", "考试范围是什么？", "实验有什么要求？"]
            ForEach(questions, id: \.self) { example in
                Button {
                    typing = false
                    question = example
                } label: {
                    HStack {
                        Text(example).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.subheadline).accessibilityHidden(true)
                    }.paperPanel(16)
                }.buttonStyle(RowPress())
            }
        }
    }

    private var results: some View {
        let direct = hits.filter { !$0.partial }
        let partial = hits.filter(\.partial)
        return VStack(alignment: .leading, spacing: 12) {
            if book.connected, let displayed {
                Button {
                    guard displayed.revision == book.archiveRevision else { return }
                    typing = false
                    selection = .init(question: displayed.text, hits: direct + partial, revision: displayed.revision,
                                      route: book.routeRevision)
                } label: {
                    Label("选原文问 Codex…", systemImage: "text.bubble").frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.glass).accessibilityIdentifier("chooseForQuestion")
            }
            Text(direct.isEmpty ? "没有匹配全部关键词的原文" : "相关原文 · \(direct.count) 条")
                .font(.headline)
            ForEach(direct) { source($0) }
            if !partial.isEmpty {
                DisclosureGroup(isExpanded: $showPartial) {
                    ForEach(partial) { source($0) }
                } label: {
                    Text("部分匹配 · \(partial.count) 条").font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("partialSources")
            }
        }
    }

    private func source(_ hit: Recall.Hit) -> some View {
        Button {
            guard displayed?.revision == book.archiveRevision else { return }
            typing = false
            opened = hit
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Label(Clock.format(hit.date, "yyyy年M月d日  HH:mm:ss"),
                      systemImage: hit.clip.hasAudio ? "waveform" : "pencil.line")
                    .monospacedDigit().font(.footnote.weight(.medium)).foregroundStyle(Palette.detail)
                Text.highlighting(hit.excerpt, words: hit.highlights(words)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                if hit.partial {
                    Text("未匹配到「\(hit.missingWords.joined(separator: "、"))」")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
                Label(hit.offset != nil ? "定位回听" : hit.clip.hasAudio ? "打开录音" : "查看手记",
                      systemImage: hit.clip.hasAudio ? "headphones" : "text.quote")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
            }
            .multilineTextAlignment(.leading).paperPanel(16)
        }
        .buttonStyle(RowPress())
        .accessibilityIdentifier(hit.partial ? "partialSource" : "recallSource")
    }
}
