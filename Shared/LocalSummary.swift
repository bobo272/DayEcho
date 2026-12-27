#if !os(watchOS)
import Foundation

/// A preview produces disposable text. It cannot write a journal, authorize a request or queue work.
enum LocalSummary {
    enum Failure: LocalizedError {
        case empty, tooLong, noResult
        case disabled, notReady, unsupported, language, unavailable, busy, declined, timeout, interrupted

        /// System diagnostics may quote the prompt or model output. Never display them.
        init(sanitizing error: Error) { self = (error as? Self) ?? .interrupted }

        var errorDescription: String? {
            switch self {
            case .empty: return "请先选择有文字的记录。"
            case .tooLong: return "所选文字超出本机预览长度。请缩小整理范围，或直接核对原文。"
            case .noResult: return "本机没有生成摘要，请稍后重试。"
            case .disabled: return "请先在 iPhone 设置中开启 Apple 智能。"
            case .notReady: return "本机模型尚未就绪，请等系统下载完成后再试。"
            case .unsupported: return "这台 iPhone 无法使用 Apple 智能的本机模型。"
            case .language: return "当前本机模型不支持所选内容的语言，请检查 Apple 智能的语言设置。"
            case .unavailable: return "本机模型暂不可用，请检查 Apple 智能的语言和地区设置。"
            case .busy: return "本机模型正在忙，请稍后再试。"
            case .declined: return "本机模型无法为所选内容生成摘要。你仍可核对原文。"
            case .timeout: return "本机预览超时。请稍后重试。"
            case .interrupted: return "本机预览中断，请稍后重试。原文已保留。"
            }
        }
    }

    // Leave space for instructions and output. These are byte and work limits, not token estimates.
    static let pageBytes = 3000
    static let maxPages = 12

    static func pages(_ input: DigestRequest) throws -> [String] {
        guard !input.clips.isEmpty else { throw Failure.empty }
        var budget = pageBytes * maxPages
        for line in input.clips {
            try Task.checkCancellation()
            budget -= line.time.utf8.count + 2 + line.text.utf8.count
            guard budget >= 0 else { throw Failure.tooLong }
        }
        // Preserve whole clips when possible. A lecture split into five-minute files
        // may only fit if the next clip can use the space left on the preceding page.
        do { return try paginate(input, keepClipsTogether: true) }
        catch Failure.tooLong where input.clips.count > 1 {
            return try paginate(input, keepClipsTogether: false)
        }
    }

    private static func paginate(_ input: DigestRequest, keepClipsTogether: Bool) throws -> [String] {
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
            let room = pageBytes - page.utf8.count - 1 - prefix.utf8.count
            if !page.isEmpty && line.text.utf8.count > room,
               keepClipsTogether || room < (line.text.first?.utf8.count ?? 0) {
                try finishPage()
            }
            if !page.isEmpty { page += "\n" }
            page += prefix
            if page.utf8.count + line.text.utf8.count <= pageBytes {
                page += line.text
                continue
            }
            // A single lecture may span several pages. Carry over the time on every part.
            var rest = line.text[...]
            while !rest.isEmpty {
                try Task.checkCancellation()
                let end = try pageEnd(in: rest, capacity: pageBytes - page.utf8.count)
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
