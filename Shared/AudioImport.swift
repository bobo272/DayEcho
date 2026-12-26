#if !os(watchOS)
import AVFoundation
import Foundation

/// Metadata only. Selecting a file never copies it or starts transcription.
struct AudioImport: Equatable, Sendable {
    enum Failure: LocalizedError {
        case notAudio, changed, cloudUnavailable, noCopy
        var errorDescription: String? {
            switch self {
            case .notAudio: return "请选择一份完整、可播放的 M4A 录音。"
            case .changed: return "原文件已经更改，请重新选择。"
            case .cloudUnavailable: return "转写权限或文件条件改变，请选择本机转写或重新确认。"
            case .noCopy: return "未能复制录音，请检查原文件和 iPhone 储存空间。"
            }
        }
    }

    let source: URL
    let bytes: Int
    let duration: Double
    let modified: Date?
    let isAAC: Bool
    var supportsCloud: Bool { isAAC && Clip.fitsUpload(duration: duration, bytes: bytes) }

    static func inspect(_ url: URL) throws -> AudioImport {
        guard url.isFileURL, url.pathExtension.lowercased() == "m4a" else { throw Failure.notAudio }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        var current = url
        current.removeAllCachedResourceValues()
        let values = try current.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                          .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize, bytes > 0, let audio = try? AVAudioFile(forReading: url)
        else { throw Failure.notAudio }
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard AudioCopies.playable(url, duration: duration) else { throw Failure.notAudio }
        return AudioImport(source: url, bytes: bytes, duration: duration, modified: values.contentModificationDate,
                           isAAC: audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
    }

    /// Publish after the whole file is validated. Memory stays bounded for long classes.
    func copy(to destination: URL, check: () throws -> Void = { try Task.checkCancellation() }) throws {
        let manager = FileManager.default
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        try check()
        guard try Self.inspect(source) == self else { throw Failure.changed }
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: folder) }
        let temp = folder.appending(path: "audio.m4a")
        var options: Data.WritingOptions = .withoutOverwriting
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try Data().write(to: temp, options: options)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: temp)
        var written = 0
        do {
            while let block = try input.read(upToCount: 1024 * 1024), !block.isEmpty {
                try check()
                written += block.count
                guard written <= bytes else { throw Failure.changed }
                try output.write(contentsOf: block)
            }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try check()
        let copied = try Self.inspect(temp)
        var current = source
        current.removeAllCachedResourceValues()
        guard written == bytes, copied.duration == duration, copied.isAAC == isAAC,
              try current.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified
        else { throw Failure.changed }
        try manager.moveItem(at: temp, to: destination)
    }
}
#endif
