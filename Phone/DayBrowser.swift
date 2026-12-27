import SwiftUI
import UIKit

struct DayBrowser: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Binding var day: Date
    @State private var showList = false
    @State private var index: DayIndex?

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if !book.demo {
                    Picker("浏览日期", selection: $showList) {
                        Text("日历").tag(false)
                        Text("有记录").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 4)
                }
                if showList && !book.demo {
                    days
                } else {
                    ScrollView {
                        MarkedCalendar(day: $day, dates: book.demo ? [] : (index?.dates ?? []))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 18)
                        if !book.demo, let index, !index.rows.isEmpty {
                            Text("圆点表示当天有记录或日志")
                                .font(.footnote).foregroundStyle(.secondary)
                                .padding(.bottom)
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }
            .navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                if !showList {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成", systemImage: "checkmark") { book.day = day; dismiss() }
                            .accessibilityIdentifier("calendarConfirm")
                    }
                }
            }
        }
        .task(id: book.archiveRevision) {
            guard !book.demo else { return }
            let archive = book.archive
            let work = Task.detached(priority: .userInitiated) { DayIndex(archive: archive) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled && !book.demo { index = result }
        }
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.height(book.demo ? 548 : 632), .large])
        .presentationBackground(.regularMaterial)
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var days: some View {
        if let index {
            if index.rows.isEmpty {
                ContentUnavailableView("还没有记录", systemImage: "calendar",
                    description: Text("保存录音或手记后，可从这里快速回看。"))
            } else {
                List(index.rows) { row in
                    let current = row.id == book.key
                    Button {
                        book.day = row.date
                        dismiss()
                    } label: {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 6) {
                                if size.isAccessibilitySize {
                                    HStack {
                                        Text(Clock.format(row.date, "yyyy年")).foregroundStyle(.secondary)
                                        Spacer(minLength: 4)
                                        if current { currentMark }
                                    }.font(.subheadline)
                                }
                                Text(Clock.format(row.date, size.isAccessibilitySize ? "M月d日" : "yyyy年M月d日"))
                                    .font(.headline).foregroundStyle(.primary)
                                Text(description(row)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if !size.isAccessibilitySize {
                                Spacer(minLength: 4)
                                if current { currentMark }
                                else {
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .padding(.vertical, 4).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityIdentifier("recordedDay")
                }
                .listStyle(.insetGrouped).scrollContentBackground(.hidden)
            }
        } else {
            ProgressView("正在查找日期…").frame(maxHeight: .infinity)
        }
    }

    private var currentMark: some View {
        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("当前日期")
    }

    private func description(_ row: DayIndex.Row) -> String {
        var labels = ["\(row.count) 条记录"]
        if row.pending > 0 { labels.append("\(row.pending) 条待转写") }
        if row.hasJournal { labels.append(row.needsUpdate ? "日志待更新" : "已有日志") }
        return labels.joined(separator: " · ")
    }
}

private struct MarkedCalendar: UIViewRepresentable {
    @Binding var day: Date
    let dates: Set<String>
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    func makeCoordinator() -> Coordinator { Coordinator(day: $day) }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.calendar = Self.calendar
        view.locale = Locale(identifier: "zh_CN")
        view.delegate = context.coordinator
        view.wantsDateDecorations = true
        let behavior = UICalendarSelectionSingleDate(delegate: context.coordinator)
        view.selectionBehavior = behavior
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: day)
        behavior.setSelected(parts, animated: false)
        view.setVisibleDateComponents(parts, animated: false)
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        let changed = context.coordinator.dates.symmetricDifference(dates)
        context.coordinator.dates = dates
        guard !changed.isEmpty else { return }
        // UIKit requests decorations for other months as the user scrolls to them.
        let visible = view.visibleDateComponents
        guard let year = visible.year, let month = visible.month else { return }
        let prefix = String(format: "%04d-%02d-", year, month)
        let components = changed.compactMap { key -> DateComponents? in
            guard key.hasPrefix(prefix), let number = Int(key.suffix(2)) else { return nil }
            return DateComponents(year: year, month: month, day: number)
        }
        if !components.isEmpty { view.reloadDecorations(forDateComponents: components, animated: false) }
    }

    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        let day: Binding<Date>
        var dates = Set<String>()
        init(day: Binding<Date>) { self.day = day }
        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let date = calendarView.calendar.date(from: dateComponents), dates.contains(Clock.day(date)) else { return nil }
            return .default(color: .systemBlue, size: .small)
        }
        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate components: DateComponents?) {
            let calendar = MarkedCalendar.calendar
            guard var parts = components else {
                selection.setSelected(calendar.dateComponents([.year, .month, .day], from: day.wrappedValue), animated: false)
                return
            }
            let clock = calendar.dateComponents([.hour, .minute], from: day.wrappedValue)
            parts.hour = clock.hour
            parts.minute = clock.minute
            if let date = calendar.date(from: parts) { day.wrappedValue = date }
        }
    }
}
