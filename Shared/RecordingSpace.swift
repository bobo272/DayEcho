import Foundation

/// Local-only stops leave room to close the current AAC segment. Never delete unacknowledged audio.
enum RecordingSpace {
    static let startReserve: Int64 = 24_000_000
    static let stopReserve: Int64 = 16_000_000

    static func insufficient(_ bytes: Int64?, recording: Bool) -> Bool {
        guard let bytes, bytes >= 0 else { return false }
        return bytes < (recording ? stopReserve : startReserve)
    }

    #if os(watchOS)
    static func shouldPause(at directory: URL, recording: Bool) async -> Bool {
        await Task.detached(priority: .utility) {
            // Preserve 64-bit capacity on arm64_32. Treat an unavailable estimate as unknown.
            let values = try? FileManager.default.attributesOfFileSystem(forPath: directory.path)
            let free = (values?[.systemFreeSize] as? NSNumber)?.int64Value
            return insufficient(free, recording: recording)
        }.value
    }
    #endif
}
