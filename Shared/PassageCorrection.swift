#if !os(watchOS)
import Foundation

/// A correction is tied to the exact timed text the user opened. No timing
/// is inferred from a diff, and no neighboring passage may be consumed.
struct PassageCorrection {
    let source: Clip
    let passage: TranscriptPassage

    enum Issue: LocalizedError {
        case stale, empty, unchanged, invalidBoundary

        var errorDescription: String? {
            switch self {
            case .stale: "录音或原文已变化，请返回后重新打开。"
            case .empty: "请保留这一段的文字。"
            case .unchanged: "这段文字没有变化。"
            case .invalidBoundary: "无法保留相邻段落的定位，请检查这段开头或结尾的字符。"
            }
        }
    }

    func replacing(with text: String, in latest: Clip) throws -> Clip {
        let index = passage.id
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw Issue.empty }
        guard latest.id == source.id, latest.hasAudio, source.hasAudio,
              latest.duration == source.duration, latest.start == source.start,
              latest.text.utf8.elementsEqual(source.text.utf8),
              var cues = latest.cues, cues == source.cues else { throw Issue.stale }
        let rows = latest.passages()
        guard rows.indices.contains(index), rows[index].start == passage.start,
              rows[index].text.utf8.elementsEqual(passage.text.utf8) else { throw Issue.stale }
        guard TextCorrection.differs(value, passage.text) else { throw Issue.unchanged }

        // passages() validated all boundaries. Restrict even a repeated phrase
        // to this one interval, preserving its original surrounding whitespace.
        let bytes = latest.text.utf8
        let start = cues[index].utf8Offset
        let end = index + 1 < cues.count ? cues[index + 1].utf8Offset : bytes.count
        guard let lower = String.Index(bytes.index(bytes.startIndex, offsetBy: start), within: latest.text),
              let upper = String.Index(bytes.index(bytes.startIndex, offsetBy: end), within: latest.text),
              let range = latest.text.range(of: passage.text, options: .literal, range: lower..<upper)
        else { throw Issue.invalidBoundary }
        var result = latest
        result.text.replaceSubrange(range, with: value)
        let delta = result.text.utf8.count - bytes.count
        for i in (index + 1)..<cues.count {
            cues[i] = .init(milliseconds: cues[i].milliseconds, utf8Offset: cues[i].utf8Offset + delta)
        }
        result.cues = cues
        result.problem = nil
        // A combining mark or a joined emoji can invalidate a previously valid boundary.
        let revised = result.passages()
        guard revised.count == rows.count, rows.indices.allSatisfy({ i in
            revised[i].text.utf8.elementsEqual((i == index ? value : rows[i].text).utf8)
        }) else { throw Issue.invalidBoundary }
        return result
    }
}

extension Archive {
    mutating func apply(_ edit: PassageCorrection, text: String) throws {
        guard let index = clips.firstIndex(where: { $0.id == edit.source.id }) else {
            throw PassageCorrection.Issue.stale
        }
        clips[index] = try edit.replacing(with: text, in: clips[index])
        invalidateEntries(using: edit.source.id)
    }

    mutating func invalidateEntries(using id: String) {
        for day in entries.keys where entries[day]?.ids.contains(id) == true {
            entries[day]?.outdated = true
        }
    }
}
#endif
