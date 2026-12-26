#if !os(watchOS)
import Foundation

/// A selection belongs to a particular journal, including its completion and calendar state.
struct JournalShare: Identifiable {
    enum Item: Hashable {
        case journal
        case note(Int)
        case task(Int)
        case plan(Int)
    }

    let id = UUID()
    let day: String
    let entry: JournalEntry
    let demo: Bool
    let initial: Item

    var items: [Item] {
        let digest = entry.digest
        var result = [Item]()
        if !digest.journal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(.journal) }
        result += digest.notes.indices.map(Item.note)
        result += digest.tasks.indices.map(Item.task)
        result += digest.plan.indices.map(Item.plan)
        return result
    }

    func isCurrent(in archive: Archive, demo activeDemo: Bool) -> Bool {
        guard demo == activeDemo else { return false }
        if demo { return true }
        guard archive.entries[day] == entry, !entry.ids.isEmpty else { return false }
        var sources = Set(entry.ids)
        for clip in archive.clips where sources.contains(clip.id) {
            guard clip.participates else { return false }
            sources.remove(clip.id)
        }
        return sources.isEmpty
    }

    func plainText(_ selected: Set<Item>) -> String? {
        let parts = items.filter(selected.contains)
        let digest = entry.digest
        var sections = [String]()
        for item in parts {
            switch item {
            case .journal:
                sections.append(digest.journal)
            case .note(let i):
                let note = digest.notes[i]
                sections.append("\(note.title)\n\(note.body)")
            case .task(let i):
                let task = digest.tasks[i]
                let state = entry.completed.contains(i) ? "已完成" : "待办"
                let due = task.due.map { "\n截止 \($0)" } ?? ""
                sections.append("\(state) · \(task.title)\(due)")
            case .plan(let i):
                let plan = digest.plan[i]
                let state = entry.scheduled.contains(i) ? "已加入日历" : "日程草案"
                sections.append("\(state) · \(plan.title)\n\(plan.start) · \(plan.minutes) 分钟")
            }
        }
        if sections.count > 1 { sections.insert(day, at: 0) }
        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }

    func markdown(_ selected: Set<Item>) -> String? {
        let original = entry.digest
        let tasks = original.tasks.indices.filter { selected.contains(.task($0)) }
        let plan = original.plan.indices.filter { selected.contains(.plan($0)) }
        let digest = Digest(
            journal: selected.contains(.journal) ? original.journal : "",
            notes: original.notes.indices.compactMap { selected.contains(.note($0)) ? original.notes[$0] : nil },
            tasks: tasks.map { original.tasks[$0] },
            plan: plan.map { original.plan[$0] }
        )
        let completed = Set(tasks.indices.filter { entry.completed.contains(tasks[$0]) })
        let scheduled = Set(plan.indices.filter { entry.scheduled.contains(plan[$0]) })
        let body = digest.markdown(completed: completed, scheduled: scheduled)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : "# \(day) · 拾声\n\n" + body
    }
}
#endif
