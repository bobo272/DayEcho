#if !os(watchOS)
import Foundation

/// An exact citation can survive without audio. Seek only when it identifies a
/// single location in the current transcript and the stored timestamps validate.
struct PlanSource: Identifiable {
    let clip: Clip
    let quote: String
    let offset: TimeInterval?
    var id: String { clip.id }

    init?(_ plan: Digest.Plan, day: String, in archive: Archive) {
        guard let evidence = plan.evidence, let entry = archive.entries[day],
              entry.outdated != true, entry.digest.plan.contains(plan),
              entry.ids.contains(evidence.sourceID), archive.includesAllSources(of: entry),
              let clip = archive.clips.first(where: { $0.id == evidence.sourceID }),
              clip.summaryReady, evidence.matches(clip.text) else { return nil }
        self.clip = clip
        quote = evidence.quote
        offset = clip.uniqueOffset(for: quote)
    }
}

extension Clip {
    func uniqueOffset(for quote: String) -> TimeInterval? {
        guard !quote.isEmpty, let range = text.range(of: quote, options: .literal),
              range == text.range(of: quote, options: [.literal, .backwards]),
              !passages().isEmpty else { return nil }
        let start = text.utf8.distance(from: text.startIndex, to: range.lowerBound)
        return cues?.last(where: { $0.utf8Offset <= start })?.start
    }
}
#endif
