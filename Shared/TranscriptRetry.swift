#if !os(watchOS)
import Foundation

extension Clip {
    var failedTranscript: Bool { hasAudio && problem != nil && duration.isFinite && duration > 0 && !ready }
    var awaitingMac: Bool { pendingNetwork == true && canUpload(enabled: true) && awaitingTranscript }
}

/// A review freezes the visible set, including each clip's routing options. New arrivals stay out.
struct TranscriptRetry: Identifiable {
    struct Item: Identifiable, Equatable {
        let id, origin, day: String
        let start: Date
        let duration: TimeInterval
        let problem: String?
        let online: Bool
        let waiting: Bool

        init?(_ row: Clip) {
            guard row.hasAudio, !row.ready, row.duration.isFinite, row.duration > 0 else { return nil }
            id = row.id
            origin = row.origin
            day = row.day
            start = row.start
            duration = row.duration
            problem = row.problem
            online = row.canRetryOnline
            waiting = row.awaitingMac
        }
    }

    struct Day: Identifiable {
        let id: String
        let rows: [Item]
    }

    enum Failure: LocalizedError {
        case changed, busy, approval
        var errorDescription: String? {
            switch self {
            case .changed: "录音状态已变化，请关闭后重新选择。"
            case .busy: "所选录音正在转写，请等待完成或取消选中这一段。"
            case .approval: "录音上传设置已变化，请重新确认或使用 iPhone 转写。"
            }
        }
    }

    let id = UUID()
    let items: [Item]
    let days: [Day]
    let approval: UUID?

    init?(_ rows: [Clip], approval: UUID?) {
        let items = rows.compactMap(Item.init)
        guard !items.isEmpty, items.count == rows.count, Set(items.map(\.id)).count == items.count else { return nil }
        self.items = items
        self.approval = approval
        let sections = Dictionary(grouping: items, by: \.day)
        days = sections.keys.sorted(by: >).map { day in
            Day(id: day, rows: sections[day, default: []].sorted { $0.start < $1.start })
        }
    }

    /// Cross-date batches start unselected. A single day's review follows the visible filter.
    var initial: Set<String> { days.count == 1 ? Set(items.map(\.id)) : [] }

    func onlineItems(in ids: Set<String>) -> [Item] {
        guard approval != nil else { return [] }
        return items.filter { ids.contains($0.id) && $0.online }
    }

    func apply(to archive: inout Archive, selected: Set<String>, useCloud: Bool,
               approval current: UUID?, activeID: String?) throws {
        if let activeID, selected.contains(activeID) { throw Failure.busy }
        if useCloud {
            guard let approval, approval == current, !onlineItems(in: selected).isEmpty else { throw Failure.approval }
        }
        let reviewed = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let indexes = archive.clips.indices.filter { selected.contains(archive.clips[$0].id) }
        guard !selected.isEmpty, indexes.count == selected.count else { throw Failure.changed }
        for index in indexes {
            let clip = archive.clips[index]
            guard let item = reviewed[clip.id], item == Item(clip) else { throw Failure.changed }
        }
        for index in indexes {
            archive.clips[index].problem = nil
            archive.clips[index].pendingNetwork = nil
            archive.clips[index].cloudAllowed = useCloud && archive.clips[index].canRetryOnline
        }
    }
}
#endif
