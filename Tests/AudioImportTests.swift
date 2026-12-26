import AVFoundation
import XCTest
@testable import DayEchoCore

final class AudioImportTests: XCTestCase {
    private func recording() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        // AVAudioFile may choose CAF for a new file with an uppercase extension.
        let source = directory.appending(path: "encoded.m4a")
        try autoreleasepool {
            let audio = try AVAudioFile(forWriting: source, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000])
            let frames = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 16000))
            frames.frameLength = 16000
            try XCTUnwrap(frames.floatChannelData?[0]).update(repeating: 0, count: 16000)
            try audio.write(from: frames)
        }
        let uppercase = directory.appending(path: "class.M4A")
        try FileManager.default.moveItem(at: source, to: uppercase)
        return uppercase
    }

    func testPreviewAndCopyDoNotOverwriteOrMoveTheOriginal() throws {
        let file = try recording()
        let picked = try AudioImport.inspect(file)
        XCTAssertTrue(picked.supportsCloud)
        let copy = file.deletingLastPathComponent().appending(path: "copy.m4a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        try picked.copy(to: copy)
        XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: copy))
        try Data("existing".utf8).write(to: copy)
        XCTAssertThrowsError(try picked.copy(to: copy))
        XCTAssertEqual(try Data(contentsOf: copy), Data("existing".utf8))
    }

    func testCancelledCopyAndChangedSourceNeverPublish() throws {
        let file = try recording()
        let picked = try AudioImport.inspect(file)
        let destination = file.deletingLastPathComponent().appending(path: "copy.m4a")
        var checks = 0
        XCTAssertThrowsError(try picked.copy(to: destination) {
            checks += 1
            if checks == 3 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        try Data("unreadable".utf8).write(to: file, options: .atomic)
        XCTAssertThrowsError(try picked.copy(to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testWrongFileTypeAndDirectoriesRejected() throws {
        let file = try recording()
        let folder = file.deletingLastPathComponent()
        let other = folder.appending(path: "recording.txt")
        try FileManager.default.copyItem(at: file, to: other)
        XCTAssertThrowsError(try AudioImport.inspect(other))
        let alias = folder.appending(path: "alias.m4a")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try AudioImport.inspect(alias))
        let directory = folder.appending(path: "folder.m4a")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertThrowsError(try AudioImport.inspect(directory))
    }

    func testMetadataIsRefreshedBeforeAndDuringCopy() throws {
        let file = try recording()
        let target = file.deletingLastPathComponent().appending(path: "result.m4a")
        let picked = try AudioImport.inspect(file)
        let later = try XCTUnwrap(picked.modified).addingTimeInterval(60)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
        XCTAssertNotEqual(try AudioImport.inspect(file).modified, picked.modified)
        XCTAssertThrowsError(try picked.copy(to: target))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let fresh = try AudioImport.inspect(file)
        let another = target.deletingLastPathComponent().appending(path: "another.m4a")
        var checks = 0
        XCTAssertThrowsError(try fresh.copy(to: another) {
            checks += 1
            if checks == 2 {
                try FileManager.default.setAttributes([.modificationDate: later.addingTimeInterval(60)],
                                                      ofItemAtPath: file.path)
            }
        })
        XCTAssertGreaterThanOrEqual(checks, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: another.path))
    }

    func testCloudLimitsAndLocalChoicePersistAcrossRetry() throws {
        XCTAssertTrue(Clip.fitsUpload(duration: 900, bytes: 24_000_000))
        XCTAssertFalse(Clip.fitsUpload(duration: 901, bytes: 512))
        XCTAssertFalse(Clip.fitsUpload(duration: 1, bytes: 24_000_001))
        XCTAssertFalse(Clip.fitsUpload(duration: .nan, bytes: 1))
        XCTAssertFalse(Clip.fitsUpload(duration: 5, bytes: 0))
        var row = Clip(id: "file", start: Date(), duration: 3, origin: "文件导入", cloudAllowed: true, localOnly: true)
        let reload = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(row))
        XCTAssertFalse(reload.canRetryOnline)
        XCTAssertFalse(reload.canUpload(enabled: true))
        row.localOnly = nil
        XCTAssertTrue(row.canUpload(enabled: true))
        row.duration = 901
        XCTAssertFalse(row.canUpload(enabled: true))
    }
}

extension AudioImportTests {
    func testAudioExportRequiresTheSelectedPlayableCopyAndNoTranscriptInName() throws {
        let source = try recording()
        let folder = source.deletingLastPathComponent()
        let date = try XCTUnwrap(Clock.parse("2026-09-07 10:32"))
        var row = Clip(id: UUID().uuidString, start: date, duration: 1, origin: "Apple Watch", text: "私密内容")
        let file = folder.appending(path: row.id + ".m4a")
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
        try FileManager.default.copyItem(at: source, to: file)
        let export = try RecordingExport(row, root: folder)
        XCTAssertEqual(export.name, "拾声-20260907-103200")
        XCTAssertEqual(try export.document().regularFileContents, try Data(contentsOf: source))
        try Data(contentsOf: source).write(to: file, options: .atomic)
        XCTAssertThrowsError(try export.document())
        row.duration = 120
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
        row.duration = 1
        row.hasAudio = false
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
    }

    func testExportRejectsUntrustedNamesLinksAndDamagedRecordings() throws {
        let source = try recording()
        let folder = source.deletingLastPathComponent()
        var row = Clip(id: "class", start: .now, duration: 1, origin: "文件导入")
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
        row.id = UUID().uuidString
        let file = folder.appending(path: row.id + ".m4a")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: source)
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
        try FileManager.default.removeItem(at: file)
        try Data([1,2,3]).write(to: file)
        XCTAssertThrowsError(try RecordingExport(row, root: folder))
        XCTAssertTrue(AudioCopies.playable(source, duration: 1))
    }
}
