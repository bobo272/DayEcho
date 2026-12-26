import SwiftUI

struct Preferences: View {
    @EnvironmentObject var book: JournalStore
    private enum Operation { case model, connection }
    @State private var working: Operation?
    @State private var completed: Operation?
    @State private var pairing = false
    @State private var issue: (operation: Operation, message: String)?
    @State private var request: Permission?
    @State private var proposedSummary: String?
    enum Permission: String, Identifiable {
        case audio = "允许上传录音？", text = "允许发送文字？", evening = "开启每晚自动汇总？", forget = "解除配对？"
        var id: String { rawValue }
        var info: String {
            switch self {
            case .audio: "新录音和主动重试的片段将经配对的 Mac 发给 OpenAI 转写，使用 API 额度，额度不足可能使用付费余额。请确认已获相关人员许可。"
            case .text: "生成日志时，当天手记和转写将经配对的 Mac 发给 OpenAI。由 Mac 所选的 Codex 或 API 计费。请确认有权分享这些文字。"
            case .evening: "每天 21:30 后尝试发送当天文字。设备休眠或离线时，系统会延后执行。再次打开可补做最近三个未完成的日期，包括历史记录。"
            case .forget: "会移除手机上的配对信息并关闭上传。已保存的本机记录不受影响。"
            }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent { Text(book.watch) } label: {
                        setting("Apple Watch", "applewatch", .gray)
                    }
                    LabeledContent { Text("\(book.archive.clips.count) 条").monospacedDigit() } label: {
                        setting("本机记录", "archivebox.fill", .orange)
                    }
                    if !book.demo {
                        NavigationLink {
                            RecordingHistory()
                        } label: {
                            setting("录音与耗电", "battery.75percent", .green)
                        }
                    }
                    Button {
                        book.demo = true
                        book.tab = 0
                    } label: {
                        HStack {
                            setting(book.demo ? "正在查看示例" : "打开独立示例", "book.fill", .indigo)
                            Spacer()
                            Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold))
                        }
                    }.disabled(book.demo || book.busy || working != nil)
                } header: { Text("拾声 · DayEcho") }
                Section {
                    setting(book.model, "waveform", .teal)
                    operationButton("准备本地中文模型", .model) {
                        action(.model) {
                            try await LocalTranscriber.prepare()
                            book.model = await LocalTranscriber.check()
                        }
                    }
                } header: { Text("设备端转写") }
                footer: { Text("默认在 iPhone 上转写，失败时不会自动上传。下载模型可能需要无线局域网。") }

                serviceSection
                cloudSection
                if let queue = book.archive.queuedSummaries, !queue.isEmpty, !book.demo {
                    Section("等待 Mac 整理") {
                        ForEach(queue.keys.sorted(), id: \.self) { day in
                            if let item = queue[day] {
                                Button {
                                    if let date = Clock.parse(day + " 12:00") {
                                        book.day = date
                                        book.tab = 1
                                    }
                                } label: {
                                    LabeledContent(day, value: "\(item.count) 条文字")
                                }
                                .swipeActions {
                                    Button("取消等待", role: .destructive) { book.cancelSummary(day, id: item.id) }
                                }
                            }
                        }
                    }
                }
                let failures = book.archive.clips.filter { $0.problem != nil }
                let failed = failures.count
                let online = book.uploading ? failures.filter(\.canRetryOnline).count : 0
                if failed > 0 {
                    Section {
                        Button("重试 \(failed) 条失败录音", systemImage: "arrow.clockwise") {
                            book.retry()
                        }.disabled(book.busy || book.demo)
                    } footer: {
                        if online == 0 { Text("将在 iPhone 本地重试。") }
                        else if online == failed { Text("重试会将这 \(online) 条失败录音提交到 OpenAI。") }
                        else { Text("其中 \(online) 条录音将提交到 OpenAI，其余 \(failed - online) 条仅在 iPhone 上重试。") }
                    }
                }
                Section {
                    Label {
                        Text("录音和日志保存在本机，不纳入 iCloud 云备份。可在时间线校对文字、删除录音。删除本机记录不会清除已导出的副本。")
                            .lineSpacing(3)
                    } icon: { Image(systemName: "lock.shield.fill").foregroundStyle(Palette.ink) }
                } header: { Text("数据与隐私") }
                .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("设置")
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .animation(.snappy, value: working)
            .animation(.snappy, value: book.connected)
            .sensoryFeedback(.success, trigger: completed) { _, new in new != nil }
        }
        .task { book.model = await LocalTranscriber.check() }
        .sheet(isPresented: $pairing) { PairPanel() }
        .alert(item: $request) { item in
            let confirm: Alert.Button = item == .forget
                ? .destructive(Text("解除配对")) { book.forget(); resetFeedback() }
                : .default(Text("确认")) {
                    switch item {
                    case .audio:
                        if book.health?.mode == "live", book.health?.audioEnabled == true {
                            book.uploading = true
                        } else { book.message = "转写服务已改变，请检查 Mac 连接后重新确认。" }
                    case .text:
                        if let route = proposedSummary, route == book.health?.summary, book.health?.mode == "live",
                           ["codex", "api"].contains(route) {
                            book.approvedSummary = route
                            book.cloudText = true
                        } else { book.message = "汇总方式已改变，请检查 Mac 连接后重新确认。" }
                    case .evening: if book.cloudText { book.autoJournal = true }
                    case .forget: break
                    }
                }
            let info = item == .text
                ? (proposedSummary == "codex"
                   ? "生成日志时，只将手记和转写文字经 Mac 发给 OpenAI，使用 Codex 订阅额度。额度不足时停止，不会自动改用付费 API。"
                   : "生成日志时，手记和转写文字会经 Mac 发给 OpenAI，使用单独计费的 API 额度。")
                : item.info
            return Alert(title: Text(item.rawValue), message: Text(info),
                         primaryButton: confirm, secondaryButton: .cancel(Text("取消")))
        }
    }
    private var serviceSection: some View {
        Section {
            if let service = book.service {
                LabeledContent {
                    if book.checkingMac && book.health == nil {
                        ProgressView().accessibilityLabel("正在检查连接")
                    } else {
                        Text(book.health == nil ? "等待连接" : "已连接")
                            .foregroundStyle(book.health == nil ? Color.secondary : Color.green)
                    }
                } label: { setting("Mac", "desktopcomputer", .indigo) }
                LabeledContent { Text(service.url).font(.footnote).textSelection(.enabled) } label: {
                    setting("服务地址", "laptopcomputer", .gray)
                }
                if let h = book.health {
                    LabeledContent("汇总方式", value: h.mode == "mock" ? "演示服务" : (h.summary == "codex" ? "Codex 订阅" : "按量付费 API"))
                }
                operationButton("检查连接", .connection) {
                    action(.connection) {
                        _ = try await book.verifiedMac()
                        if book.waitingForMac { book.reconnect() }
                    }
                }
            }
            Button {
                resetFeedback()
                pairing = true
            } label: {
                HStack {
                    setting(book.connected ? "更新配对" : "配对 Mac 服务", "laptopcomputer.and.iphone", Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
            }.disabled(book.busy || working != nil || book.demo)
            if book.connected {
                Button("解除配对", role: .destructive) { request = .forget }
                    .disabled(book.busy || working != nil || book.demo)
            }
        } header: { Text("Mac 服务") }
        footer: {
            if book.demo { Text("退出示例后可管理配对和云端处理。") }
            else if let reason = book.connectionIssue { Text(reason) }
            else if book.connected { Text("换 Wi-Fi 后会自动查找已配对的 Mac。请保持两台设备在同一局域网。") }
            else { Text("配对后可用 Codex 整理文字。只在本机转写时，无需配对。") }
        }
    }
    private var cloudSection: some View {
        Section {
            Toggle(isOn: gate(.text, $book.cloudText)) {
                setting("允许 AI 整理文字", "text.alignleft", Palette.ink)
            }.disabled(!book.cloudText && book.health?.mode != "live")
            if book.health?.summary == "codex" && !book.demo {
                Text("通过 Mac 使用 Codex 订阅。额度不足时暂停，不会切换到付费 API。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(isOn: gate(.evening, $book.autoJournal)) {
                setting("每晚自动汇总", "moon.fill", .indigo)
            }.disabled(!book.cloudText)
            Toggle(isOn: gate(.audio, $book.uploading)) {
                setting("使用 OpenAI 转写", "mic.fill", .red)
            }.disabled(!book.uploading && (book.health?.audioEnabled != true || book.busy))
        } header: { Text("云端处理") }
        footer: {
            if book.demo {
                Text("示例不会上传内容。请回到时间线退出示例。")
            } else if !book.connected {
                Text("先配对 Mac，再开启文字整理。录音可以继续在手机上转写。")
            } else if book.health?.mode == "mock" {
                Text("演示服务不处理个人记录。请在 Mac 上启动方案 A。")
            } else if book.health == nil {
                Text("正在等待 Mac 上线。未连接时仍可在本机录音、转写和校对。")
            } else {
                if book.health?.audioEnabled == false {
                    Text("当前只接收文字。录音在 iPhone 上转写，OpenAI 音频转写需单独配置 API。")
                }
                if !book.cloudText { Text("打开文字整理后可选每晚自动汇总。") }
                Text("分享前请获得参与者许可。关闭开关仅影响后续请求。")
            }
        }
        .disabled(!book.connected || book.demo)
        .tint(Palette.ink)
        .animation(.snappy, value: book.cloudText)
    }
    private func setting(_ title: String, _ symbol: String, _ color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color.gradient, in: .rect(cornerRadius: 7))
        }
    }
    @ViewBuilder
    private func operationButton(_ title: String, _ operation: Operation, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if working == operation {
                    ProgressView().controlSize(.small)
                } else if completed == operation {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("已完成")
                }
            }
        }.disabled(working != nil)
        if let issue, issue.operation == operation {
            Label(issue.message, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.footnote)
        }
    }
    private func gate(_ kind: Permission, _ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { yes in
            if yes {
                if kind == .text { proposedSummary = book.health?.summary }
                request = kind
            } else { value.wrappedValue = false }
        })
    }
    private func resetFeedback() {
        completed = nil
        issue = nil
    }
    private func action(_ operation: Operation, _ work: @escaping () async throws -> Void) {
        working = operation
        resetFeedback()
        Task {
            defer { working = nil }
            do { try await work(); completed = operation }
            catch { issue = (operation, error.localizedDescription) }
        }
    }
}

private struct PairPanel: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.dismiss) var dismiss
    @State private var raw = ""
    @State private var nearby = "正在查找附近的 Mac…"
    @State private var scanning = false
    @State private var discoveryID = 0
    @Environment(\.openURL) private var openURL
    @State private var issue = ""
    @State private var working = false
    private var value: Pairing? { Pairing.scanned(raw) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.system(size: 42, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .accessibilityHidden(true)
                        Text(nearby).font(.headline)
                        Button("重新查找", systemImage: "arrow.clockwise") {
                            nearby = "正在查找附近的 Mac…"
                            discoveryID += 1
                        }.font(.footnote).buttonStyle(.borderless)
                        Text("在 Mac 打开 PlanA.command，再打开 ShowPairing.command。请核对配对码旁的指纹。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineSpacing(3).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    Button("扫描 Mac 配对码", systemImage: "qrcode.viewfinder") { scanning = true }
                        .disabled(working)
                    Label {
                        SecureField("粘贴配对信息", text: $raw)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .disabled(working)
                            .onChange(of: raw) { issue = "" }
                    } icon: { Image(systemName: "key.fill").foregroundStyle(Palette.ink) }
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
                        Text("在 Mac 上打开 Server 文件夹里的 CheckMac.command，可检查服务、局域网和 Codex 登录状态。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("检查系统权限", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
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
                .buttonStyle(.glassProminent).controlSize(.large).tint(Palette.ink)
                .disabled(working || value?.valid != true || book.demo)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .scrollContentBackground(.hidden).background(Palette.paper)
            .scrollDismissesKeyboard(.interactively)
            .animation(.snappy, value: value?.valid)
            .navigationTitle("配对 Mac").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }.disabled(working)
                }
            }
        }.interactiveDismissDisabled(working)
        .fullScreenCover(isPresented: $scanning) {
            PairScanner { pair in
                if let data = try? JSONEncoder().encode(pair) {
                    raw = String(decoding: data, as: UTF8.self)
                    issue = ""
                }
            }
        }
        .task(id: discoveryID) {
            do {
                let names = try await Gateway.discover()
                nearby = names.isEmpty ? "未发现广播，仍可粘贴配对信息" : "发现 \(names.count) 台 Mac"
            } catch { nearby = error.localizedDescription }
        }
    }
    private func verify() {
        guard let value, value.valid else { issue = "配对格式有误，请重新复制。"; return }
        working = true
        Task {
            defer { working = false }
            do { try await book.pair(value); raw = ""; dismiss() }
            catch { issue = Gateway.diagnostic(error) }
        }
    }
}
