#if !os(watchOS)
import AVFoundation
import Foundation

enum AudioCopies {
    private static let fm = FileManager.default
    static func playable(_ file: URL, duration: TimeInterval) -> Bool {
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return false }
        let actual = Double(audio.length) / audio.processingFormat.sampleRate
        // Allow encoder padding but do not acknowledge a truncated transfer.
        guard duration.isFinite, duration > 0, actual.isFinite,
              abs(actual - duration) <= max(0.25, duration * 0.001),
              let packet = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1024) else { return false }
        // A header alone may report a valid duration. Check the end of the transfer.
        audio.framePosition = max(0, audio.length - 1024)
        do {
            try audio.read(into: packet)
            return packet.frameLength > 0
        } catch { return false }
    }
    struct Candidate {
        let index: URL
        let record: StagedRecording
        var row: Clip { record.row }
        let copyNeeded: Bool
        let priorPosition: Int?
        var part: URL { index.deletingPathExtension().appendingPathExtension("m4a") }
    }

    enum Inspection {
        case ready(Candidate)
        case incomplete(String)
    }

    /// Bound the synchronous copy work between UI yields. A single large or
    /// unreadable file gets its own batch. A size hint never decides admission.
    static func batches(in directory: URL) throws -> [[URL]] {
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let limit = 8 * 1_024 * 1_024
        var batches: [[URL]] = []
        var pending: [URL] = []
        var remaining = limit
        for index in files where index.pathExtension == "json" {
            let part = index.deletingPathExtension().appendingPathExtension("m4a")
            let size = (try? part.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? limit
            if !pending.isEmpty && (pending.count == 32 || size > remaining || remaining <= 0) {
                batches.append(pending)
                pending = []
                remaining = limit
            }
            pending.append(index)
            remaining -= size
        }
        if !pending.isEmpty { batches.append(pending) }
        return batches
    }

    /// A temporary lookup avoids walking a large journal for every file.
    static func inspect(_ indexes: [URL], root: URL, archive: Archive, indexed: Bool) -> [Inspection?] {
        var positions: [String: Int]?
        if indexed, indexes.count >= 8, archive.clips.count <= 100_000 {
            var table = [String: Int](minimumCapacity: archive.clips.count)
            for position in archive.clips.indices { table[archive.clips[position].id] = position }
            positions = table
        }
        return indexes.map { index in
            try? inspect(index, root: root, archive: archive, positions: positions)
        }
    }

    /// Read-only, off the UI thread. Only the journal may publish or remove a copy.
    // With Swift 6.4 -O, keep the decoded row alive while returning its ID
    // from an incomplete transfer, including when inspecting batches.
    @inline(never)
    static func inspect(_ index: URL, root: URL, archive: Archive, positions: [String: Int]? = nil) throws -> Inspection? {
        let record = try JSONDecoder().decode(StagedRecording.self, from: Data(contentsOf: index))
        let row = record.row
        defer { withExtendedLifetime(record) {} }
        guard JournalIndex.validID(row.id) else { return nil }
        let position: Int?
        if let positions { position = positions[row.id] }
        else { position = archive.clips.firstIndex { $0.id == row.id } }
        let previous = position.map { archive.clips[$0] }
        let file = root.appending(path: row.id + ".m4a")
        let duration = previous?.duration ?? row.duration
        let skip = archive.deleted.contains(row.id) || previous?.refusesAudioCopy == true
        let copy = !skip && (previous == nil || !playable(file, duration: duration))
        let result = Candidate(index: index, record: record, copyNeeded: copy, priorPosition: position)
        guard !copy || playable(result.part, duration: duration) else { return .incomplete(row.id) }
        return .ready(result)
    }

    /// Called only at startup, before WatchConnectivity can begin a new copy.
    static func recoverPending(in incoming: URL) throws {
        var failure: Error?
        for pending in try fm.contentsOfDirectory(at: incoming, includingPropertiesForKeys: nil)
            where pending.pathExtension == "pending" {
            let base = pending.deletingPathExtension()
            guard UUID(uuidString: base.lastPathComponent) != nil else { continue }
            do {
                try requireFile(pending)
                let row = try JSONDecoder().decode(Clip.self, from: Data(contentsOf: pending))
                guard JournalIndex.validID(row.id) else { throw CocoaError(.fileReadCorruptFile) }
                let audio = base.appendingPathExtension("m4a")
                guard fm.fileExists(atPath: audio.path) else {
                    // No audio was committed, so leave it to the Watch to retry without an ACK.
                    try removeIfPresent(pending)
                    continue
                }
                try requireFile(audio)
                try fm.moveItem(at: pending, to: base.appendingPathExtension("json"))
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private static func requireFile(_ url: URL) throws {
        let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    static func removeIfPresent(_ url: URL) throws {
        guard fm.fileExists(atPath: url.path) else { return }
        try requireFile(url)
        try fm.removeItem(at: url)
    }
    static func remove(_ ids: Set<String>, root: URL, incoming: URL) throws {
        guard !ids.isEmpty else { return }
        // Archive removal is already committed. A damaged file must not strand
        // unrelated copies here or in staging on every subsequent launch.
        var failure: Error?
        func removeCopy(_ url: URL) {
            do { try removeIfPresent(url) } catch { failure = error }
        }
        for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where url.pathExtension == "m4a" {
            let id = url.deletingPathExtension().lastPathComponent
            if UUID(uuidString: id) != nil, ids.contains(id) { removeCopy(url) }
        }
        // An index may still be needed to acknowledge the receipt after reconnection.
        for index in try fm.contentsOfDirectory(at: incoming, includingPropertiesForKeys: nil)
            where index.pathExtension == "json" || index.pathExtension == "pending" {
            guard let row = try? JSONDecoder().decode(Clip.self, from: Data(contentsOf: index)),
                  ids.contains(row.id) else { continue }
            removeCopy(index.deletingPathExtension().appendingPathExtension("m4a"))
        }
        if let failure { throw failure }
    }
}
#endif
