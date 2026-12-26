import SwiftUI
import UniformTypeIdentifiers

private extension UTType {
    static let dayEchoBackup = UTType(exportedAs: "org.dayecho.text-backup", conformingTo: .data)
}

/// SwiftUI hands only encrypted bytes to the system document picker.
private struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.dayEchoBackup]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              bytes.count <= BackupFile.byteLimit else { throw TextBackup.Failure.invalid }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupCenter: View {
    @EnvironmentObject private var book: JournalStore
    @State private var choosing = false
    @State private var sheet: Selection?
    @State private var issue = ""
    @State private var count: Int?

    private struct Selection: Identifiable {
        let id = UUID()
        let file: URL?
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("已有文字", value: count.map { "\($0) 条" } ?? "…")
                LabeledContent("本机日志", value: "\(book.archive.entries.count) 篇")
                Button("创建加密备份", systemImage: "square.and.arrow.up") {
                    issue = ""
                    sheet = Selection(file: nil)
                }.disabled(count == nil || count == 0 || book.demo)
                    .accessibilityIdentifier("createTextBackup")
            } footer: {
                Text("包含手记、转写、收藏、日志和待办进度，包括不参与整理的文字。录音、未转写的片段、草稿和配对信息不会写入备份。")
                    .foregroundStyle(Palette.detail)
            }

            Section {
                Button("从文件恢复", systemImage: "square.and.arrow.down") {
                    issue = ""
                    choosing = true
                }.disabled(book.demo)
                    .accessibilityIdentifier("chooseTextBackup")
                if !issue.isEmpty { Text(issue).foregroundStyle(.red).font(.footnote) }
            } footer: {
                Text("选择 .dayecho 文件后可先预览。保留本机的编辑和删除记录，相同文字采用更严格的整理范围。")
                    .foregroundStyle(Palette.detail)
            }
        }
        .navigationTitle("文字备份与恢复").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Palette.paper)
        .task(id: book.archiveRevision) {
            let rows = book.archive.clips
            let total = await Task.detached(priority: .userInitiated) {
                rows.reduce(0) { $0 + ($1.ready ? 1 : 0) }
            }.value
            if !Task.isCancelled { count = total }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.dayEchoBackup]) { result in
            switch result {
            case let .success(file): sheet = Selection(file: file)
            case .failure: issue = "无法选择文件，请确认文件已下载。"
            }
        }
        .sheet(item: $sheet) { choice in BackupSheet(file: choice.file) }
    }
}

private struct BackupSheet: View {
    let file: URL?
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var password = ""
    @State private var confirmation = ""
    @State private var issue = ""
    @State private var job: Task<Void, Never>?
    @State private var document: BackupDocument?
    @State private var saving = false
    @State private var preview: TextBackup.Preview?
    @State private var success = ""
    private enum Field { case password, confirmation }
    @FocusState private var focused: Field?
    private var creating: Bool { file == nil }

    var body: some View {
        NavigationStack {
            Group {
                if !success.isEmpty {
                    ContentUnavailableView {
                        Label(creating ? "备份已保存" : "恢复完成", systemImage: "checkmark.circle")
                    } description: {
                        Text(success)
                    } actions: {
                        Button("完成") { dismiss() }.primaryAction()
                    }
                } else {
                    Form {
                        if let preview { summary(preview) } else { passwordFields }
                        if !issue.isEmpty {
                            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.footnote)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollContentBackground(.hidden).background(Palette.paper)
                }
            }
            .navigationTitle(creating ? "创建加密备份" : "恢复文字备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if success.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", systemImage: "xmark") { clear(); dismiss() }
                            .accessibilityIdentifier("cancelTextBackup")
                    }
                }
            }
        }
        .fileExporter(isPresented: $saving, document: document, contentType: .dayEchoBackup,
                      defaultFilename: "拾声-\(Clock.format(.now, "yyyyMMdd-HHmmss"))") { result in
            document = nil
            switch result {
            case .success: success = "请保管好备份文件和密码。下次可以先预览，确认内容后再恢复。"
            case .failure: issue = "未能保存备份，请检查剩余空间或选择其他位置。"
            }
        }
        .onDisappear { clear() }
        .onChange(of: phase) { _, new in
            if new == .background && !saving { clear() }
        }
    }

    @ViewBuilder private var passwordFields: some View {
        Section {
            SecureField(creating ? "设置备份密码" : "备份密码", text: $password)
                .textContentType(creating ? .newPassword : .password)
                .focused($focused, equals: .password)
                .submitLabel(creating ? .next : .go)
                .onSubmit { if creating { focused = .confirmation } else { prepare() } }
                .accessibilityIdentifier("backupPassword")
            if creating {
                SecureField("再次输入密码", text: $confirmation)
                    .textContentType(.newPassword)
                    .focused($focused, equals: .confirmation)
                    .submitLabel(.go)
                    .onSubmit(prepare)
                    .accessibilityIdentifier("confirmBackupPassword")
            }
        } header: {
            Text(creating ? "设置并确认密码" : "输入备份密码").foregroundStyle(Palette.detail)
        } footer: {
            if creating {
                Text("使用至少 10 个字符。拾声不保存密码，忘记后无法恢复备份。请将文件保存到可信的位置。")
                    .foregroundStyle(Palette.detail)
            } else {
                Text("输入创建备份时使用的密码。预览在本机完成，不会更改时间线。")
                    .foregroundStyle(Palette.detail)
            }
        }.disabled(job != nil)
        Section {
            if job != nil {
                HStack(spacing: 12) { ProgressView(); Text(creating ? "正在加密…" : "正在读取…") }
            } else {
                Button(creating ? "加密并保存到文件" : "预览备份", action: prepare)
                    .disabled(book.demo)
                    .accessibilityIdentifier("prepareTextBackup")
            }
        }
    }

    @ViewBuilder private func summary(_ value: TextBackup.Preview) -> some View {
        Section {
            LabeledContent("备份时间", value: Clock.format(value.created, "yyyy年M月d日 HH:mm"))
            LabeledContent("新增文字", value: "\(value.clips.count) 条")
            LabeledContent("新增日志", value: "\(value.entries.count) 篇")
            if !value.newExclusions.isEmpty {
                LabeledContent("本机记录改为不参与整理", value: "\(value.newExclusions.count) 条")
            }
            if value.duplicates > 0 { LabeledContent("内容相同", value: "跳过 \(value.duplicates) 条") }
            if value.conflicts > 0 { LabeledContent("本机已修改或删除", value: "跳过 \(value.conflicts) 条") }
            if value.skippedJournals > 0 { LabeledContent("已有日志或来源不符", value: "跳过 \(value.skippedJournals) 篇") }
        } header: { Text("恢复预览") }
        Section {
            if value.revision != book.archiveRevision {
                Text("本机记录已有变化。请重新输入密码，核对最新预览。")
                Button("重新预览") { preview = nil; issue = "" }
            } else if value.empty {
                Text("没有需要补充的内容。")
            } else {
                if value.cancelledRequests > 0 {
                    Text("因文字或范围变化，\(value.cancelledRequests) 个等待整理的请求将取消。")
                }
                Button("确认恢复") {
                    do {
                        try book.restoreBackup(value)
                        success = "已补充 \(value.clips.count) 条文字、\(value.entries.count) 篇日志。可在时间线按日期查看。"
                        if !value.newExclusions.isEmpty {
                            success += "另有 \(value.newExclusions.count) 条本机记录已排除。"
                        }
                        preview = nil
                    } catch { issue = "未能恢复。请检查存储空间并重新预览。" }
                }.disabled(book.busy || book.demo)
                    .accessibilityIdentifier("applyTextBackup")
                if book.busy { Text("请等待正在处理的录音或日志完成。") }
            }
        } footer: {
            Text("相同文字保留更严格的整理范围。恢复不会写入日历或发送资料。新增恢复文字的日期会跳过每日自动汇总。")
        }
    }

    private func prepare() {
        guard job == nil, !book.demo else { return }
        guard BackupFile.validPassword(password) else {
            issue = "请输入至少 10 个字符的备份密码。"
            focused = .password
            return
        }
        guard !creating || confirmation == password else {
            issue = "两次输入的密码不一致，请再次确认。"
            focused = .confirmation
            return
        }
        focused = nil
        let source = book.archive, revision = book.archiveRevision, pass = password, url = file
        password = ""
        confirmation = ""
        issue = ""
        job = Task { @MainActor in
            defer { if !Task.isCancelled { job = nil } }
            do {
                let work = Task.detached(priority: .userInitiated) { () throws -> (Data?, TextBackup.Preview?) in
                    if let url {
                        let value = try BackupFile.open(BackupFile.read(url), password: pass)
                        return (nil, try value.preview(in: source, revision: revision))
                    }
                    return (try BackupFile.seal(TextBackup(source), password: pass), nil)
                }
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                if let bytes = result.0 {
                    guard book.archiveRevision == revision else {
                        issue = "加密期间本机记录有变动，请重新创建备份。"
                        return
                    }
                    document = BackupDocument(bytes)
                    saving = true
                } else { preview = result.1 }
            } catch {
                if !Task.isCancelled {
                    issue = (error as? TextBackup.Failure)?.localizedDescription ?? "无法读取文件，请确认已下载并重试。"
                }
            }
        }
    }
    private func clear() {
        job?.cancel()
        job = nil
        password = ""
        confirmation = ""
        preview = nil
        if !saving { document = nil }
    }
}
