import SwiftUI

struct TranscriptRetrySheet: View {
    let review: TranscriptRetry
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.verticalSizeClass) private var height
    @State private var selected: Set<String>
    @State private var confirm = false
    @State private var failure = ""

    init(review: TranscriptRetry) {
        self.review = review
        _selected = State(initialValue: review.initial)
    }

    private var online: [TranscriptRetry.Item] { review.onlineItems(in: selected) }

    // Let the actions scroll with the list when a fixed bar would cover the recordings.
    private var scrollActions: Bool { size >= .accessibility3 || height == .compact }

    var body: some View {
        NavigationStack {
            List {
                ForEach(review.days) { day in
                    Section {
                        ForEach(day.rows) { item in row(item) }
                    } header: {
                        let ids = Set(day.rows.map(\.id))
                        let all = ids.isSubset(of: selected)
                        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                            : AnyLayout(HStackLayout())
                        layout {
                            Text(dateLabel(day)).monospacedDigit()
                            if !size.isAccessibilitySize { Spacer() }
                            if review.items.count > 1 {
                                let name = review.days.count == 1 ? (all ? "取消全选" : "全选")
                                    : (all ? "取消当天" : "选当天")
                                Button(name) {
                                    if all { selected.subtract(ids) } else { selected.formUnion(ids) }
                                }
                                .accessibilityHint("只更改这个日期")
                                .accessibilityIdentifier("retryDay-" + day.id)
                            }
                        }
                    }
                }
                if scrollActions {
                    Section {
                        actions.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle("选择转写录音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("closeRetry")
                }
                if review.days.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        let all = selected.count == review.items.count
                        Button(all ? "清空" : "全选") {
                            selected = all ? [] : Set(review.items.map(\.id))
                        }.accessibilityIdentifier("retryAllDays")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !scrollActions { actions.background(.bar) }
            }
            .alert("将 \(online.count) 段录音发送给 OpenAI？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button("确认云端转写") { submit(cloud: true) }
            } message: {
                let duration = Clock.duration(online.reduce(0) { $0 + $1.duration })
                let local = selected.count - online.count
                let rest = local > 0 ? "其余 \(local) 段只在 iPhone 转写。" : ""
                Text("将经 Mac 发送约 \(duration) 的录音。这会使用 API 额度，可能产生费用。\(rest)请确认已获得许可。")
            }
            .alert("未加入转写队列", isPresented: Binding(get: { !failure.isEmpty },
                                                 set: { if !$0 { failure = "" } })) {
                Button("好", role: .cancel) {}
            } message: { Text(failure) }
        }
    }

    private func dateLabel(_ day: TranscriptRetry.Day) -> String {
        guard let stamp = Clock.parse(day.id + " 12:00") else { return day.id }
        let name = Clock.format(stamp, "M月d日")
        if Calendar.current.isDateInToday(stamp) { return "今天 · " + name }
        if Calendar.current.isDateInYesterday(stamp) { return "昨天 · " + name }
        return Clock.format(stamp, "yyyy年M月d日")
    }

    private func row(_ item: TranscriptRetry.Item) -> some View {
        let checked = selected.contains(item.id)
        return Button {
            if checked { selected.remove(item.id) } else { selected.insert(item.id) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(checked ? Palette.ink : Palette.detail)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text("\(Clock.time(item.start)) · \(Clock.duration(item.duration))")
                            .font(.headline.monospacedDigit()).foregroundStyle(.primary).layoutPriority(1)
                        if !size.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(item.origin).font(.caption).foregroundStyle(Palette.detail)
                    }
                    Text(item.problem ?? (item.waiting ? "等待 Mac 连接" : "等待转写"))
                        .font(.subheadline).foregroundStyle(Palette.detail)
                    if !item.online {
                        Label("仅限本机", systemImage: "iphone").font(.footnote).foregroundStyle(Palette.detail)
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.vertical, 4).contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityValue(checked ? "已选" : "未选")
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier("retryItem-" + item.id)
    }

    private var actions: some View {
        let duration = review.items.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.duration }
        return VStack(spacing: 8) {
            Text(selected.isEmpty ? "请勾选录音" : "已选 \(selected.count) 段 · \(Clock.duration(duration))")
                .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Palette.detail)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("retrySummary")
            Button { submit(cloud: false) } label: {
                Group {
                    if size.isAccessibilitySize {
                        Text("本机转写").fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("在 iPhone 转写", systemImage: "iphone")
                    }
                }.frame(maxWidth: .infinity, minHeight: 34)
            }
            .primaryAction().disabled(selected.isEmpty)
            .accessibilityIdentifier("retryLocally")
            if !online.isEmpty {
                Button { confirm = true } label: {
                    if size.isAccessibilitySize {
                        Text("云端转写\(scrollActions ? "\n" : " ")\(online.count) 段…")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    } else {
                        Label("云端转写 \(online.count) 段…", systemImage: "icloud")
                    }
                }.buttonStyle(.glass).accessibilityIdentifier("retryCloud")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private func submit(cloud: Bool) {
        do {
            try book.retry(review, selected: selected, useCloud: cloud)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
