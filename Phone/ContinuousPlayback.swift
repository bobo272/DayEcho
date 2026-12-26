import AVFoundation
import Combine
import SwiftUI

/// isPlaying is also false after an interruption. Only a successful delegate event can advance.
final class PlaybackCompletion: NSObject, AVAudioPlayerDelegate {
    struct End { let player: AVAudioPlayer; let success: Bool }
    let events = PassthroughSubject<End, Never>()

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.events.send(End(player: player, success: flag))
        }
    }
}

struct ContinuousPlayback: View {
    let series: PlaybackSeries
    let selection: String
    @Binding var approved: [String]
    let open: (String, TimeInterval?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        ForEach(Array(series.rows.enumerated()), id: \.element.id) { index, row in
                            Button {
                                if row.id == selection { dismiss() }
                                else { open(row.id, nil) }
                            } label: {
                                part(row, index: index)
                            }
                            .id(row.id)
                            .buttonStyle(RowPress())
                            .accessibilityAddTraits(row.id == selection ? .isSelected : [])
                            .accessibilityIdentifier("part-\(index + 1)")
                        }
                    } header: {
                        Text("\(series.rows.count) 段  ·  \(Clock.duration(series.rows.reduce(0) { $0 + $1.duration }))")
                    }
                }
                .onAppear {
                    if let i = series.rows.firstIndex(where: { $0.id == selection }), i > 1 {
                        proxy.scrollTo(selection, anchor: .center)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { continuationControl }
            .navigationTitle("连续片段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if series.rows.contains(where: \.ready) {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            SeriesReader(selection: selection, original: series.ids) { id, time in open(id, time) }
                        } label: {
                            Text("全文")
                        }.accessibilityIdentifier("readSeries")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("closeParts")
                }
            }
        }
    }

    private var continuationControl: some View {
        Toggle(isOn: Binding(
            get: { !approved.isEmpty },
            set: { approved = $0 ? series.ids : [] }
        )) {
            VStack(alignment: .leading, spacing: 3) {
                Text("播完接下一段").font(.body.weight(.medium))
                Text("仅本次回听有效").font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityHint("点选片段后，回到详情点播放。退出详情后连播关闭。")
        .accessibilityIdentifier("continuousPlayback")
        .padding(.horizontal, 18).padding(.vertical, 13)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    private func part(_ row: Clip, index: Int) -> some View {
        let selected = row.id == selection
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("第 \(index + 1) 段").font(.subheadline.weight(.semibold))
                if selected { Image(systemName: "checkmark.circle.fill").accessibilityLabel("当前片段") }
                if !row.markedSeconds.isEmpty {
                    Image(systemName: "bookmark.fill").foregroundStyle(.orange).accessibilityLabel("有重点")
                }
                Spacer()
                Text(Clock.time(row.start)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            Text(row.ready ? JournalSearch.excerpt(row.text, words: []) : "尚未转写")
                .font(.subheadline).lineLimit(2).foregroundStyle(Palette.detail)
            if let seconds = row.resumeAt {
                Label("上次听到 \(AudioMarks.time(seconds))", systemImage: "play.circle")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}
