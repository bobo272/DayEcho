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
            guard case let .ready(replacement)? = try AudioCopies.inspect(index, root: dir, archive: archive) else {
                return XCTFail("Missing eligible receipt")
            }
            XCTAssertEqual(replacement.copyNeeded, true)
            XCTAssertEqual(try Data(contentsOf: dest), Data("broken".utf8))
            try FileManager.default.removeItem(at: dest)
            archive.remove(row.id)
            guard case let .ready(removed)? = try AudioCopies.inspect(index, root: dir, archive: archive) else {
                return XCTFail("Missing eligible receipt")
            }
            XCTAssertEqual(removed.copyNeeded, false)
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

extension AudioCopiesTests {
    private func stage(in directory: URL, id: String = UUID().uuidString, audio: Bool = true) throws -> URL {
        let base = directory.appending(path: UUID().uuidString)
        let row = Clip(id: id, start: .now, duration: 20, origin: "Apple Watch")
        let staged = StagedRecording(row, consent: nil)
        try JSONEncoder().encode(staged).write(to: base.appendingPathExtension("pending"))
        if audio { try Data([1, 2, 3]).write(to: base.appendingPathExtension("m4a")) }
        return base
    }

    func testInconsistentFileIDsRemainUnacknowledged() throws {
        let dir = try directory()
        let id = "12345678-90ab-cdef-1234-567890abcdef"
        let base = try stage(in: dir, id: id)
        let pending = base.appendingPathExtension("pending")
        let audio = base.appendingPathExtension("m4a")
        XCTAssertThrowsError(try AudioCopies.recoverPending(in: dir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        let index = base.appendingPathExtension("json")
        try JSONEncoder().encode(Clip(id: id, start: .now, duration: 1, origin: "Apple Watch")).write(to: index)
        let archive = Archive(deleted: [id])
        XCTAssertNil(try AudioCopies.inspect(index, root: dir, archive: archive))
        XCTAssertEqual(try Data(contentsOf: audio), Data([1, 2, 3]))
    }

    func testRestartPublishesOnlyInterruptedCopiesAndStillChecksAudio() throws {
        let dir = try directory()
        let base = try stage(in: dir)
        _ = try stage(in: dir, audio: false)
        let unrelated = dir.appending(path: "other.pending")
        try Data("other".utf8).write(to: unrelated)
        try AudioCopies.recoverPending(in: dir)
        try AudioCopies.recoverPending(in: dir)
        let index = base.appendingPathExtension("json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: index.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 3)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("other".utf8))
        guard case let .incomplete(id)? = try AudioCopies.inspect(index, root: dir, archive: Archive()) else {
            return XCTFail("An interrupted copy must not become eligible for receipt")
        }
        XCTAssertEqual(id, try JSONDecoder().decode(Clip.self, from: Data(contentsOf: index)).id)
    }

    func testRestartKeepsConflictsAndCorruptIndexesButRepairsOtherTransfers() throws {
        let dir = try directory()
        let ok = try stage(in: dir)
        let conflict = try stage(in: dir)
        let bad = try stage(in: dir, id: "bad")
        let index = conflict.appendingPathExtension("json")
        try Data("existing".utf8).write(to: index)
        XCTAssertThrowsError(try AudioCopies.recoverPending(in: dir))
        XCTAssertEqual(try Data(contentsOf: index), Data("existing".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ok.appendingPathExtension("json").path))
        for base in [bad, conflict] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathExtension("pending").path))
            XCTAssertEqual(try Data(contentsOf: base.appendingPathExtension("m4a")), Data([1, 2, 3]))
        }
    }

    func testFailedRemovalDoesNotBlockOtherReviewedFilesOrStagedCopies() throws {
        let root = try directory()
        let fm = FileManager.default
        let incoming = root.appending(path: "Incoming")
        try fm.createDirectory(at: incoming, withIntermediateDirectories: false)
        let one = UUID().uuidString, two = UUID().uuidString
        let invalid = root.appending(path: one + ".m4a")
        let valid = root.appending(path: two + ".m4a")
        try fm.createDirectory(at: invalid, withIntermediateDirectories: false)
        try Data([3]).write(to: valid)
        let staged = try stage(in: incoming, id: two)
        let unrelated = try stage(in: incoming)
        XCTAssertThrowsError(try AudioCopies.remove([one,two], root: root, incoming: incoming))
        XCTAssertTrue(fm.fileExists(atPath: invalid.path))
        XCTAssertFalse(fm.fileExists(atPath: valid.path))
        XCTAssertFalse(fm.fileExists(atPath: staged.appendingPathExtension("m4a").path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.appendingPathExtension("m4a").path))
    }

    func testDeletionIncludesAnUnpublishedCopy() throws {
        let dir = try directory()
        let incoming = dir.appending(path: "Incoming")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: false)
        let id = UUID().uuidString
        let removed = try stage(in: incoming, id: id)
        let other = try stage(in: incoming)
        try AudioCopies.remove([id], root: dir, incoming: incoming)
        try AudioCopies.recoverPending(in: incoming)
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.appendingPathExtension("m4a").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.appendingPathExtension("json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathExtension("m4a").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathExtension("json").path))
    }
}

extension AudioCopiesTests {
    func testTransferBatchesBoundFileCountAndTotalAudioBytes() throws {
        let dir = try directory()
        let limit = 8 * 1024 * 1024
        var sizes: [String: Int] = [:]
        try Data().write(to: dir.appending(path: "ignore.pending"))
        for number in 0..<230 {
            let size = [limit / 2, limit / 2 + 1, limit + 1, 25_000_000, limit, -1]
            let bytes = number < size.count ? size[number] : 256
            let base = dir.appending(path: "\(number)")
            let index = base.appendingPathExtension("json")
            try Data().write(to: index)
            sizes[index.lastPathComponent] = bytes
            if bytes < 0 { continue }
            let audio = base.appendingPathExtension("m4a")
            try Data().write(to: audio)
            let file = try FileHandle(forWritingTo: audio)
            try file.truncate(atOffset: UInt64(bytes))
            try file.close()
        }
        let batches = try AudioCopies.batches(in: dir)
        XCTAssertEqual(batches.flatMap { $0.map(\.lastPathComponent) }.sorted(), sizes.keys.sorted())
        XCTAssertTrue(batches.contains { $0.count == 32 })
        for batch in batches {
            XCTAssertTrue((1...32).contains(batch.count))
            guard batch.count > 1 else { continue }
            let group = try batch.map { try XCTUnwrap(sizes[$0.lastPathComponent]) }
            XCTAssertTrue(group.allSatisfy { $0 >= 0 })
            XCTAssertLessThanOrEqual(group.reduce(0, +), limit)
        }
        XCTAssertThrowsError(try AudioCopies.batches(in: dir.appending(path: "absent")))
    }

    func testIndexedAndLinearInspectionAgreeOnKnownMissingAndDeletedIDs() throws {
        let dir = try directory()
        var journal = Archive()
        var indexes = [URL]()
        for i in 0..<1_080 {
            var row = Clip(id: UUID().uuidString, start: .now, duration: 12, origin: "Apple Watch")
            row.hasAudio = false
            if i < 1_050 { journal.clips.append(row) }
            else if i < 1_070 { journal.deleted.insert(row.id) }
            if i < 1_040 { continue }
            let index = dir.appending(path: "\(i).json")
            try JSONEncoder().encode(StagedRecording(row, consent: nil)).write(to: index)
            indexes.append(index)
        }
        indexes.append(dir.appending(path: "missing.json"))
        for enabled in [false, true] {
            let results = AudioCopies.inspect(indexes, root: dir, archive: journal, indexed: enabled)
            XCTAssertEqual(results.count, indexes.count)
            for (offset, value) in results.enumerated() {
                switch value {
                case .ready(let file):
                    XCTAssertLessThan(offset, 30)
                    XCTAssertEqual(file.priorPosition, offset < 10 ? 1_040 + offset : nil)
                    XCTAssertFalse(file.copyNeeded)
                case .incomplete:
                    XCTAssertTrue((30..<40).contains(offset))
                case nil:
                    XCTAssertEqual(offset, 40)
                }
            }
        }
    }
}
