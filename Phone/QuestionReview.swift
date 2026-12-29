import SwiftUI

struct QuestionReview: View {
    struct Selection: Identifiable {
        let id = UUID()
        let question: String
        let hits: [Recall.Hit]
        let revision: UInt
        let route: UUID
    }

    private enum Step { case select, checking, confirm, waiting, done, failed }
    let selection: Selection
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var chosen = Set<String>()
    @State private var step = Step.select
    @State private var approval: OneTimeQuestion?
    @State private var points = [RecordingQuestion.Citation]()
    @State private var opened: RecordingQuestion.Citation?
    @State private var issue = ""

    private var available: Bool {
        guard book.ready, !book.demo, book.connected, selection.route == book.routeRevision else { return false }
        if let approval { return book.currentQuestion(approval) }
        return selection.revision == book.archiveRevision
    }

    var body: some View {
        NavigationStack {
            Group {
                if available {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(verbatim: selection.question).font(.title3.bold()).foregroundStyle(Palette.title)
                            switch step {
                            case .select: selectionList
                            case .checking: ProgressView("核对 Mac 服务，尚未发送文字…")
                            case .confirm: if let approval { preview(approval.input) }
                            case .waiting:
                                ProgressView("正在请 Codex 对照原文…")
                                Text("关闭会停止等待，已提交的请求仍可能使用额度。").font(.footnote)
                            case .done: answer
                            case .failed:
                                Text(verbatim: issue)
                                Text("没有自动重试。若请求已提交，再次提问可能额外使用额度。")
                                    .font(.footnote).foregroundStyle(Palette.detail)
                            }
                        }.padding(18).frame(maxWidth: 680, alignment: .leading)
                    }.id(step)
                } else {
                    ContentUnavailableView("请重新选择原文", systemImage: "lock",
                                           description: Text("记录、配对或授权已改变。"))
                }
            }
            .background(Palette.paper)
            .navigationTitle(step == .done ? "对照原话" : step == .confirm ? "核对本次发送" : "选原文问 Codex")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("closeQuestion")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if step == .select && available {
                    Button {
                        guard !chosen.isEmpty else { return }
                        step = .checking
                    } label: {
                        Text(chosen.isEmpty ? "请先选择原文" : "核对选中的 \(chosen.count) 条")
                            .frame(maxWidth: .infinity)
                    }.primaryAction().controlSize(.large).disabled(chosen.isEmpty)
                        .accessibilityIdentifier("reviewQuestion").padding()
                }
            }
            .sheet(item: $opened) { point in
                if available, let clip = book.archive.clips.first(where: { $0.id == point.clip.id }) {
                    ClipEditor(clip: clip, search: point.quote, focusTime: point.offset)
                }
            }
            .task(id: step) { await proceed() }
        }
    }

    private var selectionList: some View {
        Group {
            Text("最多选 5 条。下一步可核对完整摘录，确认后才会发送。")
                .font(.subheadline).foregroundStyle(Palette.detail)
            ForEach(selection.hits) { hit in
                let selected = chosen.contains(hit.id)
                Button {
                    if selected { chosen.remove(hit.id) }
                    else if chosen.count < 5 { chosen.insert(hit.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(Clock.format(hit.date, "yyyy-MM-dd HH:mm:ss")).font(.footnote).monospacedDigit()
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(selected ? Palette.ink : Palette.detail)
                        }
                        Text(verbatim: hit.excerpt).lineSpacing(3)
                        if hit.partial {
                            Text("部分匹配 · 缺少「\(hit.missingWords.joined(separator: "、"))」")
                                .font(.footnote).foregroundStyle(Palette.detail)
                        }
                    }.multilineTextAlignment(.leading).paperPanel(16)
                }.buttonStyle(RowPress()).disabled(!selected && chosen.count >= 5)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("questionSource")
            }
        }
    }

    private func preview(_ input: RecordingQuestion) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("将通过已配对的 Mac 把问题、以下时间和摘录发给 OpenAI。使用 Codex 订阅，与整理日志共用 Mac 每日次数。")
            if let budget = book.health?.digestBudget {
                Text("Mac 今日剩余 \(budget.remaining) 次 · 新提问用 1 次").font(.subheadline.weight(.medium))
            }
            ForEach(input.sources) { source in
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(source.id)   \(source.recorded)").font(.footnote).monospacedDigit().foregroundStyle(Palette.detail)
                    Text(verbatim: source.text).lineSpacing(3)
                }.paperPanel(16)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("questionPreview")
            }
            Text("不发音频，不开启自动汇总。拾声不保存问答历史，Mac 仅在内存复用相同问答，最长 10 分钟。")
                .font(.footnote).foregroundStyle(Palette.detail)
            Button { step = .waiting } label: {
                Text("仅本次发送").frame(maxWidth: .infinity)
            }.primaryAction().controlSize(.large).accessibilityIdentifier("sendQuestionOnce")
            Button("返回调整") { approval = nil; step = .select }
                .frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("editQuestionSources")
        }
    }

    @ViewBuilder
    private var answer: some View {
        if points.isEmpty {
            ContentUnavailableView("所选原文依据不足", systemImage: "text.quote", description: Text("换一条原文或把问题说得更具体。"))
        } else {
            Text("Codex 归纳可能有误，请对照原话。关闭后不保留本次回答。")
                .font(.subheadline).foregroundStyle(Palette.detail)
            ForEach(points) { point in
                Button { opened = point } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(verbatim: point.answer).font(.headline)
                        Divider()
                        Text("“\(point.quote)”").lineSpacing(4).foregroundStyle(Palette.title)
                        Text(Clock.format(point.clip.start.addingTimeInterval(point.offset ?? 0), "yyyy年M月d日 HH:mm:ss"))
                            .font(.footnote).monospacedDigit().foregroundStyle(Palette.detail)
                        Label(point.offset != nil ? "定位回听" : point.clip.hasAudio ? "打开录音" : "查看手记",
                              systemImage: point.clip.hasAudio ? "headphones" : "text.quote")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
                    }.multilineTextAlignment(.leading).paperPanel(16)
                }.buttonStyle(RowPress()).accessibilityIdentifier("answerCitation")
            }
        }
    }

    private func proceed() async {
        guard available else { return }
        do {
            if step == .checking {
                let hits = selection.hits.filter { chosen.contains($0.id) }
                guard let input = RecordingQuestion(selection.question, selected: hits) else {
                    throw Notice("无法核对所选摘录，请换一条原文。")
                }
                approval = try await book.reviewQuestion(input, route: selection.route)
                step = .confirm
            } else if step == .waiting, let approval {
                points = try await book.askOnce(approval)
                step = .done
            }
        } catch {
            guard !Task.isCancelled else { return }
            issue = Gateway.diagnostic(error)
            step = .failed
        }
    }
}
