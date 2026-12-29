import SwiftUI

struct ScopeTimeSheet: View {
    let day: DateInterval
    let rows: [Clip]
    let forVoice: Bool
    @Binding var window: SummaryWindow?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var start: Date
    @State private var minutes: Int
    @State private var until: Date
    @State private var toEnd: Bool

    init(day: DateInterval, rows: [Clip], window: Binding<SummaryWindow?>, forVoice: Bool = false) {
        self.day = day
        self.rows = rows
        self.forVoice = forVoice
        _window = window
        let current = window.wrappedValue
        let from = current?.start ?? rows.first?.start ?? day.start
        let first = Calendar.current.dateInterval(of: .minute, for: from)?.start ?? day.start
        let last = current?.end ?? min(day.end, first.addingTimeInterval(45 * 60))
        _start = State(initialValue: first)
        let choice = [45, 90].first { first.addingTimeInterval(Double($0 * 60)) == last }
        _minutes = State(initialValue: current == nil ? 45 : choice ?? 0)
        _until = State(initialValue: min(last, day.end.addingTimeInterval(-60)))
        _toEnd = State(initialValue: last == day.end)
    }

    private var selection: SummaryWindow? {
        if minutes > 0 { return SummaryWindow(from: start, minutes: minutes, in: day) }
        return SummaryWindow(from: start, until: toEnd ? day.end : until, in: day)
    }

    var body: some View {
        let hours = day.start...day.end.addingTimeInterval(-60)
        NavigationStack {
            Form {
                Section {
                    DatePicker("开始时间", selection: $start, in: hours, displayedComponents: .hourAndMinute)
                    let lengths = Picker("时长", selection: $minutes) {
                        Text("45 分钟").tag(45)
                        Text("90 分钟").tag(90)
                        Text("自定义").tag(0)
                    }
                    if size.isAccessibilitySize { lengths.pickerStyle(.menu) }
                    else { lengths.pickerStyle(.segmented) }
                    if minutes == 0 {
                        Toggle("到当天结束", isOn: $toEnd)
                        if !toEnd {
                            DatePicker("结束时间", selection: $until, in: hours, displayedComponents: .hourAndMinute)
                        }
                    }
                } footer: {
                    Text("按记录的开始时间筛选，不含结束时刻。跨出时段的录音保留整段。")
                }
                Section {
                    if let value = selection {
                        let matches = rows.filter(value.contains)
                        LabeledContent(value.label, value: "匹配 \(matches.count) 条")
                            .monospacedDigit()
                        if forVoice {
                            LabeledContent("录音时长", value: Clock.duration(matches.reduce(0) { $0 + $1.duration }))
                        } else {
                            let pending = matches.filter { !$0.ready }.count
                            if pending > 0 { Text("其中 \(pending) 条待转写").foregroundStyle(Palette.detail) }
                        }
                    } else {
                        Label("结束时间需晚于开始时间", systemImage: "clock.badge.exclamationmark")
                    }
                } footer: {
                    Text(forVoice ? "只筛选手表录音，点识别后才会分析。无需等转写完成。" : "只筛选当前列表，已选记录不会改变。")
                }
            }
            .onChange(of: minutes) { old, new in
                guard new == 0, let previous = SummaryWindow(from: start, minutes: old, in: day) else { return }
                toEnd = previous.end == day.end
                until = min(previous.end, hours.upperBound)
            }
            .navigationTitle("按时段筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("筛选") { window = selection; dismiss() }
                        .disabled(selection == nil).accessibilityIdentifier("applyScopeTime")
                }
            }
        }
    }
}
