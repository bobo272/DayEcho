#if !os(watchOS)
import AVFoundation
import Foundation

/// Metadata only. Selecting a file never copies it or starts transcription.
struct AudioImport: Equatable, Sendable {
    enum Failure: LocalizedError {
        case notAudio, mismatch, unsupportedFormat, changed, cloudUnavailable, noCopy, ineligible
        var errorDescription: String? {
            switch self {
            case .notAudio: return "请选择一份完整、可播放的 M4A、MP3、WAV 或 CAF 录音。"
            case .mismatch: return "无法识别录音格式。请检查文件是否完整、扩展名是否和实际格式一致。"
            case .unsupportedFormat: return "转换录音需要单声道或双声道，采样率为 8 至 48 kHz 之间的常用规格。"
            case .changed: return "原文件已经更改，请重新选择。"
            case .cloudUnavailable: return "转写权限或文件条件改变，请选择本机转写或重新确认。"
            case .ineligible: return "云端转写仅支持 15 分钟、24 MB 以内的 AAC 编码 M4A 录音，请改用本机转写。"
            case .noCopy: return "未能保存录音，请检查原文件和 iPhone 储存空间。"
            }
        }
    }

    let source: URL
    let format: Format
    private let fileNumber: UInt64?
    var needsConversion: Bool { format != .m4a }
    let bytes: Int
    let duration: Double
    let modified: Date?
    let isAAC: Bool
    var supportsCloud: Bool { !needsConversion && isAAC && Clip.fitsUpload(duration: duration, bytes: bytes) }

    static func inspect(_ url: URL) throws -> AudioImport {
        guard url.isFileURL, let format = Format(rawValue: url.pathExtension.lowercased()) else { throw Failure.notAudio }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        var current = url
        current.removeAllCachedResourceValues()
        let values = try current.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                          .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize, bytes > 0 else { throw Failure.notAudio }
        guard format.matches(url) else { throw Failure.mismatch }
        guard let audio = try? AVAudioFile(forReading: url) else { throw Failure.notAudio }
        try format.validate(audio.processingFormat)
        let number = try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard AudioCopies.playable(url, duration: duration) else { throw Failure.notAudio }
        return AudioImport(source: url, format: format, fileNumber: number?.uint64Value, bytes: bytes,
                           duration: duration, modified: values.contentModificationDate,
                           isAAC: audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
    }

    /// Older installations accepted files based on the extension alone.
    /// Recheck the actual container and size before any network submission.
    static func uploadData(_ url: URL, duration: Double) throws -> Data {
        try Task.checkCancellation()
        let item = try inspect(url)
        guard item.supportsCloud, Clip.fitsUpload(duration: duration, bytes: item.bytes),
              abs(item.duration - duration) <= max(0.25, duration * 0.001) else { throw Failure.ineligible }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: item.bytes + 1), data.count == item.bytes,
              try inspect(url) == item else { throw Failure.changed }
        return data
    }

    /// Publish after the whole file is validated. Memory stays bounded for long classes.
    func copy(to destination: URL, check: () throws -> Void = { try Task.checkCancellation() }) throws {
        try copy(to: destination, report: { _ in }, check: check)
    }

    func copy(to destination: URL, report: (Double) -> Void,
              check: () throws -> Void = { try Task.checkCancellation() }) throws {
        let manager = FileManager.default
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        try check()
        guard try Self.inspect(source) == self else { throw Failure.changed }
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: folder) }
        let temp = folder.appending(path: "audio.m4a")
        var last = 0
        func progress(_ fraction: Double) {
            let percent = min(99, Int(fraction * 100))
            if percent > last { last = percent; report(Double(percent) / 100) }
        }
        if needsConversion {
            #if os(iOS)
            try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                      ofItemAtPath: folder.path)
            #endif
            try convert(to: temp, report: progress, check: check)
        } else {
            try copyOriginal(to: temp, report: progress, check: check)
        }
        try check()
        let copied = try Self.inspect(temp)
        let intact = needsConversion ? copied.isAAC && abs(copied.duration - duration) <= 0.25 :
            copied.bytes == bytes && copied.duration == duration && copied.isAAC == isAAC
        guard intact, try Self.inspect(source) == self else { throw Failure.changed }
        try check()
        try manager.moveItem(at: temp, to: destination)
        report(1)
    }

    private func copyOriginal(to temp: URL, report: (Double) -> Void, check: () throws -> Void) throws {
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
                report(Double(written) / Double(bytes))
            }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        guard written == bytes else { throw Failure.changed }
    }
}
#endif
