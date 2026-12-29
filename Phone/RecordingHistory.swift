import SwiftUI

extension IncomingReview {
    var title: String {
        if storageIssue { return "请检查 iPhone 存储空间" }
        if incomplete > 0 { return "有 \(incomplete) 段录音接收不完整" }
        if unreadable > 0 { return "有 \(unreadable) 份传输信息无法读取" }
        return "还有 \(awaitingReceipt) 份回执待发送"
    }
}

struct RecordingHistory: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false
    @State private var checkedAt: Date?
    private var sessions: [RecordingSession] { book.demo ? [] : (book.archive.sessions ?? []).filter(\.valid) }

    var body: some View {
        let records = sessions
        List {
            if !book.demo && (book.incomingReview.needsAttention || checking || checkedAt != nil) {
                reception
            }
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
            if records.isEmpty && book.watchReport == nil && !book.incomingReview.needsAttention && checkedAt == nil {
                ContentUnavailableView("还没有录音统计", systemImage: "applewatch",
                    description: Text("在 Apple Watch 结束一次录音并同步后，这里会显示录音时长和手表电量变化。"))
                    .listRowBackground(Color.clear)
            } else if !records.isEmpty {
                let speech = RecordingOverview(records, continuous: false)
                let continuous = RecordingOverview(records, continuous: true)
                Section {
                    NavigationLink {
                        RecordingBatteryView()
                    } label: {
                        Label("按录音时长看耗电", systemImage: "battery.75percent")
                    }
                    .accessibilityIdentifier("recordingBattery")
                }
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

    private var reception: some View {
        let review = book.incomingReview
        return Section {
            if review.storageIssue {
                Label("暂时无法读取、保存或清理传输文件。请检查 iPhone 存储空间。", systemImage: "internaldrive")
            }
            if review.unreadable > 0 {
                LabeledContent("传输信息无法读取", value: "\(review.unreadable) 份")
            }
            if review.incomplete > 0 {
                LabeledContent("录音接收不完整", value: "\(review.incomplete) 段")
            }
            if review.awaitingReceipt > 0 {
                LabeledContent("待发回执", value: "\(review.awaitingReceipt) 份")
            }
            if review.needsAttention || checking {
                Button {
                    guard !checking else { return }
                    checking = true
                    Task {
                        book.checkWatch()
                        await book.ingest()
                        checkedAt = .now
                        checking = false
                    }
                } label: {
                    Label(checking ? "正在检查…" : "重新检查接收", systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
                .disabled(checking).accessibilityIdentifier("retryIncoming")
            } else {
                Label("手机暂无待处理的传输", systemImage: "checkmark.circle")
                    .accessibilityIdentifier("incomingChecked")
            }
        } header: {
            Label("iPhone 接收", systemImage: "iphone")
        } footer: {
            if review.needsAttention {
                VStack(alignment: .leading, spacing: 6) {
                    if let checkedAt {
                        Text("上次检查 " + Clock.format(checkedAt, "HH:mm:ss"))
                            .monospacedDigit().accessibilityIdentifier("incomingCheckTime")
                    }
                    Text("让两台设备靠近，打开两端的拾声。如需重传，在手表「记录与同步」中点「重试同步」。")
                    if review.incomplete > 0 || review.unreadable > 0 {
                        Text("无法核对的文件已保留。确认可以回听前，请保留两端的应用和原件。")
                    }
                    if review.awaitingReceipt > 0 {
                        Text("回执告诉手表，手机已处理对应片段。送达前，手表上可能仍显示待确认。")
                    }
                }.foregroundStyle(Palette.detail)
            }
        }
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
