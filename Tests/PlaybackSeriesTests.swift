import XCTest
@testable import DayEchoCore

final class PlaybackSeriesTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }

    private func lesson(_ count: Int, start: Date? = nil) -> [Clip] {
        let start = start ?? calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!
        let ids = (0..<count).map { _ in UUID() }
        return ids.enumerated().map { i,id in
            Clip(id: id.uuidString, start: start.addingTimeInterval(Double(i) * 300),
                 duration: 300, origin: "Apple Watch", text: "第 \(i + 1) 段",
                 previousClipID: i == 0 ? nil : ids[i-1])
        }
    }

    func testNinetyMinuteLessonReassemblesOutOfOrderFromAnyPart() throws {
        let rows = lesson(18)
        for row in rows {
            let group = try XCTUnwrap(PlaybackSeries(around: row.id, in: rows.reversed(), calendar: calendar))
            XCTAssertEqual(group.rows, rows)
            XCTAssertEqual(group.next(after: rows[16].id, approved: group.ids), rows[17])
            XCTAssertNil(group.next(after: rows[17].id, approved: group.ids))
            XCTAssertNil(group.next(after: rows[0].id, approved: []))
        }
    }

    func testMissingAudioOrImportsSplitTheQueueWithoutJumpingOverTheGap() {
        let rows = lesson(5)
        for variant in 0..<6 {
            var copy = rows
            switch variant {
            case 0: copy[2].hasAudio = false
            case 1: copy[2].origin = "文件导入"
            case 2: copy[2].duration = .nan
            case 3: copy[2].start.addTimeInterval(20)
            case 4: copy[2].duration = 0
            default: copy.remove(at: 2)
            }
            XCTAssertEqual(PlaybackSeries(around: rows[0].id, in: copy, calendar: calendar)?.rows, Array(rows.prefix(2)))
            XCTAssertEqual(PlaybackSeries(around: rows[4].id, in: copy, calendar: calendar)?.rows, Array(rows.suffix(2)))
        }
    }

    func testNeverGuessFromProximityOrBranchingLinks() {
        var rows = lesson(2)
        let first = rows[0].id
        rows[1].previousClipID = nil
        XCTAssertNil(PlaybackSeries(around: first, in: rows, calendar: calendar))
        rows[1].previousClipID = UUID(uuidString: first)
        var extra = rows[1]
        extra.id = UUID().uuidString
        XCTAssertNil(PlaybackSeries(around: first, in: rows + [extra], calendar: calendar))
        XCTAssertNil(PlaybackSeries(around: first, in: rows + [rows[0]], calendar: calendar))
        rows[1].start = rows[0].start
        XCTAssertNil(PlaybackSeries(around: first, in: rows, calendar: calendar))
    }

    func testNoCrossDayJumpEvenWithAValidLink() {
        let time = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 55))!
        let rows = lesson(2, start: time)
        for row in rows {
            XCTAssertNil(PlaybackSeries(around: row.id, in: rows, calendar: calendar))
        }
    }

    func testApprovalDoesNotGrowWithNewlyArrivingParts() throws {
        let rows = lesson(4)
        let original = try XCTUnwrap(PlaybackSeries(around: rows[1].id, in: Array(rows.prefix(3)), calendar: calendar))
        let updated = try XCTUnwrap(PlaybackSeries(around: rows[1].id, in: rows, calendar: calendar))
        XCTAssertEqual(updated.next(after: rows[0].id, approved: original.ids), rows[1])
        XCTAssertNil(updated.next(after: rows[2].id, approved: original.ids))
        XCTAssertNil(updated.next(after: rows[0].id, approved: [rows[0].id, rows[3].id]))
    }

    func testValidateWireIDAndPersistOnlyOnDevice() throws {
        let rows = lesson(2)
        let first = rows[0].id
        XCTAssertEqual(AudioLink.read(first.lowercased(), for: rows[1].id), rows[1].previousClipID)
        XCTAssertNil(AudioLink.read(first, for: first))
        XCTAssertNil(AudioLink.read("not a UUID", for: first))
        XCTAssertNil(AudioLink.read(4, for: first))
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let staged = StagedRecording(rows[1], consent: nil)
        let copy = try decoder.decode(StagedRecording.self, from: encoder.encode(staged))
        XCTAssertEqual(copy.row, rows[1])
        XCTAssertNil(copy.receivedConsent)
        let request = DigestRequest(day: rows[0].day, clips: rows)
        let backup = try TextBackup(Archive(clips: rows))
        for data in [try encoder.encode(request), try encoder.encode(backup)] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(AudioLink.key))
        }
        let legacy = try encoder.encode(rows[0])
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains(AudioLink.key))
        XCTAssertEqual(try decoder.decode(Clip.self, from: legacy), rows[0])
    }

    func testDiscardingAudioDropsTheLocalLinkAndStopsContinuation() {
        var rows = lesson(3)
        let text = rows[1].text
        rows[1].discardAudio()
        XCTAssertEqual(rows[1].text, text)
        XCTAssertNil(rows[1].previousClipID)
        XCTAssertNil(PlaybackSeries(around: rows[0].id, in: rows, calendar: calendar))
        XCTAssertNil(PlaybackSeries(around: rows[2].id, in: rows, calendar: calendar))
    }
}
