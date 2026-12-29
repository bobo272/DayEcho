// Run with python3 -B Verification/voice_check.py. No user recordings or voice templates.
import Foundation

@main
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
}
