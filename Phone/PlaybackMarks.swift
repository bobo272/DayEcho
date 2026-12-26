import SwiftUI

struct PlaybackMarks: View {
    let id: String
    let showText: Bool
    let select: (Int) -> Void
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var passages = [TranscriptPassage]()
    @State private var issue = ""
    private var clip: Clip? { book.archive.clips.first { $0.id == id && $0.hasAudio } }

    var body: some View {
        let points = clip?.markedSeconds ?? []
        NavigationStack {
            List {
                Section {
                    ForEach(points, id: \.self) { point in
                        Button { select(point) } label: {
                            let snippet = passages.last { $0.start < Double(point) + 1 }
                                .map { JournalSearch.excerpt($0.text, words: []) }
                            TimedPlaybackLabel(time: AudioMarks.time(point),
                                               text: snippet ?? "重点 \((points.firstIndex(of: point) ?? 0) + 1)")
                        }
                        .buttonStyle(RowPress())
                        .accessibilityIdentifier("mark-\(point)")
                    }
                    .onDelete { offsets in
                        do {
                            for i in offsets where points.indices.contains(i) {
                                try book.changeMark(id, at: Double(points[i]), removing: true)
                            }
                        } catch { issue = "无法移除标记，请检查储存空间。" }
                    }
                } footer: {
                    if !points.isEmpty { Text("从标记前 5 秒开始回听。移除标记会保留录音和原文。") }
                }
            }
            .overlay {
                if points.isEmpty {
                    ContentUnavailableView("还没有重点", systemImage: "bookmark",
                                           description: Text("录音或回听时，点书签标记此刻。"))
                }
            }
            .navigationTitle("录音重点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton().disabled(points.isEmpty) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("closeMarks")
                }
            }
            .task(id: clip?.cues) {
                guard showText, let clip, clip.cues != nil else { passages = []; return }
                let rows = await Task.detached(priority: .userInitiated) { clip.passages() }.value
                if !Task.isCancelled { passages = rows }
            }
            .alert("拾声", isPresented: Binding(get: { !issue.isEmpty }, set: { if !$0 { issue = "" } })) {
                Button("好", role: .cancel) {}
            } message: { Text(issue) }
        }
    }
}
