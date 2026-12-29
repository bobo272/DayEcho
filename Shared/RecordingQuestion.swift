#if !os(watchOS)
import Foundation

/// A one-time selection. Full clips are retained locally for revalidation only.
struct RecordingQuestion: Encodable, Sendable {
    struct Source: Encodable, Identifiable, Sendable {
        let id, recorded, text: String
    }
    let question: String
    let sources: [Source]
    private let originals: [Recall.Hit]
    private enum CodingKeys: CodingKey { case question, sources }

    init?(_ input: String, selected: [Recall.Hit]) {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 1024, clean.count <= 256,
              (1...5).contains(selected.count), Set(selected.map(\.id)).count == selected.count,
              selected.allSatisfy({ hit in
                  hit.clip.summaryReady && hit.excerpt.utf8.count <= 2048 && hit.excerpt.count <= 180 &&
                  !hit.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  hit.clip.text.utf8.firstRange(of: hit.excerpt.utf8) != nil
              }) else { return nil }
        originals = selected
        question = clean
        sources = selected.enumerated().map { i, hit in
            Source(id: "S\(i + 1)", recorded: Clock.format(hit.date, "yyyy-MM-dd HH:mm:ss"), text: hit.excerpt)
        }
    }

    /// New arrivals, favorites or listening progress need not invalidate a question.
    func stillCurrent(in clips: [Clip]) -> Bool {
        zip(originals, sources).allSatisfy { hit, source in
            let matches = clips.lazy.filter { $0.id == hit.id }.prefix(2)
            guard matches.count == 1, let current = matches.first else { return false }
            return current.summaryReady && current.text.utf8.elementsEqual(hit.clip.text.utf8) &&
                current.start == hit.clip.start && current.duration == hit.clip.duration &&
                current.hasAudio == hit.clip.hasAudio && current.cues == hit.clip.cues &&
                source.recorded == Clock.format(hit.date, "yyyy-MM-dd HH:mm:ss")
        }
    }

    struct Reply: Decodable {
        struct Point: Decodable {
            let answer, sourceID, quote: String
        }
        let points: [Point]
    }

    struct Citation: Identifiable, Sendable {
        let id: Int
        let answer, quote: String
        let clip: Clip
        let offset: TimeInterval?
    }

    /// Check the actual selection, even if a quote also occurs elsewhere in the archive.
    /// [] means insufficient evidence. nil refuses the entire inconsistent response.
    func verified(_ reply: Reply) -> [Citation]? {
        guard reply.points.count <= 3 else { return nil }
        var result = [Citation]()
        for (i, point) in reply.points.enumerated() {
            guard let index = sources.firstIndex(where: { $0.id == point.sourceID }),
                  point.answer.utf8.count <= 768,
                  !point.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  point.quote.unicodeScalars.count <= 160,
                  point.quote.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count >= 2,
                  sources[index].text.utf8.firstRange(of: point.quote.utf8) != nil else { return nil }
            let clip = originals[index].clip
            result.append(Citation(id: i, answer: point.answer, quote: point.quote, clip: clip,
                                   offset: clip.uniqueOffset(for: point.quote)))
        }
        return result
    }
}
#endif
