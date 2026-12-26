#if !os(watchOS)
import AVFoundation
import Foundation
import UniformTypeIdentifiers

extension AudioImport {
    enum Format: String, CaseIterable {
        case m4a, mp3, wav, caf

        static var fileTypes: [UTType] {
            allCases.compactMap { UTType(filenameExtension: $0.rawValue, conformingTo: .audio) }
        }

        func matches(_ url: URL) -> Bool {
            var handle: AudioFileID?
            guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &handle) == noErr, let handle else { return false }
            defer { AudioFileClose(handle) }
            var type = AudioFileTypeID(0)
            var size = UInt32(MemoryLayout.size(ofValue: type))
            guard AudioFileGetProperty(handle, kAudioFilePropertyFileFormat, &size, &type) == noErr else { return false }
            switch self {
            case .m4a: return type == kAudioFileM4AType
            case .mp3: return type == kAudioFileMP3Type
            case .wav: return type == kAudioFileWAVEType
            case .caf: return type == kAudioFileCAFType
            }
        }

        func validate(_ audio: AVAudioFormat) throws {
            guard self != .m4a else { return }
            let rates: [Double] = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]
            guard (1...2).contains(audio.channelCount), rates.contains(audio.sampleRate) else {
                throw Failure.unsupportedFormat
            }
        }
    }

    /// Write to the private staging area. Finalize the AAC header before re-opening the file.
    func convert(to target: URL, report: (Double) -> Void, check: () throws -> Void) throws {
        try autoreleasepool {
            let input = try AVAudioFile(forReading: source)
            let pcm = input.processingFormat
            try format.validate(pcm)
            let count = input.length
            let channels = Int(pcm.channelCount)
            guard count > 0, Double(count) / pcm.sampleRate == duration,
                  let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 8192) else { throw Failure.changed }
            let output = try AVAudioFile(forWriting: target, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.sampleRate,
                AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: min(64000, Int(pcm.sampleRate) * 3) * channels
            ])
            var frames: AVAudioFramePosition = 0
            while frames < count {
                try check()
                let chunk = min(AVAudioFramePosition(buffer.frameCapacity), count - frames)
                try input.read(into: buffer, frameCount: AVAudioFrameCount(chunk))
                guard buffer.frameLength > 0 else { throw Failure.notAudio }
                try output.write(from: buffer)
                frames += AVAudioFramePosition(buffer.frameLength)
                report(Double(frames) / Double(count))
            }
        }
    }
}
#endif
