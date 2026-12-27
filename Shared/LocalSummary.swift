#if !os(watchOS)
import Foundation

/// A preview produces disposable text. It cannot write a journal, authorize a request or queue work.
enum LocalSummary {
    enum Failure: LocalizedError {
        case empty, tooLong, noResult
        var errorDescription: String? {
            switch self {
            case .empty: return "请先选择有文字的记录。"
            case .tooLong: return "这次的文字太多，请在「整理范围」中少选几条再试。"
            case .noResult: return "本机没有生成摘要，请稍后重试。"
            }
        }
    }

    // Leave space for instructions and output. These are byte and work limits, not token estimates.
    static let pageBytes = 3000
    static let maxPages = 12

    static func pages(_ input: DigestRequest) throws -> [String] {
        guard !input.clips.isEmpty else { throw Failure.empty }
        var pages = [String]()
        var page = ""
        func finishPage() throws {
            guard pages.count < maxPages else { throw Failure.tooLong }
            pages.append(page)
            page = ""
        }
        for line in input.clips {
            try Task.checkCancellation()
            let prefix = line.time + "  "
            let size = prefix.utf8.count + line.text.utf8.count
            guard size <= pageBytes * maxPages else { throw Failure.tooLong }
            if !page.isEmpty && page.utf8.count + 1 + size > pageBytes { try finishPage() }
            if !page.isEmpty { page += "\n" }
            page += prefix
            if size <= pageBytes {
                page += line.text
                continue
            }
            // A single lecture may span several pages. Carry over the time on every part.
            var rest = line.text[...]
            while !rest.isEmpty {
                try Task.checkCancellation()
                let end = try pageEnd(in: rest, capacity: pageBytes - prefix.utf8.count)
                page += rest[..<end]
                rest = rest[end...]
                if rest.isEmpty { break }
                try finishPage()
                page = prefix
            }
        }
        try finishPage()
        return pages
    }

    // Prefer a sentence ending in the last quarter. If there is none, break only
    // between complete graphemes and preserve every byte for the following part.
    private static func pageEnd(in text: Substring, capacity: Int) throws -> String.Index {
        var end = text.startIndex
        var sentence: String.Index?
        var used = 0
        while end < text.endIndex {
            let character = text[end]
            used += character.utf8.count
            if used > capacity {
                guard end > text.startIndex else { throw Failure.tooLong }
                return sentence ?? end
            }
            text.formIndex(after: &end)
            if used >= capacity * 3 / 4,
               character.isNewline || "。！？!?".contains(character)
                || (character == "." && (end == text.endIndex || text[end].isWhitespace)) {
                sentence = end
            }
        }
        return end
    }

    static func generate(_ input: DigestRequest, progress: @MainActor @Sendable (Int, Int) -> Void = { _, _ in },
                         respond: (String) async throws -> String) async throws -> String {
        let parts = try pages(input)
        var summaries = [String]()
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            await progress(index + 1, parts.count)
            try Task.checkCancellation()
            let response = try await respond("\(input.date)\n\(part)")
            try Task.checkCancellation()
            let text = response.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw Failure.noResult }
            summaries.append(parts.count == 1 ? text : "第 \(index + 1) 段\n\(text)")
        }
        return summaries.joined(separator: "\n\n")
    }
}
#endif
