import SwiftUI

struct PlaybackSections: View {
    let rows: [TranscriptPassage]
    let position: TimeInterval
    @State var query: String
    let select: (TranscriptPassage) -> Void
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
                    Button { select(row) } label: {
                        TimedPlaybackLabel(time: row.time, text: JournalSearch.excerpt(row.text, words: words),
                                           active: row.id == current)
                    }
                    .buttonStyle(RowPress())
                    .accessibilityIdentifier("playbackSection-\(row.id)")
                    .accessibilityHint("从这一段开始播放")
                    .accessibilityAddTraits(row.id == current ? .isSelected : [])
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                        .accessibilityIdentifier("closePlaybackSections")
                }
            }
        }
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
