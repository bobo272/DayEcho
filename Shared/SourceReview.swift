#if !os(watchOS)
import Foundation

/// A filtered preview can only narrow the approved text. It never changes the day's selection.
struct SourceReview: Identifiable, Sendable {
    let id = UUID()
    let input: DigestRequest
    private let fullDay: DigestRequest?

    init(input: DigestRequest) {
        self.input = input
        fullDay = nil
    }

    init?(matching rows: [Clip], in approved: DigestRequest) {
        let subset = DigestRequest(day: approved.date, clips: rows)
        let ids = Set(subset.clips.map(\.id))
        guard !ids.isEmpty, approved.clips.filter({ ids.contains($0.id) }) == subset.clips else { return nil }
        input = subset
        fullDay = approved
    }

    var isFilteredPreview: Bool { fullDay != nil }

    func isCurrent(_ approved: DigestRequest) -> Bool {
        (fullDay ?? input) == approved
    }

    struct Details: Sendable {
        let characters: Int
        let limitIssue: String?
    }

    func details() -> Details {
        let characters = input.clips.reduce(0) { $0 + $1.text.count }
        if isFilteredPreview { return Details(characters: characters, limitIssue: nil) }
        do {
            _ = try input.encodedBody()
            return Details(characters: characters, limitIssue: nil)
        } catch {
            return Details(characters: characters, limitIssue: error.localizedDescription)
        }
    }

    /// Search by time, date and text. A match selects the entire original line for reading.
    func matching(_ term: String) -> [Int] {
        let words = term.split(whereSeparator: { $0.isWhitespace }).map {
            String($0).folding(options: .widthInsensitive, locale: .current)
        }
        guard !words.isEmpty else { return Array(input.clips.indices) }
        var found = [Int]()
        for i in input.clips.indices {
            if i % 32 == 0, Task.isCancelled { return [] }
            let row = input.clips[i]
            if words.allSatisfy({ row.time.contains($0) || input.date.contains($0) ||
                row.text.localizedStandardContains($0) }) { found.append(i) }
        }
        return found
    }

    struct Reading: Sendable {
        var pages = [Substring]()
        var focus: Int?
    }

    /// Leave a little context above the first match. Page boundaries affect
    /// layout only. Concatenating the slices reproduces every original byte.
    static func reading(_ text: String, words: [String] = []) -> Reading {
        let hit = words.lazy.compactMap { text.localizedStandardRange(of: $0)?.lowerBound }.first
        let anchor = hit.map {
            text.index($0, offsetBy: -16, limitedBy: text.startIndex) ?? text.startIndex
        }
        var result = Reading()
        var rest = text[...]
        while !rest.isEmpty {
            if Task.isCancelled { return Reading() }
            var end = rest.prefix(750).endIndex
            if let anchor {
                if rest.startIndex == anchor { result.focus = result.pages.count }
                if rest.startIndex < anchor && anchor < end { end = anchor }
            }
            result.pages.append(rest[..<end])
            rest = rest[end...]
        }
        return result
    }
}
#endif
