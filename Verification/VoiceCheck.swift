// Run with python3 -B Verification/voice_check.py. No user recordings or voice templates.
import AVFoundation

@main @MainActor
enum VoiceCheck {
    static func main() {
        do { try verify() }
        catch {
            print("Voice check failed: " + String(describing: error))
            exit(1)
        }
    }

    private struct Failure: Error { let reason: String }

    private static func verify() throws {
        let model = try OwnerRecognition(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
        func file(_ name: String) -> URL { URL(fileURLWithPath: name + ".wav") }
        for name in ["short", "silence", "turns"] {
            do {
                _ = try model.enroll(file(name))
                throw Failure(reason: "Accepted invalid enrollment: " + name)
            } catch OwnerRecognition.Failure.sample {}
        }
        for (name, other, start) in [("Tingting", "Eddy", 0.0), ("Eddy", "Tingting", 5.0)] {
            let profile = try model.enroll(file(name + "-enroll"))
            let hits = try model.find(profile, in: file(name + "-probe"))
            let matched = hits.owner.reduce(0) { $0 + ($1.end - $1.start) }
            guard matched >= 12 else { throw Failure(reason: "Missed owner: " + name) }
            guard ConversationFocus.group(hits.owner, duration: 60, different: hits.different).exchanges.isEmpty
                else { throw Failure(reason: "Conversation in a monologue: " + name) }
            for negative in [other + "-probe", "short", "silence"] {
                guard try model.find(profile, in: file(negative)).owner.isEmpty else {
                    throw Failure(reason: "Unexpected \(name) match in \(negative)")
                }
            }
            print(String(format: "%@ matched %.1fs", name, matched))
            for rate in [16_000, 44_100, 48_000] {
                let recording = URL(fileURLWithPath: "turns-\(rate).m4a")
                if name == "Tingting" { try verifyExcerpt(recording, rate: rate) }
                let scan = try model.find(profile, in: recording)
                let turns = scan.owner
                let exchanges = ConversationFocus.group(turns, duration: 40, different: scan.different).exchanges
                func seconds(_ offset: Double) -> Double {
                    [0.0, 10, 20, 30].reduce(0) { total, window in
                        total + ConversationFocus.slices(turns, offset: window + offset, duration: 5)
                            .reduce(0) { $0 + ($1.end - $1.start) }
                    }
                }
                let own = seconds(start), otherTime = seconds(5 - start)
                print(String(format: "AAC %d Hz: %.1fs own / %.1fs other, %d exchanges",
                             rate, own, otherTime, exchanges.count))
                guard own >= 8, otherTime <= 2, !exchanges.isEmpty else {
                    throw Failure(reason: "Incorrect turns: \(name), \(rate) Hz")
                }
            }
        }
    }

    /// Render into memory. Never open the speakers or use a real outbox.
    private static func verifyExcerpt(_ url: URL, rate: Int) throws {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        let id = UUID()
        let rows = [Clip(id: id.uuidString, start: start, duration: 40, origin: "Apple Watch"),
                    Clip(id: UUID().uuidString, start: start.addingTimeInterval(40), duration: 40,
                         origin: "Apple Watch", previousClipID: id)]
        guard let excerpt = ConversationExcerpt(id: id.uuidString, span: .init(start: 35, end: 58),
                                                in: rows, analyzed: Set(rows.map(\.id))) else {
            throw Failure(reason: "Lost a linked preview")
        }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 40))!
        try file.read(into: source)
        guard Int(source.frameLength) == rate * 40 else { throw Failure(reason: "Short fixture") }
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let player = ConversationPlayer()
        defer { player.stop() }
        try player.play(excerpt, url: { _ in url }, output: engine)
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        var index = 0
        var dot = 0.0, input = 0.0, output = 0.0
        while index < rate * 16 {
            guard try engine.renderOffline(4096, to: audio) == .success, audio.frameLength > 0 else {
                throw Failure(reason: "Could not render preview")
            }
            for sample in 0..<Int(audio.frameLength) {
                let value = Double(audio.floatChannelData![0][sample])
                if index < rate * 15 {
                    let expected = Double(source.floatChannelData![0][(index + rate * 35) % (rate * 40)])
                    dot += expected * value
                    input += expected * expected
                    output += value * value
                } else if abs(value) > 0.00001 { throw Failure(reason: "Preview overran 15s") }
                index += 1
            }
        }
        // A mixer can apply a fixed gain. Compare at the exact expected sample, without shifting.
        guard input > 0, output > input * 0.1, dot > 0.999 * sqrt(input * output)
            else { throw Failure(reason: "Misaligned preview") }
        print("PASS \(rate) Hz, 5s from one file, 10s from its successor and silence after the limit")
    }
}
