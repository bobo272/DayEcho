import Foundation

/// Local offsets in the saved audio and text. No transcript copy and no estimate based on reading speed.
struct TranscriptCue: Codable, Equatable, Sendable {
    let milliseconds: Int
    let utf8Offset: Int
    var start: TimeInterval { Double(milliseconds) / 1000 }
}

struct IndexedTranscript: Sendable {
    private(set) var text = ""
    private(set) var cues: [TranscriptCue] = []

    mutating func append(_ fragment: String, at seconds: TimeInterval) {
        let part = text.isEmpty ? fragment.drop(while: \.isWhitespace) : fragment[...]
        guard !part.isEmpty else { return }
        defer { text.append(contentsOf: part) }
        if cues.isEmpty && !text.isEmpty { return }
        guard !part.allSatisfy(\.isWhitespace), seconds >= 0,
              let ms = Int(exactly: (seconds * 1000).rounded()) else { return }
        if let previous = cues.last {
            let delta = ms - previous.milliseconds
            let sentenceEnd = text.last.map { "。！？!?；\n.".contains($0) } == true
            guard delta >= 10_000 || (sentenceEnd && delta >= 3_000) else { return }
        }
        cues.append(.init(milliseconds: ms, utf8Offset: cues.isEmpty ? 0 : text.utf8.count))
    }

    mutating func finish(duration: TimeInterval) {
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = text.utf8.count
        cues.removeAll { $0.start >= duration || !duration.isFinite || $0.utf8Offset >= count }
        if cues.count < 2 { cues.removeAll() }
    }
}

struct TranscriptPassage: Identifiable, Equatable, Sendable {
    let id: Int
    let start: TimeInterval
    let text: String
    var time: String {
        let n = max(0, Int(exactly: start.rounded(.down)) ?? 0)
        if n < 3600 { return String(format: "%02d:%02d", n / 60, n % 60) }
        return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
}

extension Clip {
    /// Construct snippets only when the user opens the list. Invalid, stale or non-character
    /// boundaries disable navigation without affecting the editable transcript.
    func passages() -> [TranscriptPassage] {
        guard hasAudio, duration.isFinite, ready, let cues, cues.count >= 2,
              cues.first?.utf8Offset == 0 else { return [] }
        var rows = [TranscriptPassage]()
        var lower = text.startIndex
        let utf8 = text.utf8
        for (i, cue) in cues.enumerated() {
            let end = i + 1 < cues.count ? cues[i + 1].utf8Offset : utf8.count
            guard cue.start >= 0 && cue.start < duration && cue.start > (rows.last?.start ?? -1),
                  end > cue.utf8Offset, end <= utf8.count,
                  let upper = String.Index(utf8.index(utf8.startIndex, offsetBy: end), within: text) else { return [] }
            let part = text[lower..<upper].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { return [] }
            rows.append(.init(id: i, start: cue.start, text: part))
            lower = upper
        }
        return rows
    }
}

extension Array where Element == TranscriptPassage {
    /// Cues are normally spaced by at most ten seconds of speech. After a long
    /// pause, avoid attaching a misleading quote to an unrelated bookmark.
    func nearMark(_ point: Int) -> String? {
        guard let row = last(where: { $0.start < Double(point) + 1 }),
              row.start >= Double(point) - 12 else { return nil }
        return JournalSearch.excerpt(row.text, words: [])
    }

    func matching(_ query: String) -> [TranscriptPassage] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return self }
        var found = [TranscriptPassage]()
        for (i, row) in enumerated() {
            if i % 64 == 0 && Task.isCancelled { return [] }
            if words.allSatisfy({ row.time.contains($0) || row.text.localizedStandardContains($0) }) {
                found.append(row)
                continue
            }
            // The recognizer can place a boundary in the middle of a Mandarin word.
            guard words.count == 1, i + 1 < count else { continue }
            let joined = row.text + self[i + 1].text
            guard let match = joined.localizedStandardRange(of: words[0]),
                  joined.utf8.distance(from: joined.startIndex, to: match.lowerBound) < row.text.utf8.count else { continue }
            found.append(.init(id: row.id, start: row.start, text: joined))
        }
        return found
    }
}
