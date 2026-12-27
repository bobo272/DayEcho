import SwiftUI

struct LocalDigestSheet: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let selection: SourceReview
    private var input: DigestRequest { selection.input }
    @State private var attempt = 0
    @State private var result: Result<String, Error>?
    @State private var expired = false
    @State private var viewingSources = false
    @State private var progress = ""

    private var current: Bool {
        !expired && !book.demo && book.ready && input == book.journalInput
    }

    private var canSendOnce: Bool {
        !book.cloudText && book.connected && OneTimeSummary.supports(book.health)
            && book.writingDay == nil && book.archive.queuedSummaries?[input.date] == nil
            && book.archive.unconfirmedSummaries?[input.date]?.holds(input) != true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if current {
                        ViewThatFits(in: .horizontal) {
                            HStack { selectedCount.fixedSize(); Spacer(); sources.fixedSize() }
                            VStack(alignment: .leading, spacing: 8) { selectedCount; sources }
                        }
                        if book.uploading {
                            Label("「使用 OpenAI 转写」已开启，获准的录音仍可能上传。可在设置中关闭。", systemImage: "waveform")
                                .font(.footnote).accessibilityIdentifier("localAudioConsent")
                        }
                        if book.autoJournal || book.archive.queuedSummaries?.isEmpty == false {
                            Label("已授权的自动汇总或排队请求仍会执行。若只想在本机处理，请先在「日志」或「设置」中关闭。", systemImage: "clock")
                                .font(.footnote)
                        }
                        content.task(id: attempt) { await generate() }
                        Text("预览仅在这台 iPhone 上生成，请对照原文核实。关闭后不保存，也不会替换日志。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if canSendOnce, !book.autoJournal, result != nil {
                            CodexOnceButton(input: input, fromPreview: true)
                        }
                    } else {
                        ContentUnavailableView("请重新预览", systemImage: "text.badge.checkmark",
                            description: Text("日期、原文或整理范围已变化。请关闭后重新选择。"))
                            .accessibilityIdentifier("localStale")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            .navigationTitle("本机摘要预览").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("localClose")
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $viewingSources) { SourceReviewPage(review: selection) }
        .onChange(of: current) { _, valid in
            if !valid { expired = true; result = nil; viewingSources = false }
        }
    }

    private var selectedCount: some View {
        Text("\(input.date) · \(input.clips.count) 条文字")
            .font(.subheadline).foregroundStyle(.secondary)
    }

    private var sources: some View {
        Button("核对原文") { viewingSources = true }
            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            .disabled(result == nil).accessibilityIdentifier("localSources")
    }

    @ViewBuilder private var content: some View {
        switch result {
        case nil:
            ProgressView(progress.isEmpty ? "正在本机整理…" : progress)
                .frame(maxWidth: .infinity, minHeight: 112)
                .accessibilityIdentifier("localProgress")
        case let .success(text):
            Text(verbatim: text).font(.system(.body, design: .serif))
                .lineSpacing(7).textSelection(.enabled)
                .accessibilityIdentifier("localResult")
        case let .failure(error):
            VStack(alignment: .leading, spacing: 14) {
                Label("本机预览未完成", systemImage: "iphone").font(.headline)
                Text(error.localizedDescription).accessibilityIdentifier("localError")
                Button("重试") { result = nil; progress = ""; attempt += 1 }
                    .buttonStyle(.glass).accessibilityIdentifier("localRetry")
            }
        }
    }

    private func generate() async {
        guard current, result == nil else { return }
        do {
            let text = try await OnDeviceSummary.generate(input) { current, total in
                if !Task.isCancelled, total > 1 { progress = "正在本机整理第 \(current) 段，共 \(total) 段…" }
            }
            guard current, !Task.isCancelled else { return }
            result = .success(text)
        } catch {
            guard current, !Task.isCancelled else { return }
            // Do not display model diagnostics that might quote the private input.
            let reason = (error as? Notice)?.errorDescription ?? (error as? LocalSummary.Failure)?.errorDescription
            result = .failure(Notice(reason ?? "请稍后再试，或在「整理范围」中少选几条。"))
        }
    }
}
