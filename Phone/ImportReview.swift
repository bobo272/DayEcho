import SwiftUI

struct AudioSelection: Identifiable {
    let id = UUID()
    let source: URL
    let day: Date
}

struct ImportReview: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    let selection: AudioSelection
    @State private var item: AudioImport?
    @State private var date: Date
    @State private var cloud = false
    @State private var includeText = true
    @State private var error = ""
    @State private var copying: Task<Void, Never>?
    @State private var fraction = 0.0
    @State private var cancelling = false

    init(selection: AudioSelection) {
        self.selection = selection
        _date = State(initialValue: Calendar.current.isDateInToday(selection.day) ? .now : selection.day)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let item {
                    Form {
                        Section {
                            Label {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.source.lastPathComponent).lineLimit(2).truncationMode(.middle)
                                    Text("\(Clock.duration(item.duration)) · \(item.bytes.formatted(.byteCount(style: .file)))")
                                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                                }
                            } icon: {
                                Image(systemName: "waveform").foregroundStyle(Palette.ink)
                            }.padding(.vertical, 5)
                            DatePicker("记录时间", selection: $date)
                            if let modified = item.modified {
                                Button("采用文件修改时间") { date = modified }
                                    .accessibilityHint(Clock.format(modified, "yyyy年M月d日 HH:mm"))
                            }
                        } footer: {
                            Text("将保存到 \(Clock.format(date, "yyyy年M月d日")) 的时间线。原文件保持不变。")
                        }

                        Section {
                            if book.uploading && item.supportsCloud {
                                Picker("转写方式", selection: $cloud) {
                                    Text("仅在 iPhone 上").tag(false)
                                    Text("OpenAI API").tag(true)
                                }
                            } else {
                                Label("在 iPhone 上转写", systemImage: "iphone")
                            }
                        } footer: {
                            if cloud && book.uploading && item.supportsCloud {
                                Text("这份录音会经 Mac 发给 OpenAI，使用单独计费的 API。请确认已获相关人员许可。")
                            } else if item.needsConversion {
                                Text("在本机将 \(item.format.rawValue.uppercased()) 转为 M4A 副本，原文件保持不变。这段录音仅在 iPhone 上转写，重试也不会上传音频。")
                            } else if !item.supportsCloud {
                                Text("云端仅支持 15 分钟且 24 MB 以内的 AAC 录音。这份录音仅在本机转写，重试时也不会上传音频。")
                            } else {
                                Text("录音仅在本机转写，重试时也不会上传音频。")
                            }
                        }
                        Section {
                            Toggle("转写文字参与整理", isOn: $includeText)
                                .accessibilityIdentifier("includeImport")
                        } footer: {
                            Text(includeText ? "文字整理仍需单独授权。" : "不参与日记、待办和当天原文导出。转写方式保持不变。")
                        }
                        if !error.isEmpty {
                            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                        }
                    }
                    .disabled(copying != nil)
                    .scrollContentBackground(.hidden)
                    .safeAreaInset(edge: .top) {
                        if copying != nil {
                            ProgressView(value: fraction) {
                                Text(cancelling ? "正在取消…" : (item.needsConversion ? "正在转换录音" : "正在复制录音"))
                            } currentValueLabel: {
                                Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            }
                            .accessibilityIdentifier("importProgress")
                            .padding().background(.regularMaterial, in: .rect(cornerRadius: 20))
                            .padding(.horizontal)
                        }
                    }
                } else if error.isEmpty {
                    ProgressView("正在读取录音…")
                } else {
                    ContentUnavailableView("无法导入", systemImage: "waveform.badge.exclamationmark", description: Text(error))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
            .navigationTitle("导入录音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") {
                        if let copying { cancelling = true; copying.cancel() }
                        else { dismiss() }
                    }.disabled(cancelling).accessibilityIdentifier("importCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入", action: save)
                        .primaryAction()
                        .disabled(item == nil || copying != nil || book.demo)
                        .accessibilityIdentifier("importConfirm")
                }
            }
        }
        .interactiveDismissDisabled(copying != nil)
        .onDisappear { copying?.cancel() }
        .onChange(of: book.uploading) { _, _ in cloud = false }
        .task {
            let file = selection.source
            do {
                let metadata = try await Task.detached(priority: .userInitiated) { try AudioImport.inspect(file) }.value
                if !Task.isCancelled { item = metadata }
            } catch let issue as AudioImport.Failure {
                self.error = issue.localizedDescription
            } catch {
                self.error = "无法读取录音。请确认文件已经下载，再重新选择。"
            }
        }
    }

    private func save() {
        guard let item, copying == nil else { return }
        error = ""
        let start = date, useCloud = cloud, allowText = includeText
        fraction = 0
        copying = Task { @MainActor in
            defer { copying = nil; cancelling = false }
            do {
                try await book.importAudio(item, at: start, cloud: useCloud, includeText: allowText) { value in
                    if copying != nil { fraction = max(fraction, value) }
                }
                dismiss()
            } catch is CancellationError {
                dismiss()
            } catch let issue as AudioImport.Failure {
                error = issue.localizedDescription
            } catch {
                self.error = AudioImport.Failure.noCopy.localizedDescription
            }
        }
    }
}
