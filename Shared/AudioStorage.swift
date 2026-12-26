#if !os(watchOS)
import Foundation

/// A read-only inventory of audio attached to this iPhone's timeline.
struct AudioStorage {
    enum Group { case available, protected, pending }
    enum Age: Int, CaseIterable {
        case month = 30, week = 7, quarter = 90, all = 0
        func cutoff(now: Date) -> Date {
            guard self != .all else { return now }
            let calendar = Calendar.current
            return calendar.date(byAdding: .day, value: -rawValue,
                                 to: calendar.startOfDay(for: now)) ?? .distantPast
        }
    }
    enum Failure: LocalizedError {
        case changed, incomplete
        var errorDescription: String? {
            switch self {
            case .changed: "录音或选择已变化，请重新核对。"
            case .incomplete: "已保留文字，部分音频文件尚未清除。重新打开拾声时会再试。"
            }
        }
    }

    struct File: Identifiable {
        let clip: Clip
        let bytes: Int64
        private let number: UInt64
        private let modified: Date
        var id: String { clip.id }
        let group: Group
        private static func group(for clip: Clip) -> Group {
            if !clip.ready || clip.problem != nil || clip.pendingNetwork == true { return .pending }
            // Preserve even old playback positions we can no longer resolve.
            if clip.favorite == true || clip.marks?.isEmpty == false || clip.resumeSeconds != nil { return .protected }
            return .available
        }

        init?(_ clip: Clip, root: URL) {
            guard clip.hasAudio, UUID(uuidString: clip.id)?.uuidString == clip.id else { return nil }
            let path = root.appending(path: clip.id + ".m4a").path
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let bytes = (attributes[.size] as? NSNumber)?.int64Value, bytes > 0,
                  let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.clip = clip
            self.group = Self.group(for: clip)
            self.number = number
            self.modified = modified
            self.bytes = bytes
        }

        func unchanged(at root: URL) -> Bool {
            guard let now = File(clip, root: root) else { return false }
            return number == now.number && bytes == now.bytes && modified == now.modified
        }
    }

    struct Review {
        let files: [File]
        var ids: Set<String> { Set(files.map(\.id)) }
        var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

        fileprivate init(_ files: [File]) {
            self.files = files
        }

        func verify(at root: URL) throws {
            for file in files {
                try Task.checkCancellation()
                guard file.unchanged(at: root) else { throw Failure.changed }
            }
        }

        /// Build a single new archive or reject the entire selection. Do not touch disk here.
        func applying(to archive: Archive) throws -> Archive {
            let selected = ids
            guard !selected.isEmpty, selected.count == files.count,
                  selected.isDisjoint(with: archive.deleted) else { throw Failure.changed }
            var expected = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.clip) })
            var next = archive
            for i in next.clips.indices where selected.contains(next.clips[i].id) {
                guard expected.removeValue(forKey: next.clips[i].id) == next.clips[i] else { throw Failure.changed }
                next.clips[i].discardAudio()
            }
            guard expected.isEmpty else { throw Failure.changed }
            return next
        }
    }

    private(set) var files = [File]()
    private(set) var missing = 0
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    init(_ archive: Archive, root: URL) throws {
        var seen = Set<String>()
        for row in archive.clips where row.hasAudio {
            try Task.checkCancellation()
            guard seen.insert(row.id).inserted, !archive.deleted.contains(row.id) else { throw Failure.changed }
            if let file = File(row, root: root) { files.append(file) } else { missing += 1 }
        }
        files.sort {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.clip.start != $1.clip.start { return $0.clip.start < $1.clip.start }
            return $0.id < $1.id
        }
    }

    func available(_ age: Age, now: Date) -> [File] {
        let before = age.cutoff(now: now)
        return files.filter { $0.clip.start < before && $0.group == .available }
    }

    func review(_ chosen: Set<String>, age: Age, now: Date) throws -> Review {
        let selected = available(age, now: now).filter { chosen.contains($0.id) }
        guard !chosen.isEmpty, selected.count == chosen.count else { throw Failure.changed }
        return Review(selected)
    }
}

extension Clip {
    mutating func discardAudio() {
        hasAudio = false
        if restored == .awaitingWatchAudio { restored = .text }
        resumeSeconds = nil
        marks = nil
        previousClipID = nil
        cues = nil
        cloudAllowed = nil
        pendingNetwork = nil
    }
}
#endif
