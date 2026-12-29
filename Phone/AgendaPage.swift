import SwiftUI

/// Use the same day boundaries, exclusions and refresh rules on the timeline and in the full list.
private struct LiveAgenda<Content: View>: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.timeZone) private var zone
    @State private var agenda: Agenda?
    @State private var displayed: Request?
    private struct Request: Equatable { let revision: UInt; let minute: Date; let zone: TimeZone }
    @ViewBuilder let content: (Agenda?, Date) -> Content

    var body: some View {
        TimelineView(.everyMinute) { context in
            let request = Request(revision: book.archiveRevision, minute: context.date, zone: zone)
            content(agenda, context.date)
                .opacity(agenda == nil || request.revision == displayed?.revision ? 1 : 0)
                .disabled(displayed != request)
                .task(id: request) {
                    let archive = book.archive, previous = agenda
                    let task = Task.detached(priority: .userInitiated) {
                        Agenda(archive, now: request.minute, reusing: previous)
                    }
                    let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                    guard !Task.isCancelled, request.revision == book.archiveRevision else { return }
                    agenda = result
                    displayed = request
                }
        }
    }
}

struct UpcomingAgenda: View {
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LiveAgenda { agenda, now in
            VStack(spacing: 0) {
                if let rows = agenda?.upcoming(at: now), !rows.isEmpty {
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("近期安排", systemImage: "calendar").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("全部").font(.subheadline)
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }.foregroundStyle(Palette.ink)
                            ForEach(rows) { item in
                                if let time = item.time {
                                    let layout = typeSize.isAccessibilitySize
                                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                                    layout {
                                        Text(stamp(time)).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.detail)
                                        switch item.kind {
                                        case .task(let task): Text("截止 · " + task.title)
                                        case .plan(let plan): Text((plan.evidence == nil ? "建议 · " : "草案 · ") + plan.title)
                                        }
                                    }.font(.body.weight(.medium)).lineLimit(2)
                                }
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .paperPanel(16)
                    }
                    .buttonStyle(RowPress()).accessibilityIdentifier("upcomingAgenda")
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func stamp(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今天 " + Clock.time(date) }
        if Calendar.current.isDateInTomorrow(date) { return "明天 " + Clock.time(date) }
        return Clock.format(date, "M月d日 HH:mm")
    }
}

struct AgendaPage: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var appointment: Appointment?
    @State private var planSource: PlanSource?
    @State private var showCompleted = false

    var body: some View {
        NavigationStack {
            LiveAgenda { agenda, now in
                if let agenda {
                    if agenda.groups.isEmpty {
                        ContentUnavailableView("暂无待办与日程", systemImage: "checklist", description: Text(
                            agenda.hiddenDays > 0 ? "包含已排除记录的日志已隐藏。请先按新范围重新整理。" :
                            "整理记录后，各天日志中的待办和从今天起的日程草案会出现在这里。"))
                    } else {
                        list(agenda, now: now)
                    }
                } else {
                    ProgressView("正在整理待办")
                }
            }
            .navigationTitle("待办与日程")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }.accessibilityIdentifier("closeAgenda")
                }
            }
            .planEditor($appointment, in: book)
            .sheet(item: $planSource) { source in
                ClipEditor(clip: source.clip, search: source.quote, focusTime: source.offset)
            }
        }
    }

    private func list(_ agenda: Agenda, now: Date) -> some View {
        List {
            ForEach(Agenda.Group.allCases, id: \.self) { group in
                if let rows = agenda.groups[group] {
                    if group == .completed {
                        Section {
                            DisclosureGroup("已完成 · \(rows.count)", isExpanded: $showCompleted) {
                                ForEach(rows) { row($0, group: group, now: now) }
                            }.accessibilityIdentifier("completedTasks")
                        }
                    } else {
                        Section("\(group.label) · \(rows.count)") {
                            ForEach(rows) { row($0, group: group, now: now) }
                        }
                    }
                }
            }
            Section {
                if agenda.hiddenDays > 0 {
                    Label("有 \(agenda.hiddenDays) 天的日志包含已排除的记录，重新整理后再显示。", systemImage: "hand.raised")
                }
                Text("点标题查看原日志。日程显示草案时间，实际安排以系统日历为准。拾声不会读取日历。")
            }.font(.footnote).foregroundStyle(Palette.detail).listRowBackground(Color.clear)
        }
    }

    private func row(_ item: Agenda.Row, group: Agenda.Group, now: Date) -> some View {
        HStack(alignment: .top, spacing: 6) {
            switch item.kind {
            case .task(let task):
                Button {
                    book.toggleTask(item.index, matching: task, at: item.day)
                } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(item.done ? Palette.ink : Palette.detail)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }.buttonStyle(.plain)
                    .accessibilityLabel(item.done ? "标记为未完成" : "标记为已完成")
                    .accessibilityValue(task.title).accessibilityIdentifier("agendaCheck")
                    .sensoryFeedback(.selection, trigger: item.done)
                link(item, title: task.title, caption: item.displayTime.map { "截止 \(stamp($0, group))" } ?? "未设截止时间",
                     overdue: group == .overdue)
            case .plan(let plan):
                if let start = item.time {
                    Image(systemName: "calendar").font(.title3).foregroundStyle(Palette.ink)
                        .frame(width: 44, height: 44).accessibilityHidden(true)
                    let state = CalendarDraft(plan, start: start, saved: item.done, outdated: item.outdated, now: now)
                    let separator = typeSize.isAccessibilitySize ? "\n" : " · "
                    VStack(alignment: .leading, spacing: 6) {
                        link(item, title: plan.title, caption: "\(stamp(start, group)) · \(plan.minutes) 分钟\(separator)\(state.label(for: plan))")
                        if !item.outdated, plan.evidence != nil {
                            PlanSourceLink(plan: plan, day: item.day, selection: $planSource)
                        }
                        CalendarAction(item: .init(id: item.index, day: item.day, plan: plan, start: start),
                                       state: state, identifier: "agendaCalendar", selection: $appointment)
                    }
                }
            }
        }
    }

    private func link(_ item: Agenda.Row, title: String, caption: String, overdue: Bool = false) -> some View {
        Button {
            book.day = item.origin
            book.tab = 1
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.body.weight(.medium)).strikethrough(item.isTask && item.done)
                Text(caption).font(.subheadline).foregroundStyle(overdue ? Color.red : Palette.detail)
                Text(stampDay(item.origin) + "的日志" + (item.outdated ? " · 待更新" : ""))
                    .font(.caption).foregroundStyle(Palette.detail)
            }
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityHint("查看当天日志").accessibilityIdentifier("agendaSource")
    }

    private func stampDay(_ date: Date) -> String {
        let sameYear = Clock.format(date, "yyyy") == Clock.format(.now, "yyyy")
        return Clock.format(date, sameYear ? "M月d日" : "yyyy年M月d日")
    }

    private func stamp(_ date: Date, _ group: Agenda.Group) -> String {
        group == .today || group == .tomorrow ? Clock.time(date) : stampDay(date) + " " + Clock.time(date)
    }
}

private extension Agenda.Group {
    var label: String {
        switch self {
        case .overdue: "已逾期"
        case .today: "今天"
        case .tomorrow: "明天"
        case .later: "以后"
        case .undated: "未定时间"
        case .completed: "已完成"
        }
    }
}
