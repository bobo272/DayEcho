import SwiftUI

struct RecordingBatteryView: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dynamicTypeSize) private var size
    @State private var limit = RecordingLimit.shortClass

    var body: some View {
        let reports = book.demo ? [] : book.archive.sessions ?? []
        let data = RecordingBattery(reports, around: limit)
        List {
            Section {
                let lengths = Picker("录音时长（分钟）", selection: $limit) {
                    ForEach(RecordingLimit.allCases.filter { $0 != .manual }, id: \.self) { item in
                        Text("\(item.rawValue)").tag(item)
                    }
                }
                if size.isAccessibilitySize { lengths.pickerStyle(.menu) }
                else { lengths.pickerStyle(.segmented) }
                Text("近 30 天 · \(data.minutes.lowerBound) 到 \(data.minutes.upperBound) 分钟")
                    .font(.subheadline).foregroundStyle(Palette.detail)
            } header: {
                if !size.isAccessibilitySize { Text("录音时长（分钟）") }
            }
            footer: {
                Text("按麦克风开启时长比较整块手表的电量变化，包含其他应用和亮屏耗电。")
            }

            group("人声筛选", icon: "waveform", data: data.speech)
            group("连续录音", icon: "record.circle", data: data.continuous)

            Section {
                if data.stopped > 0 {
                    LabeledContent("非正常结束", value: "\(data.stopped) 次")
                }
                if data.missingReadings > 0 {
                    LabeledContent("充电或读数不完整", value: "\(data.missingReadings) 次")
                }
                Text("只统计手动结束或到时停止、读数完整且未监测到充电的录音。每种模式满 3 次显示中位数。")
                Text("比如从 80% 到 74%，下降了 6 个百分点。历史读数无法保证下次能录多久，两种模式的差异也可能来自使用环境。")
            } header: { Text("读数说明") }
            .font(.footnote).foregroundStyle(Palette.detail)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .navigationTitle("按时长看耗电")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, icon: String, data: RecordingBattery.Group) -> some View {
        Section {
            if let median = data.medianDrop {
                let number = median.formatted(.number.precision(.fractionLength(0...1)))
                LabeledContent("下降中位数") {
                    Text("\(number) 个百分点").font(.headline).foregroundStyle(Palette.ink)
                }
                DisclosureGroup("查看 \(data.samples.count) 次读数") { details(data.samples) }
            } else if data.samples.isEmpty {
                Text("没有相近时长的有效读数").foregroundStyle(Palette.detail)
            } else {
                details(data.samples)
                Text("已记录 \(data.samples.count) 次，暂不计算中位数。")
                    .font(.footnote).foregroundStyle(Palette.detail)
            }
        } header: {
            Label(title, systemImage: icon)
        }
    }

    private func details(_ samples: [RecordingBattery.Sample]) -> some View {
        ForEach(samples) { sample in
            LabeledContent {
                Text("\(sample.start)% → \(sample.end)%").monospacedDigit()
            } label: {
                Text(Clock.format(sample.date, "M月d日 HH:mm"))
                Text("\(Clock.duration(sample.duration)) · 下降 \(sample.drop) 个百分点")
            }
            .font(.subheadline)
        }
    }
}
