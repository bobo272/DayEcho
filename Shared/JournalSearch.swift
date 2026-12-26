import Foundation

/// An in-memory view of existing entries. No separate index of personal text is stored.
struct JournalSearch {
    struct Result: Identifiable {
        let id: String
        let date: Date
        let title: String
        let excerpt: String
        let outdated: Bool
    }
    struct Item: Identifiable {
        let day: String
        let date: Date
        let index: Int
        let task: Digest.Todo
        let completed: Bool
        let due: Date?
        var id: String { "\(day)-\(index)" }
    }
    var entries = [Result]()
    var tasks = [Item]()
    var remaining: Int { tasks.prefix { !$0.completed }.count }

    init() {}

    init(_ query: String, in archive: Archive) {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(SearchTerm.init)
        for (day, entry) in archive.entries {
            if Task.isCancelled { return }
            guard let date = Clock.parse(day + " 12:00") else { continue }
            let words = terms.filter { !$0.matches(day: day, date: date) }.map(\.word)
            let digest = entry.digest
            var fields: [(String, String)] = [("日志", digest.journal)]
            fields += digest.notes.map { ($0.title, $0.body) }
            for (index, task) in digest.tasks.enumerated() {
                let due = task.due.flatMap(Clock.parse)
                let dueLabel = task.due ?? ""
                fields.append(("待办", task.title + " " + dueLabel))
                guard terms.allSatisfy({ term in
                    term.matches(day: day, date: date) || task.title.localizedStandardContains(term.word) ||
                    dueLabel.contains(term.word) || (due.map { term.matches(day: Clock.day($0), date: $0) } == true)
                }) else { continue }
                tasks.append(Item(day: day, date: date, index: index, task: task,
                                  completed: entry.completed.contains(index), due: due))
            }
            fields += digest.plan.map { ("计划", $0.title + " " + $0.start) }
            var selected: (String, String)?
            let matches = words.allSatisfy { word in
                guard let field = fields.first(where: {
                    $0.0.localizedStandardContains(word) || $0.1.localizedStandardContains(word)
                }) else { return false }
                if selected == nil { selected = field }
                return true
            }
            if matches {
                let field = selected ?? fields[0]
                entries.append(Result(id: day, date: date, title: field.0,
                                      excerpt: Self.excerpt(field.1, words: words), outdated: entry.outdated == true))
            }
        }
        entries.sort { $0.id > $1.id }
        tasks.sort {
            if $0.completed != $1.completed { return !$0.completed }
            if $0.due != $1.due { return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            if $0.day != $1.day { return $0.day > $1.day }
            return $0.index < $1.index
        }
    }

    private static func excerpt(_ text: String, words: [String]) -> String {
        let match = words.lazy.compactMap { text.localizedStandardRange(of: $0) }.first
        let start = match.flatMap { text.index($0.lowerBound, offsetBy: -16, limitedBy: text.startIndex) }
            ?? text.startIndex
        let slice = text[start...].prefix(104)
        return (start == text.startIndex ? "" : "…") + String(slice).replacingOccurrences(of: "\n", with: " ")
    }
}
