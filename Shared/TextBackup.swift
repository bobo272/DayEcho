#if !os(watchOS)
import Foundation

/// Only this allowlist is encoded. The application archive also holds device state,
/// deleted IDs, queue approvals and error messages that must never travel with text.
struct TextBackup: Codable {
    enum Failure: LocalizedError, Equatable {
        case empty, invalid, tooLarge, changed, password, unreadable
        var errorDescription: String? {
            switch self {
            case .empty: return "还没有可备份的手记或转写文字。"
            case .invalid: return "这份文件不是受支持的拾声文字备份，或内容不完整。"
            case .tooLarge: return "这份文字备份超过 32 MB，无法处理。"
            case .changed: return "本机记录已有变化。请重新预览再恢复。"
            case .password: return "请使用至少 10 个字符的密码。"
            case .unreadable: return "无法打开备份。请核对密码，并确认文件完整。"
            }
        }
    }
    struct Record: Codable {
        enum Kind: String, Codable { case note, watch, file }
        let id: String
        let start: Date
        let duration: Double
        let kind: Kind
        let text: String
        let favorite: Bool
        let awaitingAudio: Bool
        let excludedFromSummary: Bool?

        init(_ clip: Clip) {
            id = clip.id
            start = clip.start
            duration = clip.duration
            kind = clip.origin == "手记" ? .note : (clip.origin == "Apple Watch" ? .watch : .file)
            text = clip.text
            favorite = clip.favorite == true
            excludedFromSummary = clip.participates ? nil : true
            awaitingAudio = kind == .watch && !clip.refusesAudioCopy
        }
        var clip: Clip {
            let origin = kind == .note ? "手记" : (kind == .watch ? "Apple Watch" : "文件导入")
            return Clip(id: id, start: start, duration: duration, origin: origin, hasAudio: false, text: text,
                        cloudAllowed: false, favorite: favorite, localOnly: true,
                        restored: awaitingAudio ? .awaitingWatchAudio : .text, excludedFromSummary: excludedFromSummary)
        }
    }
    let created: Date
    let records: [Record]
    let entries: [String: JournalEntry]

    init(_ archive: Archive, now: Date = .now) throws {
        created = now
        records = archive.clips.compactMap { $0.ready && !archive.deleted.contains($0.id) ? Record($0) : nil }
        guard !records.isEmpty else { throw Failure.empty }
        let present = Set(records.map(\.id))
        entries = archive.entries.filter { _, entry in
            !entry.ids.isEmpty && entry.ids.allSatisfy(present.contains)
        }.mapValues { entry in
            // A corrected transcript may no longer contain the old quote. Preserve calendar progress
            // without exporting a copy of superseded text as evidence.
            guard entry.outdated == true else { return entry }
            var copy = entry
            for i in copy.digest.plan.indices { copy.digest.plan[i].evidence = nil }
            return copy
        }
        try validate()
    }

    func validate() throws {
        guard !records.isEmpty, created.validBackupDate else { throw Failure.invalid }
        var unique = Set<UUID>()
        for row in records {
            guard let id = UUID(uuidString: row.id), id.uuidString == row.id, unique.insert(id).inserted,
                  row.start.validBackupDate, row.duration.isFinite, row.duration >= 0,
                  !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !row.awaitingAudio || row.kind == .watch else { throw Failure.invalid }
        }
        let texts = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.text) })
        for (day, entry) in entries {
            let sources = Set(entry.ids), digest = entry.digest
            guard day.utf8.count == 10, let date = Clock.interval(day), entry.generated.validBackupDate,
                  !sources.isEmpty, sources.count == entry.ids.count, sources.allSatisfy({ texts[$0] != nil }),
                  entry.completed.allSatisfy(digest.tasks.indices.contains),
                  entry.scheduled.allSatisfy(digest.plan.indices.contains),
                  digest.notes.allSatisfy({ !$0.sourceIDs.isEmpty && $0.sourceIDs.allSatisfy(sources.contains) }),
                  digest.tasks.allSatisfy({ !$0.sourceIDs.isEmpty && $0.sourceIDs.allSatisfy(sources.contains) })
            else { throw Failure.invalid }
            for plan in digest.plan {
                guard plan.timeRange(from: date, outdated: entry.outdated == true) != nil else { throw Failure.invalid }
                if let evidence = plan.evidence {
                    guard sources.contains(evidence.sourceID), let text = texts[evidence.sourceID],
                          evidence.matches(text) else { throw Failure.invalid }
                }
            }
        }
    }

    struct Preview {
        let created: Date
        let revision: UInt
        let clips: [Clip]
        let entries: [String: JournalEntry]
        let duplicates: Int
        let conflicts: Int
        let skippedJournals: Int
        let cancelledRequests: Int
        let newExclusions: Set<String>
        var empty: Bool { clips.isEmpty && entries.isEmpty && newExclusions.isEmpty }
    }

    /// Never replace edits, resurrect deleted IDs or attach a journal to different text.
    func preview(in archive: Archive, revision: UInt) throws -> Preview {
        try validate()
        let current = Dictionary(archive.clips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var clips = [Clip](), matched = Set<String>(), days = Set<String>()
        var duplicates = 0, conflicts = 0
        var newExclusions = Set<String>()
        for row in records {
            try Task.checkCancellation()
            if archive.deleted.contains(row.id) { conflicts += 1; continue }
            if let old = current[row.id] {
                guard old.text.utf8.elementsEqual(row.text.utf8), old.start == row.start else { conflicts += 1; continue }
                // Do not relax a privacy preference on either copy of the same record.
                if old.participates && row.excludedFromSummary == true {
                    newExclusions.insert(old.id)
                    days.insert(old.day)
                } else { duplicates += 1 }
            } else {
                clips.append(row.clip)
                days.insert(Clock.day(row.start))
            }
            matched.insert(row.id)
        }
        let additions = entries.filter { day, entry in
            archive.entries[day] == nil && entry.ids.allSatisfy(matched.contains)
        }
        let cancelled = days.filter { archive.queuedSummaries?[$0] != nil }.count
        return Preview(created: created, revision: revision, clips: clips, entries: additions,
                       duplicates: duplicates, conflicts: conflicts, skippedJournals: entries.count - additions.count,
                       cancelledRequests: cancelled, newExclusions: newExclusions)
    }
}

private extension Date {
    var validBackupDate: Bool { (-62_135_596_800...253_402_300_799).contains(timeIntervalSince1970) }
}

extension Archive {
    mutating func restore(_ preview: TextBackup.Preview, revision: UInt) throws {
        guard revision == preview.revision else { throw TextBackup.Failure.changed }
        let existing = Set(clips.map(\.id)).union(deleted)
        guard !preview.clips.contains(where: { existing.contains($0.id) }),
              preview.entries.keys.allSatisfy({ entries[$0] == nil }) else { throw TextBackup.Failure.changed }
        if !preview.newExclusions.isEmpty {
            let indexes = clips.indices.filter { preview.newExclusions.contains(clips[$0].id) }
            guard indexes.count == preview.newExclusions.count else { throw TextBackup.Failure.changed }
            for i in indexes {
                clips[i].excludedFromSummary = true
                queuedSummaries?[clips[i].day] = nil
            }
        }
        for row in preview.clips { queuedSummaries?[row.day] = nil }
        if queuedSummaries?.isEmpty == true { queuedSummaries = nil }
        clips += preview.clips
        entries.merge(preview.entries, uniquingKeysWith: { old, _ in old })
    }
}
#endif
