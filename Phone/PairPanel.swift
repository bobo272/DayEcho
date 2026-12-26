import SwiftUI

struct PairPanel: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.dismiss) var dismiss
    @State private var raw = ""
    @State private var nearby = "正在查找附近的 Mac…"
    @State private var scanning = false
    @State private var discoveryID = 0
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var needsPermission = false
    @State private var issue = ""
    @State private var networkHint = false
    @State private var verification: Task<Void, Never>?
    @State private var pairedRoute: UUID?
    @State private var failedAction: PairingUpdate?
    @State private var retry = PairingReturn()
    @State private var refreshed = false
    @State private var replacing = false
    @FocusState private var enteringCode: Bool
    private var hasGrants: Bool {
        book.connected && (book.cloudText || book.uploading || book.autoJournal ||
                           book.archive.queuedSummaries?.isEmpty == false)
    }
    private var canRefresh: Bool { hasGrants && value?.matchesService(book.service) == true }
    private var working: Bool { verification != nil }
    private var value: Pairing? { Pairing.scanned(raw) }
    var body: some View {
        NavigationStack {
            Group {
                if let pairedRoute { success(pairedRoute) }
                else { form }
            }
            .navigationTitle(pairedRoute == nil ? "配对 Mac" : "配对完成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if pairedRoute == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", systemImage: "xmark") {
                            verification?.cancel()
                            dismiss()
                        }.accessibilityIdentifier("cancelPairing")
                    }
                }
            }
        }
        .onDisappear {
            verification?.cancel()
            retry = PairingReturn()
        }
        .onChange(of: phase) { _, next in
            guard next == .active, pairedRoute == nil, !scanning, !working else { return }
            discoveryID += 1
            if let action = retry.take(revision: book.routeRevision) {
                verify(action)
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            PairScanner { pair in
                if let data = try? JSONEncoder().encode(pair) {
                    raw = String(decoding: data, as: UTF8.self)
                    issue = ""
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 42, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .accessibilityHidden(true)
                    Text(nearby).font(.headline).multilineTextAlignment(.center)
                    if needsPermission { permissions }
                    Button("重新查找", systemImage: "arrow.clockwise") {
                        discoveryID += 1
                    }.font(.footnote).buttonStyle(.borderless).disabled(working)
                    Text("在 Mac 打开 ShowPairing.command，扫码后核对证书指纹。首次使用请先运行 PlanA.command。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .lineSpacing(3).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                Button("扫描 Mac 配对码", systemImage: "qrcode.viewfinder") { scanning = true }
                    .disabled(working)
                HStack {
                    SecureField("粘贴配对信息", text: $raw)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .disabled(working)
                        .focused($enteringCode)
                        .onChange(of: raw) { clearIssue() }
                        .accessibilityIdentifier("pairingInput")
                    PasteButton(payloadType: String.self) { values in
                        if !working, let first = values.first { raw = first }
                    }.labelStyle(.titleOnly).disabled(working)
                }
                if let p = value, p.valid {
                    LabeledContent("服务地址", value: p.url)
                    if !p.pin.isEmpty {
                        LabeledContent("证书指纹") {
                            Text("\(p.pin.prefix(12))…\(p.pin.suffix(8))").font(.caption.monospaced())
                        }
                    }
                }
                if !issue.isEmpty {
                    Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.footnote)
                    if networkHint {
                        Text("在 Mac 上打开 Server 文件夹里的 CheckMac.command，可检查服务、局域网和 Codex 登录状态。")
                            .font(.footnote).foregroundStyle(Palette.detail)
                        if !needsPermission { permissions }
                        if failedAction != nil {
                            Text("从这里打开系统设置，3 分钟内返回会自动再验证一次。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if !raw.isEmpty && value?.valid != true {
                    Text("配对信息不完整。请扫描二维码，或在 Mac 重新打开 Pair.command 后粘贴。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("也可在 Mac 打开 Pair.command 后粘贴。配对信息包含访问口令，请勿分享。请勿填写 API 密钥。")
            }
            if canRefresh {
                Section {
                    verificationButton("仅更新连接地址", action: .refresh)
                    Button("重新配对并关闭授权", role: .destructive) { replacing = true }
                        .disabled(working || book.demo)
                        .accessibilityIdentifier("replacePairing")
                } footer: {
                    Text("仅更新地址会保留当前授权和每日汇总设置。核验原 Mac 后，会继续已获授权的待整理任务。")
                }
            } else {
                verificationButton("验证并保存", action: book.connected ? .replace : .first)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        .alert("重新配对并关闭授权？", isPresented: $replacing) {
            Button("取消", role: .cancel) {}
            Button("确认重新配对", role: .destructive) { verify(.replace) }
        } message: {
            Text("配对成功后会关闭文字整理、录音上传和每日自动汇总，取消等待 Mac 整理的任务。录音、原文和已有日志会保留。")
        }
        .scrollContentBackground(.hidden).background(Palette.paper)
        .scrollDismissesKeyboard(.interactively)
        .animation(.snappy, value: value?.valid)
        .task(id: discoveryID) {
            nearby = "正在查找附近的 Mac…"
            do {
                let names = try await Gateway.discover()
                try Task.checkCancellation()
                needsPermission = false
                nearby = names.isEmpty ? "未发现 Mac，仍可扫码或粘贴" : "发现 \(names.count) 台 Mac"
            } catch {
                guard !Task.isCancelled else { return }
                needsPermission = error is LocalNetworkDenied
                nearby = Gateway.diagnostic(error)
            }
        }
    }

    private func verificationButton(_ label: String, action: PairingUpdate) -> some View {
        Button {
            enteringCode = false
            if action == .replace && hasGrants { replacing = true }
            else { verify(action) }
        } label: {
            HStack {
                if working { ProgressView().controlSize(.small) }
                Text(working ? "正在验证…" : label).font(.headline)
            }.frame(maxWidth: .infinity)
        }
        .primaryAction().controlSize(.large)
        .disabled(working || value?.valid != true || book.demo)
        .accessibilityIdentifier("verifyMac")
    }

    private var permissions: some View {
        Button("检查系统权限", systemImage: "gear") {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            enteringCode = false
            retry.arm(failedAction, revision: book.routeRevision)
            openURL(url) { opened in
                if !opened { retry = PairingReturn() }
            }
        }.buttonStyle(.borderless)
    }

    private func success(_ route: UUID) -> some View {
        let codex = !refreshed && book.health?.mode == "live" && book.health?.summary == "codex" && book.routeRevision == route
        return ContentUnavailableView {
            Label(refreshed ? "连接已更新" : "已连接 Mac", systemImage: "checkmark.circle")
        } description: {
            if refreshed {
                Text("已核验原来的 Mac，保留了原有授权和待整理任务。")
            } else if codex {
                Text("允许后，手动整理时会把所选文字经 Mac 发给 OpenAI，使用 Codex 订阅额度。录音上传和每日自动汇总保持关闭。")
            } else {
                Text("已保存配对信息。你可以在设置中检查服务状态和文字授权。")
            }
        } actions: {
            if codex {
                Button("允许用 Codex 整理文字") {
                    guard book.routeRevision == route, book.health?.mode == "live",
                          book.health?.summary == "codex", !book.demo else { return }
                    book.approvedSummary = "codex"
                    book.cloudText = true
                    dismiss()
                }.primaryAction().accessibilityIdentifier("approvePairText")
            }
            Button(codex ? "仅保存配对" : "完成") { dismiss() }.buttonStyle(.glass)
                .accessibilityIdentifier("finishPairing")
        }
    }

    private func clearIssue() {
        retry = PairingReturn()
        failedAction = nil
        networkHint = false
        issue = ""
    }

    private func verify(_ action: PairingUpdate) {
        guard !working else { return }
        enteringCode = false
        clearIssue()
        guard let value, value.valid else { issue = "配对格式有误，请重新复制。"; return }
        verification = Task {
            defer { verification = nil }
            do {
                try await book.pair(value, action: action)
                guard !Task.isCancelled else { return }
                raw = ""
                refreshed = action == .refresh
                pairedRoute = book.routeRevision
            } catch {
                guard !Task.isCancelled else { return }
                if let problem = error as? URLError {
                    networkHint = [.cannotConnectToHost, .timedOut, .networkConnectionLost,
                                   .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed].contains(problem.code)
                } else {
                    networkHint = error is LocalNetworkDenied
                }
                if networkHint && action != .replace { failedAction = action }
                issue = Gateway.diagnostic(error)
            }
        }
    }
}
