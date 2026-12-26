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
        let row: Clip
        let copyNeeded: Bool
        var part: URL { index.deletingPathExtension().appendingPathExtension("m4a") }
    }

    /// Read-only, off the UI thread. Only the journal may publish or remove a copy.
    static func inspect(_ index: URL, root: URL, archive: Archive) throws -> Candidate? {
        let row = try JSONDecoder().decode(Clip.self, from: Data(contentsOf: index))
        guard UUID(uuidString: row.id) != nil else { return nil }
        let previous = archive.clips.first { $0.id == row.id }
        let file = root.appending(path: row.id + ".m4a")
        let duration = previous?.duration ?? row.duration
        let skip = archive.deleted.contains(row.id) || previous?.refusesAudioCopy == true
        let copy = !skip && (previous == nil || !playable(file, duration: duration))
        let result = Candidate(index: index, row: row, copyNeeded: copy)
        guard !copy || playable(result.part, duration: duration) else { return nil }
        return result
    }

    static func removeIfPresent(_ url: URL) throws {
        guard fm.fileExists(atPath: url.path) else { return }
        let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fm.removeItem(at: url)
    }
    static func remove(_ ids: Set<String>, root: URL, incoming: URL) throws {
        guard !ids.isEmpty else { return }
        for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where url.pathExtension == "m4a" {
            let id = url.deletingPathExtension().lastPathComponent
            if UUID(uuidString: id) != nil, ids.contains(id) { try removeIfPresent(url) }
        }
        // An index may still be needed to acknowledge the receipt after reconnection.
        for index in try fm.contentsOfDirectory(at: incoming, includingPropertiesForKeys: nil)
            where index.pathExtension == "json" {
            guard let row = try? JSONDecoder().decode(Clip.self, from: Data(contentsOf: index)),
                  ids.contains(row.id) else { continue }
            try removeIfPresent(index.deletingPathExtension().appendingPathExtension("m4a"))
        }
    }
}
#endif
