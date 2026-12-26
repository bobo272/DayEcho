"""Exercise the Watch pipeline on macOS with synthetic PCM, no microphone or downloads."""

import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="DayEchoAudio-") as tmp:
        folder = Path(tmp)
        source = (ROOT / "Watch/AudioPipeline.swift").read_text(encoding="utf-8")
        # Compile the check in the same Swift file to reach the private input method.
        # Redirect the outbox and observe actual classification callbacks. The classifier
        # still has to produce a result before the synthetic positive case can trigger.
        for current, replacement in [
            ("URL.applicationSupportDirectory",
             "URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)"),
            ("self.gate.detect(end: end, confidence: strength)",
             "self.gate.detect(end: end, confidence: AudioCheck.observed(strength, end: end))"),
        ]:
            if source.count(current) != 1:
                raise RuntimeError("Recording code changed. Review the test fixture before continuing.")
            source = source.replace(current, replacement)
        fixture = folder / "Fixture.swift"
        fixture.write_text(source + "\n" + Path(__file__).with_name("AudioCheck.swift").read_text(encoding="utf-8"),
                           encoding="utf-8")
        modules = ["AudioLink", "AudioMarks", "RecordingLimit", "RecordingMeter", "SpeechGate"]
        binary = folder / "AudioCheck"
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
                        *[ROOT / "Shared" / (name + ".swift") for name in modules],
                        fixture, "-o", binary], cwd=folder, check=True, timeout=180)
        subprocess.run([binary], cwd=folder, check=True, timeout=45)


if __name__ == "__main__":
    main()
