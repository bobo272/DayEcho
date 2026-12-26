import AVFoundation
import XCTest
@testable import DayEchoCore

final class AudioConversionTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func pcm(_ name: String, rate: Int = 16_000, channels: Int = 1) throws -> URL {
        let url = dir.appending(path: "staging-" + name.lowercased())
        try autoreleasepool {
            let audio = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                       frameCapacity: AVAudioFrameCount(rate * 3)))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<channels {
                let data = try XCTUnwrap(buffer.floatChannelData?[channel])
                for i in 0..<Int(buffer.frameLength) { data[i] = 0.3 * sin(Float(i) * 0.05) }
            }
            try audio.write(from: buffer)
        }
        let result = dir.appending(path: name)
        try FileManager.default.moveItem(at: url, to: result)
        return result
    }

    func testLocalConversionPreservesAudioAndSource() throws {
        for (name, rate, channels) in [("note.WAV", 8000, 1), ("class.caf", 48000, 2), ("a.wav", 44100, 2)] {
            let source = try pcm(name, rate: rate, channels: channels)
            let original = try Data(contentsOf: source)
            let picked = try AudioImport.inspect(source)
            XCTAssertFalse(picked.supportsCloud)
            let dest = dir.appending(path: name + ".m4a")
            try picked.copy(to: dest)
            XCTAssertEqual(try Data(contentsOf: source), original)
            let converted = try AudioImport.inspect(dest)
            XCTAssertTrue(converted.isAAC)
            XCTAssertEqual(converted.duration, 3, accuracy: 0.05)
            let output = try AVAudioFile(forReading: dest)
            XCTAssertEqual(output.processingFormat.channelCount, AVAudioChannelCount(channels))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 4096))
            try output.read(into: buffer)
            for channel in 0..<channels {
                let data = try XCTUnwrap(buffer.floatChannelData?[channel])
                XCTAssertTrue((0..<Int(buffer.frameLength)).contains { abs(data[$0]) > 0.1 })
            }
            let kept = try Data(contentsOf: dest)
            XCTAssertThrowsError(try picked.copy(to: dest))
            XCTAssertEqual(try Data(contentsOf: dest), kept)
        }
    }

    func testCancelOrChangeDuringEncodingDoesNotPublishPartialAudio() throws {
        let source = try pcm("input.wav", rate: 48000)
        let picked = try AudioImport.inspect(source)
        let dest = dir.appending(path: "out.m4a")
        var steps = 0
        XCTAssertThrowsError(try picked.copy(to: dest) {
            steps += 1
            if steps == 4 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        let later = try XCTUnwrap(picked.modified).addingTimeInterval(3600)
        steps = 0
        XCTAssertThrowsError(try picked.copy(to: dest) {
            steps += 1
            if steps == 3 {
                try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: source.path)
            }
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["input.wav"])
    }

    func testMismatchedExtensionAndUnsupportedInputDoNotReachTimeline() throws {
        let wav = try pcm("voice.wav")
        for name in ["not-m4a.m4a", "not-mp3.mp3", "file.caf", "file.bin"] {
            let renamed = dir.appending(path: name)
            try FileManager.default.copyItem(at: wav, to: renamed)
            XCTAssertThrowsError(try AudioImport.inspect(renamed), name)
        }
        let studio = try pcm("studio.wav", rate: 96000)
        XCTAssertThrowsError(try AudioImport.inspect(studio))
        let broken = dir.appending(path: "incomplete.wav")
        try Data([11,22,33]).write(to: broken)
        XCTAssertThrowsError(try AudioImport.inspect(broken))
    }

    func testPickerTypesAndProgressWhileWriting() throws {
        XCTAssertEqual(Set(AudioImport.Format.fileTypes.compactMap(\.preferredFilenameExtension)), ["m4a","mp3","wav","caf"])
        let wav = try pcm("speech.wav")
        let picked = try AudioImport.inspect(wav)
        let output = dir.appending(path: "speech.m4a")
        var values = [Double]()
        try picked.copy(to: output, report: { values.append($0) })
        XCTAssertEqual(values.last, 1)
        XCTAssertGreaterThan(values.count, 1)
        XCTAssertLessThanOrEqual(values.count, 100)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(Set(values).count, values.count)
        XCTAssertThrowsError(try AudioImport.uploadData(wav, duration: 3))
        XCTAssertThrowsError(try AudioImport.uploadData(output, duration: 45))
        XCTAssertEqual(try AudioImport.uploadData(output, duration: 3), try Data(contentsOf: output))
    }

    func testReplacementWithSameTimeLengthAndFormatIsRejected() throws {
        let source = try pcm("source.wav")
        let original = try AudioImport.inspect(source)
        let time = try XCTUnwrap(original.modified)
        try Data(contentsOf: source).write(to: source, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: source.path)
        XCTAssertNotEqual(try AudioImport.inspect(source), original)
        let destination = dir.appending(path: "new.m4a")
        XCTAssertThrowsError(try original.copy(to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
