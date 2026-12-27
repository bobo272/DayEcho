#if !os(watchOS)
import Foundation

/// Read the index before starting transfers, pruning a queue or removing audio.
/// A path that exists but can't be read must never produce an empty journal.
enum JournalIndex {
    enum Issue: Error { case unavailable, damaged }

    /// Encode a candidate off the UI thread. Bytes are valid only for this archive revision.
    struct TranscriptSave {
        let archive: Archive
        let data: Data
        private let revision: UInt

        init?(_ result: Clip, original: Clip, in current: Archive, revision: UInt,
              consent: UUID?, now: Date = .now) throws {
            var next = current
            guard next.applyTranscript(result, original: original) else { return nil }
            next.pruneSummaries(consent: consent, now: now)
            self.revision = revision
            archive = next
            data = try JSONEncoder().encode(next)
        }

        func stillCurrent(revision: UInt, consent: UUID?, now: Date = .now) -> Bool {
            guard self.revision == revision else { return false }
            // A queued summary could expire or lose approval during a slow encode.
            guard archive.queuedSummaries != nil else { return true }
            var check = archive
            check.pruneSummaries(consent: consent, now: now)
            return check.queuedSummaries == archive.queuedSummaries
        }
    }

    static func validID(_ id: String) -> Bool {
        UUID(uuidString: id)?.uuidString == id
    }

    static func read(_ file: URL, allowNew: Bool = true) throws -> Archive {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            guard allowNew else { throw Issue.damaged }
            return Archive()
        } catch {
            throw Issue.unavailable
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw Issue.damaged }
        guard let data = try? Data(contentsOf: file) else { throw Issue.unavailable }
        guard let archive = try? JSONDecoder().decode(Archive.self, from: data) else { throw Issue.damaged }

        // These identifiers become filenames. Conflicting IDs could delete a live recording at launch.
        var seen = Set<String>()
        for id in archive.deleted {
            guard validID(id) else { throw Issue.damaged }
        }
        for clip in archive.clips {
            guard validID(clip.id),
                  !archive.deleted.contains(clip.id), seen.insert(clip.id).inserted else { throw Issue.damaged }
        }
        return archive
    }
}
#endif
