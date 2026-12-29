import SwiftUI

struct RecordingStops: View {
    @EnvironmentObject private var book: JournalStore
    let notices: [RecordingInterruption]
    @State private var selected: RecordingInterruption?

    var body: some View {
        if let latest = notices.first {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(notices) { stop in
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            if stop.id != latest.id {
                                Text(title(stop)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            }
                            let start = stop.session.day == Clock.day(stop.time)
                                ? Clock.time(stop.session.startedAt) : Clock.format(stop.session.startedAt, "M月d日 HH:mm")
                            Text("\(start) 开始 · 手表已存 \(Clock.duration(stop.session.saved))")
                            if let next = stop.nextStart {
                                let sameDay = Clock.day(next) == Clock.day(stop.time)
                                let time = Clock.format(next, sameDay ? "HH:mm:ss" : "M月d日 HH:mm")
                                Text("下一份报告从 \(time) 开始，相隔约 \(Clock.duration(next.timeIntervalSince(stop.time)))。")
                            } else {
                                Text("暂时没有可对照的后续报告。")
                            }
                            if book.draft == nil {
                                Button {
                                    guard book.draft == nil else { return }
                                    selected = stop
                                } label: {
                                    Label("在此时补写手记", systemImage: "square.and.pencil")
                                        .font(.body.weight(.medium)).foregroundStyle(Palette.ink)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glass).controlSize(.large)
                                .accessibilityLabel("在 \(time(stop)) 补写手记")
                                .accessibilityIdentifier("noteAtStop")
                            }
                        }
                        .font(.subheadline)
                    }
                    if book.draft != nil {
                        Text("已有未完成的手记。请先处理草稿，再补记中断时的内容。")
                    }
                    Text("报告可能延迟，间隔不能说明实际漏录了多久。需要继续录音时，请查看手表并手动开始。")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.footnote).foregroundStyle(Palette.detail)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(notices.count == 1 ? "录音中断" : "录音中断 \(notices.count) 次",
                          systemImage: "exclamationmark.circle")
                        .font(.headline).foregroundStyle(.primary)
                    Text(title(latest)).font(.subheadline).foregroundStyle(Palette.detail)
                }
            }
            .paperPanel(16)
            .sheet(item: $selected) { stop in
                ClipEditor(clip: nil, noteAtStop: stop.time)
            }
        }
    }

    private func time(_ stop: RecordingInterruption) -> String {
        (stop.estimated ? "约 " : "") + Clock.format(stop.time, "HH:mm:ss")
    }

    private func title(_ stop: RecordingInterruption) -> String {
        time(stop) + " · " + stop.cause.rawValue
    }
}
