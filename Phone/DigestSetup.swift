import SwiftUI

/// Let the user know the monitor is active. An estimate needs no repeating UI timer.
struct MacRetryHint: View {
    @EnvironmentObject private var book: JournalStore
    var body: some View {
        if let time = book.upcomingMacRetry {
            Label("预计 " + Clock.format(time, "HH:mm:ss") + " 再次检查连接", systemImage: "clock")
                .font(.footnote).monospacedDigit().foregroundStyle(Palette.detail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("macRetryEstimate")
        }
    }
}

struct LocalNetworkSettingsButton: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    var fullWidth = false
    var body: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
            Label(typeSize.isAccessibilitySize ? "去设置" : "打开系统设置", systemImage: "gear")
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .accessibilityLabel("打开系统设置")
        .accessibilityIdentifier("macSystemSettings")
    }
}

/// Keep the chosen day and scope visible when the user connects or requests a single journal.
struct DigestSetup: View {
    @EnvironmentObject private var book: JournalStore
    @State private var pairing = false
    let input: DigestRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !book.connected {
                Label("用 Mac 整理这一天", systemImage: "laptopcomputer").font(.headline)
                detail("在 Mac 打开 ShowPairing.command。想每次自己确认，验证后选「仅保存配对」。")
                Button { pairing = true } label: {
                    Text("配对 Mac").frame(maxWidth: .infinity)
                }.primaryAction().controlSize(.large).accessibilityIdentifier("pairFromJournal")
            } else if let writing = book.writingDay {
                ProgressView("正在整理 \(writing) 的记录…").frame(maxWidth: .infinity)
            } else if OneTimeSummary.supports(book.health) {
                Label("通过 Codex 整理", systemImage: "book.pages").font(.headline)
                if book.entry == nil {
                    detail("用选中的 \(input.clips.count) 条文字生成日志、待办和日程草案。下次整理仍需确认。")
                } else {
                    detail("再次整理会用选中的 \(input.clips.count) 条文字更新这篇日志。下次整理仍需确认。")
                }
                if let budget = book.health?.digestBudget, budget.remaining <= 3 {
                    detail(budget.availability)
                }
                CodexOnceButton(input: input, fromPreview: false)
                Button("管理文字授权") { book.tab = 2 }
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else if book.health == nil {
                Label(book.localNetworkDenied ? "需要本地网络权限" : "等待连接 Mac",
                      systemImage: "laptopcomputer").font(.headline)
                if !book.checkingMac { detail(book.connectionIssue ?? "请确认 Mac 处于唤醒状态，两台设备可以互相访问。") }
                MacRetryHint()
                if book.localNetworkDenied {
                    LocalNetworkSettingsButton(fullWidth: true).primaryAction().controlSize(.large)
                } else {
                    Button { Task { await book.checkMacAndResume() } } label: {
                        Text(book.checkingMac ? "正在重连…" : "重新连接").frame(maxWidth: .infinity)
                    }.primaryAction().controlSize(.large).disabled(book.checkingMac)
                }
                HStack {
                    Button("更新配对") { pairing = true }.disabled(book.busy || book.checkingMac)
                    Spacer()
                    Button("连接设置") { book.tab = 2 }
                }.frame(minHeight: 44)
            } else {
                Label("检查 Mac 服务", systemImage: "laptopcomputer").font(.headline)
                if book.health?.mode == "mock" {
                    detail("当前是演示服务，无法接收个人文字。请在 Mac 上启动正式服务。")
                } else if book.health?.summary == "api" {
                    detail("当前 Mac 使用单独计费的 API。如需使用 Codex 订阅，请先在 Mac 切换汇总方式。")
                } else {
                    detail("无法识别汇总方式，请在设置中检查连接。")
                }
                Button { book.tab = 2 } label: {
                    Text("前往设置").frame(maxWidth: .infinity)
                }.primaryAction().controlSize(.large)
            }
        }
        .paperPanel()
        .sheet(isPresented: $pairing) { PairPanel() }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Palette.detail).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Both entry points confirm the same frozen originals. A preview is never the request body.
struct CodexOnceButton: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var review: OneTimeSummary?
    let input: DigestRequest
    let fromPreview: Bool

    var body: some View {
        Group {
            if fromPreview {
                Button(action: reviewOriginals) {
                    Label("用 Codex 整理原文…", systemImage: "laptopcomputer")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.glass).accessibilityIdentifier("localCloud")
            } else {
                Button(action: reviewOriginals) {
                    Text(book.entry == nil ? "只整理这一次" : "重新整理一次").frame(maxWidth: .infinity)
                }.primaryAction().accessibilityIdentifier("reviewOnce")
            }
        }
        .controlSize(.large)
        .alert(fromPreview ? "仅本次发送原文？" : "只用 Codex 整理这一次？", isPresented: Binding(
            get: { review != nil }, set: { if !$0 { review = nil } }
        ), presenting: review) { choice in
            Button("仅本次发送") {
                if fromPreview { dismiss() }
                Task { await book.summarizeOnce(choice) }
            }.accessibilityIdentifier("confirmLocalCloud")
            Button("取消", role: .cancel) {}
        } message: { choice in
            let update = book.entry == nil ? "" : "成功后会替换这一天的日志。"
            let retry = book.archive.unconfirmedSummaries?[choice.input.date]?.holds(choice.input) == true
                ? "上次结果未确认，重试可能重复消耗额度。" : ""
            Text("将 \(choice.input.date) 的 \(choice.input.clips.count) 条所选原文经 Mac 发给 OpenAI，使用 Codex 订阅额度。长内容可能分多次调用。\(retry)\(update)不发送录音或本机摘要，不开启自动汇总或付费 API。")
        }
    }

    private func reviewOriginals() {
        review = book.reviewOnce(input)
        if review == nil { book.message = "内容、连接或授权已变化，请重新核对。" }
    }
}
