import SwiftUI

struct RecordingRow: View {
    let start: Date
    let series: PlaybackSeries
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let marks = series.markCount
        let pending = series.rows.filter(\.awaitingTranscript).count
        let failed = series.rows.filter(\.failedTranscript).count
        HStack(alignment: .top, spacing: 13) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
                    .frame(width: 36, height: 36)
                    .background(Palette.ink.opacity(0.10), in: Circle()).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(Clock.time(start)).font(.system(.headline, design: .rounded)).monospacedDigit()
                    Text("连续录音").font(.subheadline.weight(.medium))
                    if series.rows.contains(where: { $0.favorite == true }) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange)
                            .accessibilityLabel("包含收藏")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                if let first = series.rows.first(where: \.summaryReady) ?? series.rows.first(where: \.ready) {
                    Text(first.preview()).lineSpacing(3).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                        .font(.subheadline).foregroundStyle(.primary.opacity(0.73))
                }
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                    : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Text("\(Clock.duration(series.duration)) · \(series.rows.count) 段")
                    if marks > 0 {
                        Label("\(marks) 处重点", systemImage: "bookmark.fill").foregroundStyle(Palette.ink)
                    }
                }.font(.footnote.weight(.medium)).foregroundStyle(Palette.detail)
                if pending + failed > 0 {
                    Text("已转写 \(series.rows.filter(\.ready).count) / \(series.rows.count) 段" +
                         (failed > 0 ? " · \(failed) 段失败" : ""))
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
            }
        }
        .padding(.vertical, 17).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}

struct RecordingReview: View {
    let first: String
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showMarks = true
    @State private var opened: Selection?
    private struct Selection: Identifiable {
        let clip: Clip
        let offset: TimeInterval?
        var id: String { clip.id }
    }

    var body: some View {
        Group {
            if let series = book.timeline.recordings[first], let head = series.rows.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(Clock.time(head.start)) 开始 · \(Clock.duration(series.duration))")
                            .font(.title3.weight(.semibold)).monospacedDigit()
                        transcription(series)
                        if series.rows.contains(where: \.ready) {
                            NavigationLink {
                                SeriesReader(selection: first, original: series.ids) { id, offset in
                                    open(id, offset: offset)
                                }
                            } label: {
                                Label("查看和搜索全文", systemImage: "text.magnifyingglass")
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("recordingText")
                        }
                        let count = series.markCount
                        if count > 0 && typeSize.isAccessibilitySize {
                            Button {
                                showMarks.toggle()
                            } label: {
                                Label(showMarks ? "片段 \(series.rows.count)" : "重点 \(count)",
                                      systemImage: showMarks ? "list.bullet" : "bookmark")
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(.glass).controlSize(.large)
                            Text(showMarks ? "\(count) 处重点" : "\(series.rows.count) 个片段").font(.headline)
                        } else if count > 0 {
                            Picker("浏览录音", selection: $showMarks) {
                                Text("重点 \(count)").tag(true)
                                Text("片段 \(series.rows.count)").tag(false)
                            }.pickerStyle(.segmented)
                        } else {
                            Text("共 \(series.rows.count) 段 · 回听时点书签标记重点")
                                .font(.subheadline).foregroundStyle(Palette.detail)
                        }
                        if count > 0 && showMarks {
                            RecordingMarks(series: series, revision: book.archiveRevision) { mark in
                                open(mark.clip, offset: AudioMarks.playbackStart(mark.point))
                            }
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(series.rows) { row in
                                    TimelineClipButton(row: row) { open(row.id, offset: nil) }
                                    if row.id != series.rows.last?.id { Divider().padding(.horizontal, 16) }
                                }
                            }.background(Palette.surface, in: .rect(cornerRadius: 26))
                        }
                    }.padding(18).frame(maxWidth: 680)
                }.background(Palette.paper)
            } else {
                ContentUnavailableView("连续片段已变化", systemImage: "arrow.clockwise",
                                       description: Text("请回到时间线查看最新的录音。"))
            }
        }
        .navigationTitle("连续录音")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { selection in
            ClipEditor(clip: selection.clip, focusTime: selection.offset)
        }
    }

    private func open(_ id: String, offset: TimeInterval?) {
        guard let row = book.timeline.recordings[first]?.rows.first(where: { $0.id == id }) else { return }
        opened = Selection(clip: row, offset: offset)
    }

    @ViewBuilder private func transcription(_ series: PlaybackSeries) -> some View {
        let done = series.rows.filter(\.ready).count
        if done < series.rows.count && !book.demo {
            let pending = series.pending(excluding: book.activeID)
            let active = series.rows.firstIndex { $0.id == book.activeID && $0.awaitingTranscript }
            let failed = series.rows.filter(\.failedTranscript).count
            let preferred = pending.intersection(book.preferredClips)
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: Double(done), total: Double(series.rows.count)) {
                    Text("已转写 \(done) / \(series.rows.count) 段").font(.headline)
                }.tint(Palette.ink)
                if let active {
                    Text("正在转写第 \(active + 1) 段").font(.subheadline)
                }
                if book.uploading && book.waitingForMac {
                    let waiting = series.rows.filter { pending.contains($0.id) && $0.canUpload(enabled: true) }
                    if !waiting.isEmpty {
                        Label("\(waiting.count) 段等待 Mac 重新连接", systemImage: "wifi.slash")
                            .font(.footnote).foregroundStyle(Palette.detail)
                    }
                }
                if book.waitingForModel {
                    let waiting = series.rows.filter { pending.contains($0.id) && $0.waitingLocally(uploading: book.uploading) }
                    if !waiting.isEmpty {
                        Label("\(waiting.count) 段暂时无法在本机转写，\(book.model)", systemImage: "waveform")
                            .font(.footnote).foregroundStyle(Palette.detail)
                    }
                }
                if failed > 0 {
                    Text("\(failed) 段失败，请打开对应片段核对后重试。")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
                if !preferred.isEmpty {
                    Text("已优先安排 \(preferred.count) 段。稍后同步的片段按原顺序处理。")
                        .font(.subheadline).accessibilityIdentifier("priorityCount")
                    Button("取消优先", action: book.clearPriority)
                        .frame(minHeight: 44).accessibilityIdentifier("clearPriority")
                } else if !pending.isEmpty && book.archive.clips.contains(where: {
                    $0.id != book.activeID && !pending.contains($0.id) && $0.awaitingTranscript
                }) {
                    Button { book.prioritize(series) } label: {
                        Label(book.preferredClips.isEmpty ? "优先转写这次录音" : "改为优先转写这次录音",
                              systemImage: "arrow.up.to.line")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("priorityRecording")
                    Text("优先处理这 \(pending.count) 段，不打断正在转写的片段。只调整顺序，沿用原转写方式和上传授权。")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
            }.paperPanel(16)
        }
    }
}

private struct RecordingMarks: View {
    let series: PlaybackSeries
    let revision: UInt
    let select: (PlaybackSeries.Mark) -> Void
    @State private var marks = [PlaybackSeries.Mark]()
    @State private var loaded: UInt?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if loaded == revision {
                ForEach(marks) { mark in
                    Button { select(mark) } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Label(AudioMarks.time(mark.elapsed), systemImage: "bookmark.fill")
                                    .monospacedDigit().foregroundStyle(Palette.ink)
                                Text("第 \(mark.part) 段").foregroundStyle(Palette.detail)
                                Spacer(minLength: 0)
                                Image(systemName: "play.circle").font(.title3).foregroundStyle(Palette.ink)
                                    .accessibilityHidden(true)
                            }.font(.subheadline.weight(.medium))
                            Text(mark.excerpt ?? "暂无附近原文，点按定位录音").lineSpacing(4)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            if mark.excluded {
                                Label("不参与整理", systemImage: "minus.circle")
                                    .font(.footnote).foregroundStyle(Palette.detail)
                            }
                        }.paperPanel(16)
                    }
                    .buttonStyle(RowPress())
                    .accessibilityIdentifier("recordingMark-\(mark.part)-\(mark.point)")
                    .accessibilityHint("打开对应片段，定位到重点前最多 5 秒")
                }
                Text("时间从整场录音开头算起。点重点可在对应片段内提前最多 5 秒回听。")
                    .font(.footnote).foregroundStyle(Palette.detail)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: revision) {
            let snapshot = series
            let work = Task.detached(priority: .userInitiated) { snapshot.marks() }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            marks = result
            loaded = revision
        }
    }
}
