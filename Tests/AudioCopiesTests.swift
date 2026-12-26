import AVFoundation
import XCTest
@testable import DayEchoCore

final class AudioCopiesTests: XCTestCase {
    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testRequiresPlayableEndAndExpectedLength() throws {
        let dir = try directory()
        let bad = dir.appending(path: "invalid.m4a")
        try Data("invalid".utf8).write(to: bad)
        XCTAssertFalse(AudioCopies.playable(bad, duration: 1))
        for rate in [16000,24000,44100,48000] {
            let file = dir.appending(path: "test-\(rate).m4a")
            try autoreleasepool {
                let audio = try AVAudioFile(forWriting: file, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000
                ])
                let frames = AVAudioFrameCount(rate)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: frames))
                buffer.frameLength = frames
                let samples = try XCTUnwrap(buffer.floatChannelData?[0])
                samples.update(repeating: 0, count: rate)
                try audio.write(from: buffer)
            }
            XCTAssertTrue(AudioCopies.playable(file, duration: 1), "rate \(rate)")
            XCTAssertFalse(AudioCopies.playable(file, duration: 30))
            XCTAssertFalse(AudioCopies.playable(file, duration: .nan))
            let row = Clip(id: UUID().uuidString, start: .now, duration: 1, origin: "Apple Watch")
            let index = file.deletingPathExtension().appendingPathExtension("json")
            try JSONEncoder().encode(row).write(to: index)
            let dest = dir.appending(path: row.id + ".m4a")
            var archive = Archive(clips: [row])
            try Data("broken".utf8).write(to: dest)
            XCTAssertEqual(try AudioCopies.inspect(index, root: dir, archive: archive)?.copyNeeded, true)
            XCTAssertEqual(try Data(contentsOf: dest), Data("broken".utf8))
            try FileManager.default.removeItem(at: dest)
            archive.remove(row.id)
            XCTAssertEqual(try AudioCopies.inspect(index, root: dir, archive: archive)?.copyNeeded, false)
            XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        }
    }

    func testDeleteOnlyMatchingCopiesAndKeepPendingReceipt() throws {
        let dir = try directory()
        let incoming = dir.appending(path: "Incoming")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let ids = [UUID().uuidString, UUID().uuidString]
        let data = Data([1,2,3])
        for (i,id) in ids.enumerated() {
            try data.write(to: dir.appending(path: id + ".m4a"))
            let row = Clip(id: id, start: .now, duration: 12, origin: "Apple Watch")
            try JSONEncoder().encode(row).write(to: incoming.appending(path: "\(i).json"))
            try data.write(to: incoming.appending(path: "\(i).m4a"))
        }
        try AudioCopies.remove([ids[0]], root: dir, incoming: incoming)
        try AudioCopies.remove([ids[0]], root: dir, incoming: incoming)
        for (i,id) in ids.enumerated() {
            XCTAssertEqual(FileManager.default.fileExists(atPath: dir.appending(path: id + ".m4a").path), i == 1)
            XCTAssertEqual(FileManager.default.fileExists(atPath: incoming.appending(path: "\(i).m4a").path), i == 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: incoming.appending(path: "\(i).json").path))
        }
        XCTAssertThrowsError(try AudioCopies.removeIfPresent(incoming))
        XCTAssertTrue(FileManager.default.fileExists(atPath: incoming.path))
    }
}
