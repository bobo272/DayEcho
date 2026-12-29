import XCTest
@testable import DayEchoCore

final class OwnerVoiceTests: XCTestCase {
    private func sample(_ x: Float, _ y: Float = 0) -> [Float] {
        [x, y] + Array(repeating: 0, count: 254)
    }

    func testTemplateRoundTripAndCosineMatching() throws {
        let owner = try XCTUnwrap(OwnerVoice(examples: [sample(2), sample(3)]))
        let restored = try JSONDecoder().decode(OwnerVoice.self, from: JSONEncoder().encode(owner))
        XCTAssertTrue(restored.matches(sample(4, 3)))
        XCTAssertFalse(restored.matches(sample(2, 3)))
        XCTAssertFalse(restored.matches(sample(-1)))
    }

    func testRejectsInconsistentOrSingleEnrollmentWindows() {
        XCTAssertNil(OwnerVoice(examples: [sample(1)]))
        XCTAssertNil(OwnerVoice(examples: [sample(1), sample(0, 1)]))
        XCTAssertNil(OwnerVoice(examples: [sample(1), sample(-1)]))
    }

    func testUncertainIsNotTreatedAsAnotherSpeaker() throws {
        let voice = try XCTUnwrap(OwnerVoice(examples: [sample(1), sample(1)]))
        XCTAssertEqual(voice.compare(sample(1)), .possibleOwner)
        XCTAssertEqual(voice.compare(sample(0, 1)), .different)
        XCTAssertEqual(voice.compare(sample(1, 2)), .uncertain)
        XCTAssertEqual(voice.compare(sample(.nan)), .uncertain)
        XCTAssertEqual(voice.compare([1]), .uncertain)
    }

    func testTwoHalvesNeedStrongAndDistinctEvidenceInEitherOrder() throws {
        let voice = try XCTUnwrap(OwnerVoice(examples: [sample(1), sample(1)]))
        XCTAssertTrue(voice.separate(sample(1), sample(0, 1)))
        XCTAssertTrue(voice.separate(sample(0, 1), sample(1)))
        XCTAssertFalse(voice.separate(sample(3, 4), sample(-1)))
        XCTAssertFalse(voice.separate(sample(1), sample(1, 2)))
        XCTAssertFalse(voice.separate(sample(1, 1), sample(1, 3)))
        XCTAssertFalse(voice.separate(sample(1), sample(.infinity)))
        XCTAssertFalse(voice.separate(sample(1), sample(1)))
    }

    func testOneProbeUsesANaturalPauseWithEnoughVoicedTimeOnBothSides() {
        typealias Span = ConversationFocus.Span
        let a = Span(start: 0, end: 2)
        XCTAssertNil(OwnerVoice.splitIndex([]))
        XCTAssertNil(OwnerVoice.splitIndex([a]))
        XCTAssertNil(OwnerVoice.splitIndex([a, Span(start: 2.04, end: 7)]))
        XCTAssertNil(OwnerVoice.splitIndex([a, Span(start: 4, end: 5.4)]))
        XCTAssertNil(OwnerVoice.splitIndex([Span(start: 0, end: 1), Span(start: 7, end: 10)]))
        XCTAssertEqual(OwnerVoice.splitIndex([a, Span(start: 2.2, end: 4.3), Span(start: 5, end: 8)]), 2)
        XCTAssertEqual(OwnerVoice.splitIndex([a, Span(start: 3, end: 6), Span(start: 8, end: 8.5)]), 1)
    }

    func testInvalidVectorsNeverEnrollOrMatch() throws {
        let voice = try XCTUnwrap(OwnerVoice(examples: [sample(1), sample(1)]))
        for invalid in [sample(0), sample(.nan), sample(.infinity), [1], []] {
            XCTAssertNil(OwnerVoice(examples: [sample(1), sample(1), invalid]))
            XCTAssertFalse(voice.matches(invalid))
        }
    }
}
