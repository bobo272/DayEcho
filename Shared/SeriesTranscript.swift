#if !os(watchOS)
import Foundation

extension PlaybackSeries {
    /// A later transfer can extend either end of a recording, never the selection already open.
    func originalRows(_ ids: [String]) -> ArraySlice<Clip>? {
        guard let first = ids.first, let start = rows.firstIndex(where: { $0.id == first }) else { return nil }
        let selected = rows[start...].prefix(ids.count)
        return selected.map(\.id) == ids ? selected : nil
    }
}

/// A temporary reading view of one linked recording. Never infer times from text length.
struct SeriesTranscript: Sendable {
    struct Line: Identifiable, Sendable {
        let id: String
        let clip: String
        let number: Int
        let offset: TimeInterval
        let time: String
        let timed: Bool
        var excluded: Bool
        var continuesIntoNextPart = false
        var text: String
    }

    let lines: [Line]
    let count: Int
    let missing: Int
    let excluded: Int
    let exportCount: Int
    let export: String?

    /// Keep the exact part list that was opened. New transfers must not enter a pending export.
    init?(_ series: PlaybackSeries, original: [String]? = nil) {
        let rows: ArraySlice<Clip>
        if let original {
            guard let selection = series.originalRows(original) else { return nil }
            rows = selection
        } else { rows = series.rows[...] }
        guard let first = rows.first else { return nil }
        var lines = [Line]()
        var included = [String]()
        var missing = 0, excluded = 0
        for (i, clip) in rows.enumerated() {
            guard !Task.isCancelled else { return nil }
            guard clip.ready else { missing += 1; continue }
            let number = i + 1
            if clip.participates {
                let start = Clock.format(clip.start, "HH:mm:ss")
                included.append("第 \(number) 段 · \(start)\n\(clip.text)")
            } else { excluded += 1 }
            var passages = clip.passages()
            let timed = !passages.isEmpty
            if !timed { passages = [.init(id: 0, start: 0, text: clip.text)] }
            for (j, passage) in passages.enumerated() {
                if j.isMultiple(of: 64) && Task.isCancelled { return nil }
                let time = Clock.format(clip.start.addingTimeInterval(passage.start), "HH:mm:ss")
                lines.append(Line(id: "\(clip.id)-\(j)", clip: clip.id, number: number,
                                  offset: passage.start, time: time, timed: timed,
                                  excluded: !clip.participates, text: passage.text))
            }
        }
        self.lines = lines
        self.count = rows.count
        self.missing = missing
        self.excluded = excluded
        self.exportCount = included.count
        self.export = included.isEmpty ? nil :
            "# \(first.day) · 连续录音原文\n\n" + included.joined(separator: "\n\n")
    }

    func matches(_ query: String) -> [Line] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return lines }
        var matches = [Line]()
        for (i, line) in lines.enumerated() {
            if i.isMultiple(of: 32) && Task.isCancelled { return [] }
            if words.allSatisfy({ line.text.localizedStandardContains($0) || line.time.contains($0) }) {
                matches.append(line)
                continue
            }
            // Recognizers can split a word between two passages, even across a file boundary.
            guard words.count == 1, i + 1 < lines.count else { continue }
            let next = lines[i + 1]
            guard next.number <= line.number + 1 else { continue }
            let joined = line.text + next.text
            guard let span = joined.localizedStandardRange(of: words[0]) else { continue }
            let boundary = line.text.utf8.count
            guard joined.utf8.distance(from: joined.startIndex, to: span.lowerBound) < boundary,
                  joined.utf8.distance(from: joined.startIndex, to: span.upperBound) > boundary else { continue }
            var result = line
            result.excluded = line.excluded || next.excluded
            result.continuesIntoNextPart = line.clip != next.clip
            result.text = joined
            matches.append(result)
        }
        return matches
    }
}
#endif
