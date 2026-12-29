import SwiftUI

struct PlanSourceLink: View {
    let plan: Digest.Plan
    let day: String
    @Binding var selection: PlanSource?
    @EnvironmentObject private var book: JournalStore
    @State private var resolved: (source: PlanSource, warning: String?)?
    @State private var loaded: Request?
    private struct Request: Equatable {
        let day: String
        let plan: Digest.Plan
        let revision: UInt
    }

    var body: some View {
        let request = Request(day: day, plan: plan, revision: book.archiveRevision)
        VStack(alignment: .leading, spacing: 0) {
            if !book.demo, book.ready, request == loaded, let (source, warning) = resolved {
                Button { selection = source } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        if let place = plan.evidence?.quotedLocation {
                            Label(place, systemImage: "mappin").font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary).multilineTextAlignment(.leading)
                        }
                        Text("“\(source.quote)”").font(.subheadline).foregroundStyle(.primary)
                            .multilineTextAlignment(.leading).lineLimit(3)
                        Label(stamp(source), systemImage: source.offset == nil ? "text.quote" : "headphones")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.ink)
                    }
                    .padding(.leading, 11)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Palette.ink.opacity(0.45)).frame(width: 3)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("planSource")
                if let warning {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("时间待核对").fontWeight(.medium)
                            Text(warning).foregroundStyle(Palette.detail)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .accessibilityIdentifier("planTimeWarning")
                }
            }
        }
        .task(id: request) {
            guard !book.demo, book.ready, plan.evidence != nil else { return }
            let archive = book.archive
            let result = await Task.detached(priority: .userInitiated) {
                PlanSource(request.plan, day: request.day, in: archive).map { source in
                    (source: source, warning: PlanTimeReview.warning(for: request.plan, recordedOn: request.day))
                }
            }.value
            guard !Task.isCancelled, request.revision == book.archiveRevision else { return }
            resolved = result
            loaded = request
        }
    }

    private func stamp(_ source: PlanSource) -> String {
        if let offset = source.offset {
            return "回听这一段 · " + Clock.format(source.clip.start.addingTimeInterval(offset), "M月d日 HH:mm:ss")
        }
        return "查看原文 · " + Clock.format(source.clip.start, "M月d日 HH:mm")
    }
}
