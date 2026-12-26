#if !os(watchOS)
import Foundation

/// Give Files a copy of one reviewed audio file, never the timeline or transcript.
struct RecordingExport: Sendable {
    enum Failure: LocalizedError {
        case missing, changed
        var errorDescription: String? {
            switch self {
            case .missing: "这段录音不在本机，或文件无法播放。"
            case .changed: "录音已改变，请重新打开这条记录。"
            }
        }
    }

    private let root: URL
    private let file: AudioStorage.File
    var name: String { "拾声-" + Clock.format(file.clip.start, "yyyyMMdd-HHmmss") }

    init(_ clip: Clip, root: URL) throws {
        guard let file = AudioStorage.File(clip, root: root) else { throw Failure.missing }
        self.root = root
        self.file = file
        _ = try verifiedURL()
    }

    func document() throws -> FileWrapper {
        // Map the immutable file without decoding a whole class into RAM.
        let data = try Data(contentsOf: verifiedURL(), options: .alwaysMapped)
        guard data.count == file.bytes, file.unchanged(at: root) else { throw Failure.changed }
        return FileWrapper(regularFileWithContents: data)
    }

    private func verifiedURL() throws -> URL {
        try Task.checkCancellation()
        let url = root.appending(path: file.id + ".m4a")
        guard file.unchanged(at: root) else { throw Failure.changed }
        guard AudioCopies.playable(url, duration: file.clip.duration) else { throw Failure.missing }
        return url
    }
}
#endif
