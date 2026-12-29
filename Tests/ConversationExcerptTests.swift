#if !os(watchOS)
import XCTest
@testable import DayEchoCore

final class ConversationExcerptTests: XCTestCase {
    private let first = UUID(), second = UUID(), third = UUID()
    private let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)

    private var clips: [Clip] {
        [Clip(id: first.uuidString, start: day, duration: 300, origin: "Apple Watch"),
         Clip(id: second.uuidString, start: day.addingTimeInterval(300), duration: 5,
              origin: "Apple Watch", previousClipID: first),
         Clip(id: third.uuidString, start: day.addingTimeInterval(305), duration: 40,
              origin: "Apple Watch", previousClipID: second)]
    }

    private func excerpt(_ a: Double, _ b: Double, _ rows: [Clip], scanned: Set<String>? = nil) -> ConversationExcerpt? {
        ConversationExcerpt(id: first.uuidString, span: .init(start: a, end: b), in: rows,
                            analyzed: scanned ?? Set(rows.map(\.id)))
    }

    func testShortTurnEndsExactlyAndLongTurnIsLimitedAcrossVerifiedFiles() {
        XCTAssertEqual(excerpt(3.25, 5.75, clips)?.parts, [.init(id: first.uuidString, start: 3.25, end: 5.75)])
        XCTAssertEqual(excerpt(298, 330, clips)?.parts, [
            .init(id: first.uuidString, start: 298, end: 300),
            .init(id: second.uuidString, start: 0, end: 5),
            .init(id: third.uuidString, start: 0, end: 8)])
        XCTAssertEqual(excerpt(285, 322, clips, scanned: [first.uuidString])?.parts.count, 1)
        XCTAssertNil(excerpt(285.5, 322, clips, scanned: [first.uuidString]))
        XCTAssertNil(excerpt(298, 308, clips, scanned: [first.uuidString, third.uuidString]))
    }

    func testNoExtensionOnAmbiguousRemovedOrUnrelatedAudio() {
        var rows = clips
        var fork = rows[1]
        fork.id = UUID().uuidString
        XCTAssertNil(excerpt(299, 302, rows + [fork]))
        XCTAssertNil(excerpt(299, 302, rows + [rows[1]]))
        rows[1].hasAudio = false
        XCTAssertNil(excerpt(299, 302, rows))
        rows = clips
        rows[1].previousClipID = nil
        XCTAssertNil(excerpt(299, 302, rows))
        rows = clips
        rows[1].start.addTimeInterval(0.4)
        XCTAssertNil(excerpt(299, 302, rows))
        rows = clips
        rows[1].start = Calendar.current.startOfDay(for: day)
        rows[0].start = rows[1].start.addingTimeInterval(-300)
        XCTAssertNil(excerpt(299, 302, rows))
    }

    func testNoPlaybackOfInvalidOffsetsOrNonWatchRows() {
        for (a, b) in [(-1.0, 3.0), (300, 301), (2, 2), (3, 2), (.nan, 5), (5, .infinity)] {
            XCTAssertNil(excerpt(a, b, clips))
        }
        XCTAssertNil(excerpt(0, 1, clips, scanned: []))
        var rows = clips
        rows[0].origin = "手动导入"
        XCTAssertNil(excerpt(0, 1, rows))
    }
}
#endif
