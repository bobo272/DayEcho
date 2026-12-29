#if !os(watchOS)
import Foundation

/// Both calendar entry points present the same action for a draft.
enum CalendarDraft: Equatable {
    case saved, needsReview, invalid, expired, upcoming

    init(_ plan: Digest.Plan, start: Date?, saved: Bool, outdated: Bool, now: Date) {
        if saved { self = .saved; return }
        if outdated { self = .needsReview; return }
        guard let start, (1...480).contains(plan.minutes),
              !plan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            self = .invalid
            return
        }
        self = start > now ? .upcoming : .expired
    }

    func label(for plan: Digest.Plan) -> String {
        switch self {
        case .saved: "已加入日历"
        case .needsReview: "请重新整理"
        case .invalid: "草案不完整"
        case .expired: "已过开始时间"
        case .upcoming: plan.evidence == nil ? "次日建议" : "日程草案"
        }
    }
}

/// Keep the original draft intact even when choosing another time in the calendar.
struct Appointment: Identifiable {
    let id: Int
    let day: String
    let plan: Digest.Plan
    let start: Date
    var includeLocation = false

    var calendarLocation: String? {
        includeLocation ? plan.evidence?.quotedLocation : nil
    }

    /// Round forward to a quarter hour, also across midnight. This is a suggestion only.
    static func suggestion(after now: Date) -> Date {
        Date(timeIntervalSince1970: ((now.timeIntervalSince1970 / 900).rounded(.down) + 1) * 900)
    }

    /// Recheck just before presenting the system editor, including after a date selection.
    func canPresent(in archive: Archive, at proposed: Date, now: Date) -> Bool {
        guard proposed > now, Clock.parse(plan.start) == start,
              let entry = archive.entries[day], entry.digest.plan.indices.contains(id),
              entry.digest.plan[id] == plan, !entry.scheduled.contains(id),
              entry.outdated != true, archive.includesAllSources(of: entry) else { return false }
        if let evidence = plan.evidence {
            guard entry.ids.contains(evidence.sourceID),
                  let source = archive.clips.first(where: { $0.id == evidence.sourceID }),
                  evidence.matches(source.text) else { return false }
        }
        let state = CalendarDraft(plan, start: start, saved: false, outdated: false, now: now)
        return state == .expired || state == .upcoming
    }
}
#endif
