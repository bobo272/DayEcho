import EventKit
import EventKitUI
import SwiftUI

struct CalendarEditor: UIViewControllerRepresentable {
    let title: String
    let start: Date
    let minutes: Int
    let location: String?
    let completion: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.location = location
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(max(1, minutes)) * 60)
        // Let the system editor select the calendar and confirm the save.
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.event = event
        editor.editViewDelegate = context.coordinator
        return editor
    }

    func updateUIViewController(_ editor: EKEventEditViewController, context: Context) {
        context.coordinator.completion = completion
    }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        var completion: (Bool) -> Void

        init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            completion(action == .saved)
        }
    }
}

private extension Appointment.Overlap {
    var heading: String { duplicate ? "可能是同一项安排" : "时间与另一份草案重叠" }
    var detail: String {
        let status = saved ? "，曾加入日历" : ""
        return "\(day) 的日志中有「\(title.prefix(48))」\(status)。\n草案时间 \(start) · \(minutes) 分钟。拾声没有读取系统日历。"
    }
}

struct CalendarAction: View {
    @EnvironmentObject private var book: JournalStore
    let item: Appointment
    let state: CalendarDraft
    let identifier: String
    @Binding var selection: Appointment?
    @State private var changed = false
    private struct Choice {
        let draft: Appointment
        let overlap: Appointment.Overlap?
        let warning: String?

        var heading: String {
            if warning != nil { return "请核对原话和草案时间" }
            return overlap?.heading ?? "日历中要带上地点吗？"
        }
    }
    @State private var choosing: Choice?

    private func present(_ draft: Appointment, after review: Choice? = nil, withLocation: Bool = false) {
        let now = Date.now
        let candidate = draft.start > now ? draft.start : Appointment.suggestion(after: now)
        guard !book.demo, !book.busy, draft.day == item.day, draft.id == item.id, draft.plan == item.plan,
              draft.canPresent(in: book.archive, at: candidate, now: now)
        else { changed = true; return }
        let overlap = draft.start > now ? draft.overlap(in: book.archive, at: draft.start) : nil
        let warning = draft.start > now ? PlanTimeReview.warning(for: draft.plan, recordedOn: draft.day) : nil
        if review == nil && (draft.plan.evidence?.quotedLocation != nil || overlap != nil || warning != nil) {
            choosing = Choice(draft: draft, overlap: overlap, warning: warning)
            return
        }
        guard review?.overlap == overlap, review?.warning == warning else { changed = true; return }
        var request = draft
        request.includeLocation = withLocation
        selection = request
    }

    var body: some View {
        if state == .expired || state == .upcoming {
            let expired = state == .expired
            Button {
                present(item)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expired ? "calendar.badge.clock" : "calendar.badge.plus")
                        .accessibilityHidden(true)
                    Text(expired ? "改期" : "加入日历")
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Palette.ink.opacity(0.09), in: .capsule)
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(book.demo || book.busy)
            .accessibilityValue(item.plan.title).accessibilityIdentifier(identifier)
            .confirmationDialog(choosing?.heading ?? "", isPresented: Binding(
                get: { choosing != nil }, set: { if !$0 { choosing = nil } }
            ), titleVisibility: .visible, presenting: choosing) { choice in
                if choice.draft.plan.evidence?.quotedLocation != nil {
                    Button("带上地点") { present(choice.draft, after: choice, withLocation: true) }
                    Button("仅标题和时间") { present(choice.draft, after: choice) }
                } else {
                    Button("继续到日历") { present(choice.draft, after: choice) }
                }
                Button("取消", role: .cancel) {}
            } message: { choice in
                let venue = choice.draft.plan.evidence?.quotedLocation.map { "请核对原话中的「\($0)」。这次选择只用于当前草案。" }
                let timing = choice.warning.map { "\($0) 继续后可在日历中调整。" }
                let conflict = choice.overlap.map { (timing == nil ? "" : $0.heading + "。") + $0.detail }
                Text([timing, conflict, venue].compactMap { $0 }.joined(separator: "\n\n"))
            }
            .alert("草案已变化，请重新核对日志。", isPresented: $changed) { Button("好") {} }
        }
    }
}

private struct PlanPresentation: View {
    @EnvironmentObject private var book: JournalStore
    let item: Appointment
    let close: () -> Void
    @State private var opened = Date.now
    @State private var proposed = Appointment.suggestion(after: .now)
    @State private var reviewing = false
    @State private var changed = false
    @State private var overlap: Appointment.Overlap?

    private func review(after checked: Appointment.Overlap? = nil) {
        guard !book.demo, !book.busy, item.canPresent(in: book.archive, at: proposed, now: .now)
        else { changed = true; return }
        let current = item.overlap(in: book.archive, at: proposed)
        if checked == nil, let current { overlap = current; return }
        guard current == checked else { changed = true; return }
        reviewing = true
    }

    var body: some View {
        if item.start > opened {
            editor(at: item.start)
        } else {
            NavigationStack {
                Form {
                    Section {
                        Text(item.plan.title).font(.headline)
                        if let location = item.calendarLocation {
                            Label(location, systemImage: "mappin")
                        }
                        Text("原草案 \(item.plan.start) · \(item.plan.minutes) 分钟")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                    Section {
                        DatePicker("新时间", selection: $proposed, in: opened...)
                    } footer: {
                        Text("请在系统日历中确认后保存。原日志保留草案时间，实际时间以日历为准。")
                    }
                    Section {
                        Button("在日历中确认", systemImage: "calendar.badge.plus") { review() }
                            .disabled(book.busy || book.demo)
                            .accessibilityIdentifier("reviewNewTime")
                            .confirmationDialog(overlap?.heading ?? "", isPresented: Binding(
                                get: { overlap != nil }, set: { if !$0 { overlap = nil } }
                            ), titleVisibility: .visible, presenting: overlap) { other in
                                Button("继续到日历") { review(after: other) }
                                Button("取消", role: .cancel) {}
                            } message: { Text($0.detail) }
                    }
                }
                .navigationTitle("改期").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", systemImage: "xmark", action: close).accessibilityIdentifier("cancelNewTime")
                    }
                }
            }
            .sheet(isPresented: $reviewing) { editor(at: proposed) }
            .alert("请检查草案和新时间", isPresented: $changed) {
                Button("好") {}
            } message: {
                Text("新时间需要晚于现在。如果原文或草案有变化，请返回日志核对。")
            }
        }
    }

    private func editor(at start: Date) -> some View {
        CalendarEditor(title: item.plan.title, start: start, minutes: item.plan.minutes,
                       location: item.calendarLocation) { saved in
            if saved { book.markScheduled(item.plan, at: item.day) }
            if reviewing { reviewing = false }
            if saved || item.start > opened { close() }
        }
    }
}

extension View {
    @MainActor func planEditor(_ selected: Binding<Appointment?>, in book: JournalStore) -> some View {
        sheet(item: selected) { item in
            PlanPresentation(item: item) { selected.wrappedValue = nil }
                .environmentObject(book)
        }
    }
}
