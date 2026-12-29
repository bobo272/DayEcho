import SwiftUI

struct Preferences: View {
    @EnvironmentObject var book: JournalStore
    @State private var retryReview: TranscriptRetry?
    @State private var pairing = false
    @State private var checkingSetup = false
    @AppStorage(AppPreviewPrivacy.preference) private var hidePreview = true
    @State private var editingSchedule = false
    @State private var request: Permission?
    @State private var proposedSummary: String?
    @State private var proposedRoute: UUID?
    enum Permission: String, Identifiable {
        case audio = "允许上传录音？", text = "允许发送文字？", evening = "开启每日自动汇总？", forget = "解除配对？"
        var id: String { rawValue }
        var info: String {
            switch self {
            case .audio: "本次开启后开始录制并收到的手表片段，以及你主动重试的片段，将经 Mac 发给 OpenAI 转写。之前积压的录音不会自动上传。使用 API 额度，额度不足可能使用付费余额。请确认已获相关人员许可。"
            case .text: "生成日志时，纳入整理范围的文字将经配对的 Mac 发给 OpenAI。由 Mac 所选的 Codex 或 API 计费。请确认有权分享这些文字。"
            case .evening: "每天按设置尝试汇总，设备休眠或离线时可能延后。"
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
                    if !book.demo {
                        Button {
                            checkingSetup = true
                        } label: {
                            HStack {
                                setting("使用前检查", "checklist", .teal)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                        }.accessibilityIdentifier("settingsSetup")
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
                        .badge(book.incomingReview.needsAttention ? "待检查" : nil)
                        .accessibilityIdentifier("recordingHistory")
                        NavigationLink {
                            ConversationPage(voices: book.conversations)
                        } label: {
                            setting("我的对话与声纹", "person.wave.2", .indigo)
                        }.accessibilityIdentifier("voiceSettings")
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
                    }.disabled(book.demo || book.busy || book.checkingMac)
                } header: { Text("拾声 · DayEcho") }
                Section {
                    setting(book.model, "waveform", .teal)
                    LocalModelControls()
                    if book.waitingForModel && book.localModel?.availability != .unavailable && !book.demo {
                        let count = book.archive.clips.filter { $0.waitingLocally(uploading: book.uploading) }.count
                        if count > 0 { Text("模型就绪后，将在本机继续转写 \(count) 段录音。").font(.footnote) }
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
                let failures = book.archive.clips.filter(\.failedTranscript)
                if !failures.isEmpty && !book.demo {
                    Section {
                        Button {
                            retryReview = book.reviewRetry(failures)
                        } label: {
                            LabeledContent {
                                Text("\(failures.count) 段").monospacedDigit()
                            } label: {
                                setting("重新转写", "arrow.clockwise", .orange)
                            }
                        }.accessibilityIdentifier("allRetries")
                    } footer: { Text("按日期选择转写失败的录音。可以只在 iPhone 上重试。") }
                }
                Section {
                    NavigationLink {
                        AudioStoragePage()
                    } label: {
                        setting("录音空间", "internaldrive", .indigo)
                    }.accessibilityIdentifier("audioStorage").disabled(book.demo)
                    NavigationLink {
                        BackupCenter()
                    } label: {
                        setting("文字备份与恢复", "lock.doc", Palette.ink)
                    }
                    .accessibilityIdentifier("backupCenter")
                    .disabled(book.demo)
                    Toggle(isOn: $hidePreview) {
                        setting("隐藏多任务预览", "eye.slash.fill", .gray)
                    }.accessibilityIdentifier("hidePreview").disabled(book.demo)
                } header: { Text("数据与隐私") } footer: {
                    Text("切换 App 时遮住手记和日志。返回拾声无需解锁。")
                    Text("录音和日志保存在本机，不纳入 iCloud 云备份。删除本机记录不会清除已导出的副本。")
                }
            }
            .navigationTitle("设置")
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .animation(.snappy, value: book.connected)
        }
        .task { await book.refreshModel() }
        .sheet(item: $retryReview) { TranscriptRetrySheet(review: $0) }
        .sheet(isPresented: $checkingSetup) { SetupChecklist() }
        .sheet(isPresented: $pairing) { PairPanel() }
        .sheet(isPresented: $editingSchedule) {
            DigestScheduleEditor(value: book.digestSchedule) { book.updateSchedule($0) }
        }
        .alert(item: $request) { item in
            let confirm: Alert.Button = item == .forget
                ? .destructive(Text("解除配对")) { book.forget() }
                : .default(Text("确认")) {
                    guard proposedRoute == book.routeRevision, book.connected, !book.demo else {
                        book.message = "连接已改变，请重新核对 Mac。"
                        return
                    }
                    switch item {
                    case .audio:
                        if book.health?.mode == "live", book.health?.audioEnabled == true {
                            book.uploading = true
                        } else { book.message = "转写服务已改变，请检查 Mac 连接后重新确认。" }
                    case .text:
                        if let route = proposedSummary, route == book.health?.textProvider {
                            book.approvedSummary = route
                            book.cloudText = true
                        } else { book.message = "汇总方式已改变，请检查 Mac 连接后重新确认。" }
                    case .evening: if book.cloudText { book.autoJournal = true }
                    case .forget: break
                    }
                }
            let info = item == .text
                ? (proposedSummary == "codex"
                   ? "生成日志时，只将整理范围内的文字经 Mac 发给 OpenAI，使用 Codex 订阅额度。额度不足时停止，不会自动改用付费 API。"
                   : "生成日志时，整理范围内的文字会经 Mac 发给 OpenAI，使用单独计费的 API 额度。")
                : item == .evening ? eveningConsent : item.info
            return Alert(title: Text(item.rawValue), message: Text(info),
                         primaryButton: confirm, secondaryButton: .cancel(Text("取消")))
        }
    }
    private var eveningConsent: String {
        let schedule = book.digestSchedule
        let provider = book.approvedSummary == "codex" ? "Codex 订阅额度" : "单独计费的 API 额度"
        let scope = schedule.scope == .today ? "只整理当天，跨过午夜不补做。" : "可补做最近三个已到汇总时间的日期，包括之前的记录。"
        return "每天 \(schedule.time) 后，将纳入整理的文字经 Mac 发给 OpenAI，使用\(provider)。\(scope)每个日期每天最多自动尝试一次。设备休眠或离线时可能延后。"
    }

    private var serviceSection: some View {
        Section {
            if let service = book.service {
                LabeledContent {
                    if book.checkingMac {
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
                    LabeledContent("汇总方式", value: h.summaryLabel)
                    if let budget = h.digestBudget {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent("Mac 今日模型调用") {
                                Text("\(budget.used) / \(budget.limit) 次").monospacedDigit()
                            }
                            if budget.limit == 0 {
                                Text("已暂停新调用，仍可读取缓存。").font(.footnote).foregroundStyle(Palette.detail)
                            } else {
                                ProgressView(value: Double(min(budget.used, budget.limit)), total: Double(budget.limit))
                                    .accessibilityHidden(true)
                            }
                            Text("按 Mac 日期 \(budget.day) 统计。长日志会分组调用，订阅额度或 API 余额需另行查看。")
                                .font(.footnote).foregroundStyle(Palette.detail)
                        }.padding(.vertical, 3)
                    }
                }
                if let verified = book.lastMacContact {
                    LabeledContent("上次连通", value: Clock.format(verified, Calendar.current.isDateInToday(verified)
                        ? "HH:mm:ss" : "M月d日 HH:mm"))
                        .font(.subheadline).foregroundStyle(Palette.detail)
                }
                if let reason = book.connectionIssue {
                    Label(reason, systemImage: "exclamationmark.circle").font(.subheadline)
                        .foregroundStyle(Palette.detail)
                }
                MacRetryHint()
                if book.localNetworkDenied {
                    LocalNetworkSettingsButton()
                }
                Button(book.health == nil ? "立即重连" : "检查连接", systemImage: "arrow.clockwise") {
                    let retry = book.health == nil
                    Task {
                        if retry { await book.checkMacAndResume() }
                        else { _ = try? await book.verifiedMac() }
                    }
                }.disabled(book.checkingMac || book.demo).accessibilityIdentifier("verifyConnection")
            }
            Button {
                pairing = true
            } label: {
                HStack {
                    setting(book.connected ? "更新配对" : "配对 Mac 服务", "laptopcomputer.and.iphone", Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
            }.disabled(book.busy || book.checkingMac || book.demo)
            if book.connected {
                Button("解除配对", role: .destructive) { request = .forget }
                    .disabled(book.busy || book.checkingMac || book.demo)
            }
        } header: { Text("Mac 服务") }
        footer: {
            if book.demo { Text("退出示例后可管理配对和云端处理。") }
            else if book.health == nil && book.connected {
                Text("保持拾声打开会自动重连。连通后继续已授权的任务。若仍离线，请在 Mac 上打开 CheckMac.command。")
            }
            else if book.connected { Text("换 Wi-Fi 后会自动查找已配对的 Mac。请保持两台设备在同一局域网。") }
            else { Text("配对后可用 Codex 整理文字。只在本机转写时，无需配对。") }
        }
    }
    private var cloudSection: some View {
        Section {
            Toggle(isOn: gate(.text, $book.cloudText)) {
                setting("允许 AI 整理文字", "text.alignleft", Palette.ink)
            }.disabled(!book.cloudText && book.health?.textProvider == nil)
                .accessibilityIdentifier("allowText")
            if book.health?.textProvider == "codex" && !book.demo {
                Text(book.cloudText ? "通过 Mac 使用 Codex 订阅。额度不足时暂停，不会切换到付费 API。"
                         : "保持关闭时，可在「日志」里选择「只整理这一次」，使用 Codex 订阅额度。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if book.cloudText {
                Button { editingSchedule = true } label: {
                    LabeledContent {
                        Text("\(book.digestSchedule.time) · \(book.digestSchedule.scope.title)").monospacedDigit()
                    } label: { setting("汇总时间", "clock", .indigo) }
                }
                .accessibilityIdentifier("editSchedule")
            }
            Toggle(isOn: gate(.evening, $book.autoJournal)) {
                setting("每日自动汇总", "moon.fill", .indigo)
            }.disabled(!book.cloudText)
                .accessibilityIdentifier("allowEvening")
            if book.autoJournal, let issue = book.scheduleIssue {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(isOn: gate(.audio, $book.uploading)) {
                setting("使用 OpenAI 转写", "mic.fill", .red)
            }.disabled(!book.uploading && (book.health?.audioEnabled != true || book.busy))
                .accessibilityIdentifier("allowAudio")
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
            } else if book.health?.textProvider == nil {
                Text("无法识别汇总方式，请检查 Mac 上的服务配置。")
            } else {
                if book.health?.audioEnabled == false {
                    Text("当前只接收文字。录音在 iPhone 上转写，OpenAI 音频转写需单独配置 API。")
                }
                if !book.cloudText { Text("打开文字整理后可设置每天的汇总时间。") }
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
    private func gate(_ kind: Permission, _ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { yes in
            if yes {
                proposedRoute = book.routeRevision
                if kind == .text { proposedSummary = book.health?.textProvider }
                request = kind
            } else { value.wrappedValue = false }
        })
    }
}

struct LocalModelControls: View {
    @EnvironmentObject private var book: JournalStore

    var body: some View {
        if book.preparingModel {
            HStack(spacing: 12) {
                if let progress = book.modelProgress {
                    ProgressView(progress).accessibilityLabel("正在下载普通话模型")
                } else {
                    ProgressView("准备中…")
                }
                Spacer()
                Button("取消下载") { book.cancelModel() }.buttonStyle(.borderless)
            }
        } else if let state = book.localModel, !state.ready {
            if state.availability == .downloadable {
                Button("准备本地中文模型") { book.prepareModel() }.disabled(book.demo)
            } else {
                Button("重新检查模型") { Task { await book.refreshModel() } }
            }
        }
        if let issue = book.modelIssue {
            Label(issue, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
        }
    }
}
