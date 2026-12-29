import SwiftUI

struct PlaybackSections: View {
    let rows: [TranscriptPassage]
    let position: TimeInterval
    @State var query: String
    let editable: Bool
    let pause: () -> Void
    let save: (TranscriptPassage, String) throws -> Void
    let select: (TranscriptPassage) -> Void
    @State private var editingIndex: Int?
    @State private var results = [TranscriptPassage]()
    @State private var displayed = ""

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let visible = words.isEmpty ? rows : results
        let current = rows.last { $0.start <= position }?.id
        NavigationStack {
            ScrollViewReader { proxy in
                List(visible) { row in
                    HStack(spacing: 8) {
                        Button { select(row) } label: {
                            TimedPlaybackLabel(time: row.time, text: JournalSearch.excerpt(row.text, words: words),
                                               active: row.id == current)
                        }
                        .buttonStyle(RowPress())
                        .accessibilityIdentifier("playbackSection-\(row.id)")
                        .accessibilityHint("从这一段开始播放")
                        .accessibilityAddTraits(row.id == current ? .isSelected : [])
                        if editable { pencil(for: row) }
                    }
                }
                .listStyle(.plain)
                .disabled(!words.isEmpty && query != displayed)
                .overlay {
                    if visible.isEmpty && displayed == query { ContentUnavailableView.search(text: query) }
                }
                .onAppear {
                    if query.isEmpty, let current { proxy.scrollTo(current, anchor: .center) }
                }
                .task(id: query) {
                    let value = query
                    guard !value.isEmpty else { displayed = ""; results = []; return }
                    let items = rows
                    let work = Task.detached(priority: .userInitiated) { items.matching(value) }
                    let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                    guard !Task.isCancelled, value == query else { return }
                    results = found
                    displayed = value
                    if let first = found.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "查找原文或时间")
            .navigationTitle("按段回听")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editingIndex) { index in
                let row = rows[index]
                PassageEditor(passage: row, text: row.text) { try save(row, $0) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                        .accessibilityIdentifier("closePlaybackSections")
                }
            }
        }
    }

    @ViewBuilder private func pencil(for match: TranscriptPassage) -> some View {
        let index = match.id
        let icon = Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(.rect)
        if match == rows[index] {
            Button { edit(index) } label: { icon }
                .buttonStyle(.borderless)
                .accessibilityLabel("校对 \(match.time)")
                .accessibilityIdentifier("correctPassage-\(index)")
        } else if rows.indices.contains(index + 1) {
            // Search may show a word spanning two passages. Edit only an original passage.
            Menu {
                ForEach([index, index + 1], id: \.self) { i in
                    Button("校对 \(rows[i].time)") { edit(i) }
                }
            } label: { icon }
            .accessibilityLabel("选择要校对的段落")
            .accessibilityIdentifier("choosePassage-\(index)")
        }
    }

    private func edit(_ index: Int) {
        pause()
        editingIndex = index
    }
}

private struct PassageEditor: View {
    let passage: TranscriptPassage
    @State var text: String
    let save: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failure = ""
    @State private var discard = false
    private var changed: Bool { TextCorrection.differs(text, passage.text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("保留 \(passage.time) 的定位和其他段落的时间", systemImage: "clock")
                .font(.subheadline).foregroundStyle(Palette.detail)
            TextEditor(text: $text)
                .font(.body).lineSpacing(5).scrollContentBackground(.hidden)
                .padding(10).background(Palette.surface, in: .rect(cornerRadius: 16))
                .accessibilityLabel("这一段原文")
                .accessibilityIdentifier("passageEditor")
        }
        .padding(16).background(Palette.paper)
        .navigationTitle("校对这一段")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(changed)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    if changed { discard = true } else { dismiss() }
                }.accessibilityIdentifier("cancelPassage")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    do { try save(text) } catch { failure = error.localizedDescription }
                }.disabled(!changed || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("savePassage")
            }
        }
        .confirmationDialog("放弃这段校对？", isPresented: $discard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .alert("未能保存校对", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
            Button("好", role: .cancel) {}
        } message: { Text(failure) }
    }
}

struct TimedPlaybackLabel: View {
    let time: String
    let text: String
    var active = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            layout {
                Text(time).font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(Palette.ink)
                Text(text).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: active ? "waveform" : "play.fill")
                .font(.footnote).foregroundStyle(active ? Palette.ink : Palette.detail)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6).frame(minHeight: 44).contentShape(.rect)
    }
}
