import SwiftUI

/// Checking readiness should not opt the user into a service or begin recording.
struct SetupChecklist: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pairing = false

    private var journal: JournalSetup {
        JournalSetup(connected: book.connected, checking: book.checkingMac, health: book.health,
                     allowed: book.cloudText, approved: book.approvedSummary)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("手表录音", icon: "applewatch", caption: book.watch,
                        detail: watchHelp, ready: book.watchConnection == .installed)
                    if book.watchConnection == .storage {
                        NavigationLink {
                            AudioStoragePage()
                        } label: {
                            Label("查看录音空间", systemImage: "internaldrive")
                        }.accessibilityIdentifier("setupStorage").disabled(book.demo)
                    } else if book.watchConnection != .installed {
                        Button("重新检查手表", systemImage: "arrow.clockwise") { book.checkWatch() }
                            .accessibilityIdentifier("checkWatch")
                    }
                } header: {
                    Text("写手记或导入录音，直接用 iPhone 就可以。")
                        .textCase(nil).font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    row("手机转写", icon: "waveform", caption: book.model,
                        detail: transcriptHelp, ready: book.localModel?.ready == true)
                    LocalModelControls()
                }
                Section {
                    let (caption, detail) = journalHelp
                    row("整理日志", icon: "book.pages", caption: caption, detail: detail,
                        ready: journal == .codex || journal == .once || journal == .apiOn)
                    if let reason = book.connectionIssue, book.connected {
                        Label(reason, systemImage: "exclamationmark.circle").font(.subheadline)
                    }
                    MacRetryHint()
                    if book.localNetworkDenied {
                        Button("检查本地网络权限", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    if book.connected {
                        Button(book.checkingMac ? "正在检查…" : "检查 Mac 连接", systemImage: "arrow.clockwise") {
                            Task { _ = try? await book.verifiedMac() }
                        }.disabled(book.checkingMac || book.busy)
                    }
                    if !book.connected || book.health == nil {
                        Button(book.connected ? "更新配对" : "配对 Mac", systemImage: "laptopcomputer.and.iphone") {
                            pairing = true
                        }.disabled(book.checkingMac || book.busy || book.demo)
                            .accessibilityIdentifier("setupPairMac")
                    }
                } footer: {
                    Text("录音前请征得参与者同意。发送文字前，请在「日志 → 整理范围」核对来源。")
                }
            }
            .navigationTitle("使用前检查").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }.accessibilityIdentifier("closeSetup")
                }
            }
        }
        .task { if book.localModel == nil { await book.refreshModel() } }
        .sheet(isPresented: $pairing) { PairPanel() }
    }

    private func row(_ title: String, icon: String, caption: String, detail: String, ready: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                if ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) }
            }
            Text(caption).font(.subheadline.weight(.medium))
            Text(detail).font(.subheadline).foregroundStyle(.secondary).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 5)
    }

    private var watchHelp: String {
        switch book.watchConnection {
        case .installed:
            "在手表打开「拾声」，点红色按钮，按提示允许麦克风。先录一小段，停止后在时间线回听。"
        case .installing:
            "在 iPhone 打开 Watch → 我的手表 → App。在「可用 App」找到拾声，点「安装」。如果又出现「安装」，请在 Mac 上核对手表端签名。"
        case .unpaired:
            "需要录音时，先在 iPhone 的 Watch App 中配对手表。"
        case .unsupported:
            "这台设备不能接收手表录音。仍可在时间线导入已有音频。"
        case .switching, .starting, .failed:
            "让手表靠近 iPhone，确认在 Watch App 中能看到这块手表，再重新检查。"
        case .storage:
            "请先检查 iPhone 剩余空间。可在下方查看拾声占用的空间，再到手表「记录与同步」查看待传片段。"
        }
    }

    private var transcriptHelp: String {
        if book.uploading { return "已开启录音上传。只想离线转写时，请在设置关闭「使用 OpenAI 转写」。" }
        switch book.localModel?.availability {
        case .installed: return "录音在 iPhone 上转成普通话文字。无需保持 Mac 开机。"
        case .unavailable: return "可先保留录音，或在时间线手动补写文字。"
        default: return "准备好本地模型后再转写。录音会留在手机上。"
        }
    }

    private var journalHelp: (String, String) {
        switch journal {
        case .notPaired: ("Mac 可选", "想生成纪要和日程时，再连接同一局域网的 Mac。方案 A 通过 Codex 订阅整理文字。")
        case .verifying: ("正在检查 Mac", "请保持 Mac 唤醒，稍候查看连接结果。")
        case .offline: ("已配对，等待 Mac 上线", "确认两台设备在同一网络。在 Mac 上运行 CheckMac.command 可检查服务。")
        case .demo: ("演示服务", "仅返回示例结果。使用真实文字前，请在 Mac 上启动方案 A。")
        case .unknown, .changed: ("请核对汇总方式", "请在设置中核对 Mac 的汇总方式和文字授权。")
        case .once: ("已连接 · Codex 订阅", "可在「日志」选「只整理这一次」，确认后仅发送本次所选文字。")
        case .codex: ("已允许 · Codex 订阅", "在「日志」选好日期和整理范围，点「生成日记和计划」。")
        case .apiOff: ("已连接 · 按量付费 API", "文字整理未开启。如需使用 Codex 订阅，请先在 Mac 切换到方案 A。")
        case .apiOn: ("已允许 · 按量付费 API", "文字整理按 API 用量计费。可在设置关闭「允许 AI 整理文字」。")
        }
    }
}
