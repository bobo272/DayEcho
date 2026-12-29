#if !os(watchOS)
import Foundation

/// A one-time review of literal occurrences in the recording open in SeriesReader.
/// Nothing is kept as a rule for future recordings.
struct TermReview: Sendable {
    struct Hit: Identifiable, Sendable {
        let id: Int
        let part: Int
        let passage: TranscriptPassage
        let timed: Bool
        let excluded: Bool
        fileprivate let range: Range<String.Index>

        var before: String { String(passage.text[..<range.lowerBound].suffix(24)) }
        var after: String { String(passage.text[range.upperBound...].prefix(24)) }
    }

    let term: String
    let hits: [Hit]
    private let originals: [Clip]

    private static func parts(_ ids: [String], in clips: [Clip]) throws -> [Clip] {
        guard ids.count > 1, let first = ids.first, let series = PlaybackSeries(around: first, in: clips),
              let index = series.ids.firstIndex(of: first) else { throw PassageCorrection.Issue.stale }
        let rows = Array(series.rows[index...].prefix(ids.count))
        guard rows.map(\.id) == ids else { throw PassageCorrection.Issue.stale }
        return rows
    }

    init(_ query: String, ids: [String], in clips: [Clip]) throws {
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw PassageCorrection.Issue.empty }
        originals = try Self.parts(ids, in: clips)
        var found = [Hit]()
        for (i, clip) in originals.enumerated() where clip.ready {
            try Task.checkCancellation()
            let timed = clip.cues?.isEmpty == false
            // A stale time map must never be flattened by correcting a term.
            let passages = timed ? clip.passages() : [TranscriptPassage(id: 0, start: 0, text: clip.text)]
            for passage in passages {
                let text = passage.text
                var start = text.startIndex
                while let hit = text.range(of: term, options: .literal, range: start..<text.endIndex) {
                    try Task.checkCancellation()
                    guard !hit.isEmpty else { break }
                    start = hit.upperBound
                    guard String.Index(hit.lowerBound, within: text) != nil,
                          String.Index(hit.upperBound, within: text) != nil else { continue }
                    found.append(Hit(id: found.count, part: i + 1, passage: passage, timed: timed,
                                     excluded: !clip.participates, range: hit))
                }
            }
        }
        hits = found
    }

    /// Validate the whole selection before returning a single new archive for atomic storage.
    func applying(_ selection: Set<Int>, replacement: String, to archive: Archive, activeID: String? = nil) throws -> Archive {
        let value = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw PassageCorrection.Issue.empty }
        guard TextCorrection.differs(term, value) else { throw PassageCorrection.Issue.unchanged }
        guard !selection.isEmpty, selection.allSatisfy(hits.indices.contains) else { throw PassageCorrection.Issue.stale }
        let live = try Self.parts(originals.map(\.id), in: archive.clips)
        var result = archive
        let chosen = hits.filter { selection.contains($0.id) }
        for (part, changes) in Dictionary(grouping: chosen, by: \.part) {
            let original = originals[part - 1]
            var row = live[part - 1]
            guard row.id != activeID, row.start == original.start, row.duration == original.duration,
                  row.cues == original.cues, row.text.utf8.elementsEqual(original.text.utf8),
                  let index = result.clips.firstIndex(where: { $0.id == row.id }) else { throw PassageCorrection.Issue.stale }
            for group in Dictionary(grouping: changes, by: { $0.passage.id }).values {
                let first = group[0], text = first.passage.text
                var revised = "", cursor = text.startIndex, edges = [Int]()
                for hit in group {
                    revised += text[cursor..<hit.range.lowerBound]
                    edges.append(revised.utf8.count)
                    revised += value
                    edges.append(revised.utf8.count)
                    cursor = hit.range.upperBound
                }
                revised += text[cursor...]
                // A combining mark or joiner in the replacement can change an unchecked character.
                let bytes = revised.utf8
                guard edges.allSatisfy({
                    String.Index(bytes.index(bytes.startIndex, offsetBy: $0), within: revised) != nil
                }) else { throw PassageCorrection.Issue.invalidBoundary }
                if first.timed {
                    row = try PassageCorrection(source: row, passage: first.passage).replacing(with: revised, in: row)
                } else {
                    row.text = revised
                    row.problem = nil
                }
            }
            result.clips[index] = row
            result.invalidateEntries(using: row.id)
        }
        return result
    }
}
#endif
