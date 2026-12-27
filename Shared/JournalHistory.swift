#if !os(watchOS)
import Foundation

/// Within one store, reuse an unchanged prefix during transcription or Watch intake.
/// Archive writes advance the revision. Only a successful save hands a prefix to its successor.
/// The output is still a single Archive. No new file, migration, or delayed write.
struct JournalHistory {
    private static let minimum = 1_024
    private static let byteLimit = 24 * 1_024 * 1_024
    private static let clipsKey = Data(#""clips":["#.utf8)
    private let bytes: Data
    private let boundary: Int
    private let revision: UInt

    /// Skip the extra buffer before encoding large journals. An unknown size stays on the full path.
    static func allowsReuse(of file: URL, count: Int) -> Bool {
        guard count > minimum else { return false }
        var file = file
        file.removeAllCachedResourceValues()
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return (1...byteLimit).contains(size)
    }

    /// Only for an append-only intake. The index is still saved after every batch.
    static func prepareAppend(_ archive: Archive, revision: UInt, previous: Self?) -> Self? {
        if let previous, previous.revision == revision { return previous }
        guard archive.clips.count > minimum, let bytes = try? JSONEncoder().encode(archive.clips),
              bytes.count <= byteLimit else { return nil }
        return Self(bytes: bytes, boundary: archive.clips.count, revision: revision)
    }

    func appending(_ archive: Archive, after count: Int, revision: UInt) throws -> (data: Data, history: Self)? {
        guard revision == self.revision, boundary <= count, count < archive.clips.count else { return nil }
        var recent = archive
        recent.clips = Array(archive.clips.dropFirst(boundary))
        guard let data = Self.join(bytes, try JSONEncoder().encode(recent)) else { return nil }
        return (data, Self(bytes: bytes, boundary: boundary, revision: revision &+ 1))
    }

    static func encode(_ archive: Archive, updating id: String, revision: UInt,
                       previous: Self?) throws -> (data: Data, history: Self?) {
        let encoder = JSONEncoder()
        func full() throws -> (Data, Self?) { (try encoder.encode(archive), nil) }
        let clips = archive.clips
        guard clips.count > minimum else { return try full() }

        let prefix: Data
        let count: Int
        if let previous, previous.revision == revision, previous.boundary < clips.count,
           clips[previous.boundary...].contains(where: { $0.id == id }) {
            prefix = previous.bytes
            count = previous.boundary
        } else {
            guard let index = clips.firstIndex(where: { $0.id == id }), index >= minimum,
                  clips[(index + 1)...].contains(where: \.awaitingTranscript) else { return try full() }
            count = index
            prefix = try encoder.encode(Array(clips.prefix(count)))
        }

        // Both arrays are newly encoded by Foundation. If its layout changes, use the full encoder.
        var recent = archive
        recent.clips = Array(clips.dropFirst(count))
        let tail = try encoder.encode(recent)
        guard let data = join(prefix, tail) else { return try full() }
        let keep = prefix.count <= byteLimit && recent.clips.contains(where: \.awaitingTranscript)
        return (data, keep ? Self(bytes: prefix, boundary: count, revision: revision &+ 1) : nil)
    }

    static func join(_ prefix: Data, _ tail: Data) -> Data? {
        guard prefix.starts(with: "[{".utf8), prefix.suffix(2).elementsEqual("}]".utf8),
              let range = tail.range(of: clipsKey), range == tail.range(of: clipsKey, options: .backwards),
              range.upperBound < tail.endIndex, tail[range.upperBound] == UInt8(ascii: "{") else { return nil }
        var data = Data(capacity: prefix.count + tail.count)
        data.append(tail[..<range.upperBound])
        data.append(prefix.dropFirst().dropLast())
        data.append(UInt8(ascii: ","))
        data.append(tail[range.upperBound...])
        return data
    }
}
#endif
