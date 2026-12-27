import SwiftUI

struct RecordingHistory: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    private var sessions: [RecordingSession] { book.demo ? [] : (book.archive.sessions ?? []).filter(\.valid) }

    var body: some View {
        let records = sessions
        List {
            if let item = book.watchReport {
                Section {
                    LabeledContent("报告时间", value: Clock.format(item.date, "M月d日 HH:mm"))
                    LabeledContent("当时状态", value: item.label)
                    if item.active {
                        LabeledContent("录音已开启", value: Clock.duration(Double(item.elapsed)))
                        LabeledContent("已保留音频", value: Clock.duration(Double(item.saved)))
                    }
                    LabeledContent("待手机确认", value: "\(item.pending) 段")
                    if item.unreadableCount > 0 {
                        LabeledContent("手表待检查", value: "\(item.unreadableCount) 段")
                    }
                } header: {
                    Label("手表上次报告", systemImage: "applewatch")
                } footer: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("报告可能延迟，当前是否在录音请看手表。待确认数包括已发出但未收到回执的片段。")
                        if item.unreadableCount > 0 {
                            Text("有片段暂时无法读取，原件仍在手表上。请在手表的「记录与同步」中点「重新检查」。")
                        }
                        if item.pending > 0 {
                            Text("将两台设备放在附近，打开拾声。在手表的「记录与同步」中可重试。")
                        }
                    }.foregroundStyle(Palette.detail)
                }
            }
            if records.isEmpty && book.watchReport == nil {
                ContentUnavailableView("还没有录音统计", systemImage: "applewatch",
                    description: Text("在 Apple Watch 结束一次录音并同步后，这里会显示录音时长和手表电量变化。"))
                    .listRowBackground(Color.clear)
            } else if !records.isEmpty {
                let speech = RecordingOverview(records, continuous: false)
                let continuous = RecordingOverview(records, continuous: true)
                if speech.count + continuous.count > 0 {
                    Section {
                        if speech.count > 0 { summary(speech, continuous: false) }
                        if continuous.count > 0 { summary(continuous, continuous: true) }
                    } header: { Text("近 7 天") }
                    footer: {
                        Text("仅用至少 30 分钟、监测期间未充电且读数完整的记录估算整表耗电。电量变化包含其他活动，音频保存比例不能换算成省电比例。")
                    }
                }
                Section {
                    ForEach(records) { row in
                        Button {
                            book.day = row.startedAt
                            dismiss()
                            book.tab = 0
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(Clock.format(row.startedAt, "M月d日 HH:mm")).monospacedDigit()
                                    Spacer()
                                    Text(row.continuous ? "连续录音" : "人声筛选").foregroundStyle(.secondary)
                                }
                                Text("开启 \(Clock.duration(row.elapsed)) · 保存 \(Clock.duration(row.saved))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let start = row.startPercent, let end = row.endPercent {
                                    Text("手表电量  \(start)% → \(end)%").font(.footnote).foregroundStyle(.secondary)
                                }
                                if row.reason != "手动结束" {
                                    Label(row.reason, systemImage: "info.circle").font(.footnote).foregroundStyle(.orange)
                                }
                            }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityHint("查看当天的时间线")
                    }
                } header: { Text("最近 \(records.count) 次") }
                footer: { Text("最多保留最近 60 次统计。轻点一条查看当天的记录。") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .navigationTitle("录音与耗电")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ data: RecordingOverview, continuous: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(continuous ? "连续录音" : "人声筛选", systemImage: continuous ? "record.circle" : "waveform")
                    .font(.headline).foregroundStyle(Palette.ink)
                Spacer()
                Text("\(data.count) 次").font(.subheadline).foregroundStyle(.secondary)
            }
            if data.elapsed > 0 {
                ProgressView(value: min(1, data.saved / data.elapsed))
                    .accessibilityLabel("保留的音频时长占比")
                Text("开启 \(Clock.duration(data.elapsed)) · 保存 \(Clock.duration(data.saved))")
                    .font(.subheadline)
            }
            if let rate = data.dropPerHour {
                LabeledContent("整表每小时下降", value: String(format: "%.1f 个百分点", rate))
                    .font(.subheadline).monospacedDigit()
                Text(data.batterySamples == 1 ? "根据 1 次录音估算" : "按 \(data.batterySamples) 次录音的时长加权计算")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("暂无可用于估算耗电的记录").font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 8)
    }
}
