import XCTest
@testable import DayEchoCore

final class TextCorrectionTests: XCTestCase {
    func testOnlySurroundingWhitespaceIsIgnored() {
        XCTAssertFalse(TextCorrection.differs("　甲乙\n", "甲乙 "))
        XCTAssertFalse(TextCorrection.differs("", " \t"))
        XCTAssertTrue(TextCorrection.differs("甲乙", "甲 乙"))
        XCTAssertTrue(TextCorrection.differs("甲\n乙", "甲 乙"))
    }

    func testNewTranscriptFillsUntouchedEditor() {
        var value = TextCorrection()
        value.text = "　 "
        value.receive("月球")
        XCTAssertEqual(value.text, "月球")
        XCTAssertFalse(value.needsReview("月球"))
    }

    func testLateResultPreservesBothUntilExplicitReview() {
        var value = TextCorrection()
        value.text = "我的记录"
        value.receive("转写文本")
        XCTAssertEqual(value.text, "我的记录")
        XCTAssertTrue(value.needsReview("转写文本"))
        value.reviewed("转写文本")
        XCTAssertFalse(value.needsReview("转写文本"))
        XCTAssertEqual(value.text, "我的记录")
        value.receive("又一份转写")
        XCTAssertTrue(value.needsReview("又一份转写"))
    }

    func testMatchingTextResolvesConflictAndNextEditStaysEditable() {
        var value = TextCorrection()
        value.text = " 同一个结果 "
        value.receive("同一个结果")
        value.text = "结果已更新"
        XCTAssertFalse(value.needsReview("同一个结果"))
    }
}
