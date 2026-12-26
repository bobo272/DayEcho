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
        .onDisappear { verification?.cancel() }
        .onChange(of: phase) { _, next in
            if next == .active && pairedRoute == nil && !scanning && !working {
                discoveryID += 1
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
                        .onChange(of: raw) { issue = "" }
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
                    }
                }
                if !raw.isEmpty && value?.valid != true {
                    Text("配对信息不完整。请扫描二维码，或在 Mac 重新打开 Pair.command 后粘贴。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("也可在 Mac 打开 Pair.command 后粘贴。配对信息包含访问口令，请勿分享。请勿填写 API 密钥。")
            }
            Button(action: verify) {
                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Text(working ? "正在验证…" : "验证并保存").font(.headline)
                }.frame(maxWidth: .infinity)
            }
            .primaryAction().controlSize(.large)
            .disabled(working || value?.valid != true || book.demo)
            .accessibilityIdentifier("verifyMac")
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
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

    private var permissions: some View {
        Button("检查系统权限", systemImage: "gear") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }.buttonStyle(.borderless)
    }

    private func success(_ route: UUID) -> some View {
        let codex = book.health?.mode == "live" && book.health?.summary == "codex" && book.routeRevision == route
        return ContentUnavailableView {
            Label("已连接 Mac", systemImage: "checkmark.circle")
        } description: {
            if codex {
                Text("允许后，手动整理时会把当天手记和转写经 Mac 发给 OpenAI，使用 Codex 订阅额度。录音上传和每晚自动汇总保持关闭。")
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

    private func verify() {
        guard !working else { return }
        networkHint = false
        guard let value, value.valid else { issue = "配对格式有误，请重新复制。"; return }
        issue = ""
        verification = Task {
            defer { verification = nil }
            do {
                try await book.pair(value)
                guard !Task.isCancelled else { return }
                raw = ""
                pairedRoute = book.routeRevision
            } catch {
                guard !Task.isCancelled else { return }
                if let problem = error as? URLError {
                    networkHint = [.cannotConnectToHost, .timedOut, .networkConnectionLost,
                                   .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed].contains(problem.code)
                } else {
                    networkHint = error is LocalNetworkDenied
                }
                issue = Gateway.diagnostic(error)
            }
        }
    }
}
