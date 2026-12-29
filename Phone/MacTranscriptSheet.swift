import SwiftUI

struct MacTranscriptSheet: View {
    let request: OneTimeTranscription
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var working = false
    @State private var result: Clip?
    @State private var issue: String?

    private var summaryNote: String {
        guard request.clip.participates else { return "这段文字仍不参与整理。" }
        if book.cloudText && book.autoJournal {
            return "已开启自动汇总。采用后，这段文字可能通过 Codex 发给 OpenAI。要排除它，请先关闭此页，关掉「文字参与整理」。"
        }
        if book.cloudText {
            return "已允许云端文字整理。采用后，这段文字可在你整理日志时通过 Codex 发给 OpenAI。"
        }
        return "本次转写不提交文字给 Codex。采用后仍可将这段文字选入日志。"
    }

    var body: some View {
        let clip = request.clip
        NavigationStack {
            List {
                Section {
                    Label(Clock.format(clip.start, "M月d日 HH:mm") + " · " + Clock.duration(clip.duration),
                          systemImage: "waveform")
                    Text(summaryNote)
                        .foregroundStyle(.secondary).font(.subheadline)
                }
                if let issue {
                    Section { Label(issue, systemImage: "exclamationmark.triangle") }
                } else if !book.currentMacTranscript(request) {
                    Section { Text("录音或授权有变化，请关闭后重新核对。") }
                } else if let result {
                    let passages = result.passages()
                    Section {
                        if passages.isEmpty {
                            Text(result.text).lineSpacing(5).textSelection(.enabled)
                                .accessibilityIdentifier("macTranscriptPreview")
                        } else {
                            ForEach(passages) { part in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(part.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(part.text).lineSpacing(4).textSelection(.enabled)
                                        .accessibilityIdentifier("macTranscriptPreview-\(part.id)")
                                }
                            }
                        }
                    } header: { Text("转写预览") } footer: {
                        Text("时间点由 Whisper 估算。采用后可回听核对姓名、时间和地点。关闭不会保存这份文字。")
                    }
                    Section {
                        Button("采用这份转写", systemImage: "checkmark") {
                            do {
                                try book.acceptMacTranscript(result, for: request)
                                dismiss()
                            } catch { issue = error.localizedDescription }
                        }.accessibilityIdentifier("acceptMacTranscript")
                    }
                } else if working {
                    Section {
                        ProgressView("正在请求 Mac 转写…")
                        Text("请保持页面开启。停止等待无法撤回已经发出的音频。")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                } else {
                    Section {
                        Label("只发送这一段录音", systemImage: "desktopcomputer")
                        Text("录音会离开 iPhone，经加密连接发到配对的 Mac。请先征得许可。Mac 用已安装的 Whisper 转写，完成后清理临时文件。")
                        Text("不调用云端转写，不开启自动上传。转写可能需要几分钟，先预览再决定是否采用。")
                    }
                    Section {
                        Button("仅发送这一段", systemImage: "arrow.up.circle") { working = true }
                            .disabled(phase != .active).accessibilityIdentifier("sendMacTranscript")
                    }
                }
            }
            .navigationTitle("Mac 本机转写")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(working ? "停止等待" : "关闭") { dismiss() }
                        .accessibilityIdentifier("closeMacTranscript")
                }
            }
        }
        .onChange(of: phase) { _, next in if working && next == .background { dismiss() } }
        .task(id: working) {
            guard working else { return }
            defer { working = false }
            do { result = try await book.transcribeOnce(request) }
            catch is CancellationError { return }
            catch { issue = error.localizedDescription }
        }
    }
}
