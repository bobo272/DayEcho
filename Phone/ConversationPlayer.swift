import AVFoundation
import Combine

/// Schedules only the requested frames. No timer, temporary file or resume checkpoint.
@MainActor
final class ConversationPlayer: ObservableObject {
    @Published private(set) var active: ConversationExcerpt?
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var files = [AVAudioFile]()

    func stop() {
        guard let playing = node else { return }
        node = nil
        playing.stop()
        engine?.stop()
        engine = nil
        files = []
        active = nil
    }

    func play(_ excerpt: ConversationExcerpt, url: (String) -> URL, output: AVAudioEngine = AVAudioEngine()) throws {
        stop()
        let segments = try excerpt.parts.map { part -> (AVAudioFile, AVAudioFramePosition, AVAudioFrameCount) in
            let file = try AVAudioFile(forReading: url(part.id))
            let rate = file.processingFormat.sampleRate
            guard file.processingFormat.channelCount == 1, rate.isFinite, rate > 0,
                  let start = Int64(exactly: (part.start * rate).rounded(.up)),
                  let end = Int64(exactly: (part.end * rate).rounded(.down)),
                  start >= 0, start < end, end <= file.length,
                  let count = AVAudioFrameCount(exactly: end - start) else { throw CocoaError(.fileReadCorruptFile) }
            return (file, start, count)
        }
        guard let first = segments.first else { throw CocoaError(.fileReadCorruptFile) }
        let player = AVAudioPlayerNode()
        output.attach(player)
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            try output.connectNode(player, to: output.mainMixerNode, format: first.0.processingFormat)
        } else {
            output.connect(player, to: output.mainMixerNode, format: first.0.processingFormat)
        }
        #else
        output.connect(player, to: output.mainMixerNode, format: first.0.processingFormat)
        #endif
        for (i, segment) in segments.enumerated() {
            let last = i == segments.count - 1
            player.scheduleSegment(segment.0, startingFrame: segment.1, frameCount: segment.2,
                                   at: nil, completionCallbackType: .dataPlayedBack) { [weak self, weak player] _ in
                guard last else { return }
                // Stop off the render callback. An old completion cannot cancel a newer tap.
                DispatchQueue.main.async {
                    guard let self, let player, self.node === player else { return }
                    self.stop()
                }
            }
        }
        try output.start()
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            do { try player.playAudio() }
            catch { output.stop(); throw error }
        } else { player.play() }
        #else
        player.play()
        #endif
        engine = output
        node = player
        files = segments.map(\.0)
        active = excerpt
    }
}
