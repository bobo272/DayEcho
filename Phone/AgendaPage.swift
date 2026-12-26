import SwiftUI

struct AgendaPage: View {
    @EnvironmentObject private var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var zone
    @State private var agenda: Agenda?
    @State private var displayed: Request?
    @State private var appointment: Appointment?
    @State private var showCompleted = false
    private struct Request: Equatable { let revision: UInt; let minute: Date; let zone: TimeZone }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                let request = Request(revision: book.archiveRevision, minute: context.date, zone: zone)
                Group {
                    if let agenda {
                        if agenda.groups.isEmpty {
                            ContentUnavailableView("暂无待办与日程", systemImage: "checklist", description: Text(
                                agenda.hiddenDays > 0 ? "包含已排除记录的日志已隐藏。请先按新范围重新整理。" :
                                "整理记录后，各天日志中的待办和从今天起的日程草案会出现在这里。"))
                        } else {
                            list(agenda, now: context.date)
                                .disabled(displayed != request)
                        }
                    } else {
                        ProgressView("正在整理待办")
                    }
                }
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
            .navigationTitle("待办与日程")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }.accessibilityIdentifier("closeAgenda")
                }
            }
            .planEditor($appointment, in: book)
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
                    let status = item.done ? "已加入日历" : start < now ? "已过开始时间" : "日程草案"
                    link(item, title: plan.title, caption: "\(stamp(start, group)) · \(plan.minutes) 分钟 · \(status)")
                    if !item.done, start >= now, !item.outdated {
                        Button("加入日历", systemImage: "calendar.badge.plus") {
                            appointment = .init(id: item.index, day: item.day, plan: plan, start: start)
                        }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                            .frame(minWidth: 44, minHeight: 44).disabled(book.busy)
                            .accessibilityValue(plan.title).accessibilityIdentifier("agendaCalendar")
                    }
                }
            }
        }
    }

    private func link(_ item: Agenda.Row, title: String, caption: String, overdue: Bool = false) -> some View {
        Button {
            book.day = item.origin
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.body.weight(.medium)).strikethrough(item.isTask && item.done)
                Text(caption).font(.subheadline).foregroundStyle(overdue ? Color.red : Palette.detail)
                Text(stampDay(item.origin) + "的日志" + (item.outdated ? " · 待更新" : ""))
                    .font(.caption).foregroundStyle(Palette.detail)
            }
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
