import SwiftUI

struct AudioStoragePage: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var inventory: AudioStorage?
    @State private var displayed: UInt?
    @State private var age = AudioStorage.Age.month
    @State private var selection = Set<String>()
    @State private var confirmation: AudioStorage.Review?
    @State private var removing = false
    @State private var issue = ""
    @State private var notice = ""
    @State private var scannedAt = Date.now

    var body: some View {
        let revision = book.archiveRevision
        Group {
            if let inventory {
                contents(inventory, revision: revision).disabled(removing || displayed != revision)
            } else if issue.isEmpty {
                ProgressView("正在统计本机录音")
            } else {
                ContentUnavailableView("无法读取录音清单", systemImage: "exclamationmark.triangle",
                                       description: Text(issue))
            }
        }
        .navigationTitle("录音空间")
        .task(id: revision) { await load(revision) }
        .onChange(of: age) { _, _ in selection.removeAll(); notice = "" }
        .alert("录音空间", isPresented: Binding(get: { !issue.isEmpty && inventory != nil },
                                          set: { if !$0 { issue = "" } })) {
            Button("好") { issue = "" }
        } message: { Text(issue) }
    }

    private func contents(_ inventory: AudioStorage, revision: UInt) -> some View {
        let candidates = inventory.available(age, now: scannedAt)
        let chosen = candidates.filter { selection.contains($0.id) }
        return List {
            Section {
                overview(inventory)
                if !notice.isEmpty {
                    Label(notice, systemImage: "checkmark.circle").foregroundStyle(Palette.ink)
                        .font(.subheadline).accessibilityIdentifier("cleanupReceipt")
                }
            } footer: {
                Text("只统计拾声在这台 iPhone 上保存的录音。未转写、出错、收藏、标过重点或有续听位置的录音不会列入清理。")
                if inventory.missing > 0 {
                    Text("另有 \(inventory.missing) 段文件无法读取，未计入。")
                }
            }
            if !inventory.files.isEmpty {
                Section {
                    Picker("录音日期", selection: $age) {
                        ForEach(AudioStorage.Age.allCases, id: \.self) { item in
                            Text(item == .all ? "全部日期" : "\(item.rawValue) 天以前").tag(item)
                        }
                    }.accessibilityIdentifier("audioAge")
                    if candidates.isEmpty {
                        Text("这段时间没有可清理的录音。").font(.subheadline).foregroundStyle(Palette.detail)
                    } else {
                        Button(selection.count == candidates.count ? "取消全选" : "全选这 \(candidates.count) 段") {
                            notice = ""
                            selection = selection.count == candidates.count ? [] : Set(candidates.map(\.id))
                        }.accessibilityIdentifier("selectAvailableAudio")
                        ForEach(candidates) { file in audioRow(file) }
                    }
                } header: {
                    Text("可清理 · 按文件大小排列")
                } footer: {
                    Text("清理只移除所选音频，保留文字、日志和待办。文字备份不能恢复音频。")
                }
            }
        }
        .refreshable { await load(book.archiveRevision) }
        .safeAreaInset(edge: .bottom) {
            if !chosen.isEmpty || removing {
                removeButton(inventory, chosen: chosen, revision: revision)
            }
        }
    }

    private func overview(_ inventory: AudioStorage) -> some View {
        let files = inventory.files
        let groups: [(String, Color, AudioStorage.Group)] = [
            ("可手动清理", Palette.ink, .available), ("受保护", .orange, .protected), ("待处理", .secondary, .pending)
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text("本机录音 · \(files.count) 段").font(.subheadline).foregroundStyle(Palette.detail)
            Text(size(inventory.totalBytes)).font(.largeTitle.bold()).monospacedDigit()
            if !files.isEmpty {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(groups.indices, id: \.self) { i in
                            let bytes = files.filter { $0.group == groups[i].2 }.reduce(0) { $0 + $1.bytes }
                            groups[i].1.frame(width: proxy.size.width * CGFloat(bytes) / CGFloat(max(1, inventory.totalBytes)))
                        }
                    }.clipShape(Capsule())
                }.frame(height: 9).accessibilityHidden(true)
                ForEach(groups.indices, id: \.self) { i in
                    let part = files.filter { $0.group == groups[i].2 }
                    LabeledContent {
                        Text(size(part.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(groups[i].1).frame(width: 9, height: 9)
                            Text("\(groups[i].0) · \(part.count) 段")
                        }
                    }.font(.subheadline)
                }
            }
        }.padding(.vertical, 8)
    }

    private func audioRow(_ file: AudioStorage.File) -> some View {
        let on = selection.contains(file.id)
        return Button {
            notice = ""
            if on { selection.remove(file.id) } else { selection.insert(file.id) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(on ? Palette.ink : Palette.detail)
                VStack(alignment: .leading, spacing: 6) {
                    Text(file.clip.preview()).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    Text("\(Clock.format(file.clip.start, "yyyy年M月d日 HH:mm")) · \(Clock.duration(file.clip.duration))")
                        .font(.footnote).foregroundStyle(Palette.detail)
                    Text(size(file.bytes)).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink)
                }
            }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityValue(on ? "已选" : "未选")
            .accessibilityIdentifier("audioCandidate")
    }

    private func removeButton(_ inventory: AudioStorage, chosen: [AudioStorage.File], revision: UInt) -> some View {
        Button(role: .destructive) {
            do { confirmation = try inventory.review(selection, age: age, now: scannedAt) }
            catch { issue = error.localizedDescription }
        } label: {
            if removing { ProgressView("正在清理") }
            else if book.busy { Text("当前处理完成后可清理") }
            else {
                Text("清理 \(chosen.count) 段录音 · \(size(chosen.reduce(0) { $0 + $1.bytes }))")
                    .font(.headline).multilineTextAlignment(.center).padding(.horizontal, 8)
            }
        }
        .buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("reviewAudioCleanup")
        .disabled(book.busy || removing)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .alert("永久删除所选的 \(chosen.count) 段录音？", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation) { review in
            Button("删除录音，保留文字", role: .destructive) {
                Task {
                    removing = true
                    selection.removeAll()
                    notice = ""
                    defer { removing = false }
                    do {
                        try await book.removeReviewedAudio(review, revision: revision)
                        notice = "已清理 \(review.files.count) 段录音，原文已保留。"
                    } catch {
                        issue = error.localizedDescription
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("保留原文、日志和待办。录音和回听定位将无法恢复。")
        }
    }

    private func load(_ revision: UInt) async {
        let archive = book.archive
        let task = Task.detached(priority: .userInitiated) { try AudioStorage(archive, root: Files.root) }
        do {
            let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, revision == book.archiveRevision else { return }
            if !selection.isEmpty, displayed != revision, !removing { issue = "本机记录已变化，请重新选择。" }
            confirmation = nil
            selection.removeAll()
            scannedAt = .now
            inventory = value
            displayed = revision
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
