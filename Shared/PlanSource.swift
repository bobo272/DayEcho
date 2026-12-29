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
        guard let range = clip.text.range(of: evidence.quote, options: .literal),
              range == clip.text.range(of: evidence.quote, options: [.literal, .backwards]),
              !clip.passages().isEmpty else {
            offset = nil
            return
        }
        let start = clip.text.utf8.distance(from: clip.text.startIndex, to: range.lowerBound)
        offset = clip.cues?.last(where: { $0.utf8Offset <= start })?.start
    }
}
#endif
