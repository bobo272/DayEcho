import XCTest
@testable import DayEchoCore

final class RecordingMeterTests: XCTestCase {
    func testWatchExplainsWhetherCapturedSoundIsBeingSaved() {
        XCTAssertEqual(RecordingDisplay.status(continuous: false, writing: false), "收音中 · 等待人声")
        XCTAssertEqual(RecordingDisplay.status(continuous: false, writing: true), "正在保存片段")
        for writing in [false, true] {
            XCTAssertEqual(RecordingDisplay.status(continuous: true, writing: writing), "完整录音中")
        }
    }

    func testSavedAudioShorterThanOneSecondIsNotShownAsZero() {
        XCTAssertEqual(RecordingDisplay.savedTime(0), "00:00:00")
        XCTAssertEqual(RecordingDisplay.savedTime(1.0 / 48_000), "不足 1 秒")
        XCTAssertEqual(RecordingDisplay.savedTime(0.999), "不足 1 秒")
        XCTAssertEqual(RecordingDisplay.savedTime(1), "00:00:01")
        XCTAssertEqual(RecordingDisplay.savedTime(3_725.9), "01:02:05")
        XCTAssertEqual(RecordingDisplay.clock(0.9), "00:00:00")
        XCTAssertEqual(RecordingDisplay.clock(86_400), "24:00:00")
        for invalid in [Double.nan, .infinity, -1] {
            XCTAssertEqual(RecordingDisplay.savedTime(invalid), "--:--:--")
        }
    }

    func testHiddenFaceTakesPriorityAndOverlaysCanKeepTheClock() {
        for show in [false, true] {
            XCTAssertEqual(RecordingMeter.Mode(visible: false, showWaveform: show), .background)
        }
        XCTAssertEqual(RecordingMeter.Mode(visible: true, showWaveform: false), .clock)
        XCTAssertEqual(RecordingMeter.Mode(visible: true, showWaveform: true), .waveform)
    }

    func testInactiveAndClockOnlyNeverScanSamples() {
        var meter = RecordingMeter()
        for mode in [RecordingMeter.Mode.clock, .background] {
            meter.select(mode)
            var pulses = [Double]()
            for i in 1..<600 {
                let t = Double(i) / 10
                if let level = meter.level(at: t, measuring: { XCTFail("unexpected scan"); return 0.7 }) {
                    XCTAssertEqual(level, 0)
                    pulses.append(t)
                }
            }
            XCTAssertEqual(pulses.count, mode == .clock ? 60 : 15)
            XCTAssertEqual(pulses.first, 0.1)
            XCTAssertLessThanOrEqual(zip(pulses.dropFirst(), pulses).map(-).max()!, 4)
        }
    }

    func testRestoresWaveformWithNextPacketAndSkipsMissedTicks() {
        var meter = RecordingMeter()
        var scans = 0
        func tick(_ time: Double) -> Double? {
            meter.level(at: time) { scans += 1; return 0.6 }
        }
        XCTAssertNil(tick(0))
        XCTAssertNil(tick(-1))
        XCTAssertNil(tick(.nan))
        XCTAssertNil(tick(.infinity))
        XCTAssertEqual(tick(0.1), 0.6)
        XCTAssertNil(tick(0.49))
        XCTAssertEqual(tick(0.5), 0.6)
        meter.select(.background)
        XCTAssertEqual(tick(0.6), 0)
        meter.select(.background)
        XCTAssertNil(tick(0.7))
        meter.select(.waveform)
        XCTAssertEqual(tick(0.8), 0.6)
        XCTAssertNil(tick(0.9))
        XCTAssertEqual(tick(75), 0.6)
        XCTAssertNil(tick(75))
        XCTAssertEqual(scans, 4)
    }

    func testBackgroundProgressAlwaysReachesWatchdogAcrossPacketSizes() {
        for rate in [8000, 16000, 44100, 48000] {
            for packet in [512, 1024, 4096, 5003] {
                var meter = RecordingMeter()
                meter.select(.background)
                var previous = 0.0
                for frame in stride(from: packet, through: rate * 180, by: packet) {
                    let seconds = Double(frame) / Double(rate)
                    XCTAssertLessThan(seconds - previous, 5)
                    if meter.level(at: seconds, measuring: { XCTFail("unexpected scan"); return 0 }) != nil {
                        previous = seconds
                    }
                }
                XCTAssertGreaterThanOrEqual(previous, 176)
            }
        }
    }
}
