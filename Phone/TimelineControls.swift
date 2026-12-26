import SwiftUI

struct TimelineControls: View {
    let timeline: DayTimeline
    @Binding var period: DayTimeline.Period
    @Binding var filter: RecordFilter
    @Binding var newestFirst: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                timeMenu
                kindMenu
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button { newestFirst.toggle() } label: {
                    Label(newestFirst ? "最新在前" : "从早到晚", systemImage: newestFirst ? "arrow.down" : "arrow.up")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityIdentifier("timelineOrder")
                .accessibilityHint(newestFirst ? "改为从早到晚" : "改为最新在前")
                .sensoryFeedback(.selection, trigger: newestFirst)
            }
            .font(.subheadline.weight(.medium))
            .controlSize(.regular)
            .buttonStyle(.glass)
            if period != .day || filter != .all {
                let count = timeline.count(period, filter)
                HStack(spacing: 8) {
                    Text("显示 \(count) / \(timeline.rows.count) 条 · 整理范围不变")
                        .font(.footnote).foregroundStyle(Palette.detail).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("重置") { filter = .all; period = .day }
                        .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 38)
                        .accessibilityIdentifier("timelineReset")
                }.padding(.horizontal, 3)
            }
        }
    }

    private var timeMenu: some View {
        Menu {
            ForEach(DayTimeline.Period.allCases, id: \.self) { item in
                let count = timeline.count(item)
                Button {
                    period = item
                } label: {
                    let name = "\(item.rawValue) · \(count) 条"
                    if item == period { Label(name, systemImage: "checkmark") } else { Text(name) }
                }.disabled(count == 0).accessibilityIdentifier("period-\(item.rawValue)")
            }
        } label: {
            Label(period.rawValue, systemImage: "clock")
        }
        .tint(period == .day ? .primary : Palette.ink)
        .accessibilityLabel("选择时段").accessibilityValue(period.rawValue)
        .accessibilityIdentifier("timelinePeriod")
    }

    private var kindMenu: some View {
        Menu {
            ForEach(RecordFilter.allCases, id: \.self) { item in
                let count = timeline.count(period, item)
                Button {
                    filter = item
                } label: {
                    let name = "\(item.rawValue) · \(count) 条"
                    if item == filter { Label(name, systemImage: "checkmark") } else { Text(name) }
                }.disabled(count == 0 && item != .all)
                    .accessibilityIdentifier("kind-\(item.rawValue)")
            }
        } label: {
            Label(filter == .all ? "类型" : filter.rawValue, systemImage: "line.3.horizontal.decrease")
        }
        .tint(filter == .all ? .primary : Palette.ink)
        .accessibilityLabel("筛选记录").accessibilityValue(filter.rawValue)
        .accessibilityIdentifier("timelineFilter")
    }
}
