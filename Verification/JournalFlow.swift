import XCTest

/// Run with ui_check.py on its new, unpaired iPhone simulator.
@MainActor
final class JournalFlow: XCTestCase {
    private let app = XCUIApplication()

    private func launch() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
    }

    private func tap(_ name: String) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), name)
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable, name)
        button.tap()
    }

    func testPrivateDraft() {
        launch()
        defer { app.terminate() }
        tap("openSetup")
        XCTAssertTrue(app.navigationBars["使用前检查"].waitForExistence(timeout: 5))
        tap("closeSetup")
        tap("写手记")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let marker = "Solar eclipse 4712"
        editor.tap()
        editor.typeText(marker)
        let include = app.switches["clipParticipation"].firstMatch
        XCTAssertTrue(include.exists)
        include.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(include.value as? String, "0")
        tap("clipEditorClose")
        tap("存为草稿")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))

        app.terminate()
        launch()
        tap("继续写手记")
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, marker)
        XCTAssertEqual(include.value as? String, "0")
        tap("保存")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("不参与整理"))
    }

    func testConflictingIndex() {
        launch()
        defer { app.terminate() }
        tap("retryArchive")
        XCTAssertTrue(app.staticTexts["仍然无法读取，原文件未更改。"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["写手记"].exists)
        XCTAssertFalse(app.staticTexts["今天还没有记录"].exists)
    }
}
