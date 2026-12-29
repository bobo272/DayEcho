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

    func testInvalidVectorsNeverEnrollOrMatch() throws {
        let voice = try XCTUnwrap(OwnerVoice(examples: [sample(1), sample(1)]))
        for invalid in [sample(0), sample(.nan), sample(.infinity), [1], []] {
            XCTAssertNil(OwnerVoice(examples: [sample(1), sample(1), invalid]))
            XCTAssertFalse(voice.matches(invalid))
        }
    }
}
