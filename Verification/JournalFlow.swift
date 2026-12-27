import XCTest

/// Run with ui_check.py on its new, unpaired iPhone simulator.
@MainActor
final class JournalFlow: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ extra: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + extra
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

    func testDayChangeAndLargeText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
        defer { app.terminate() }
        let picker = app.buttons["选择日期"].firstMatch
        let previous = app.buttons["前一天"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), "Date picker is missing")
        let initial = picker.value as? String
        XCTAssertNotNil(initial)
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(previous.isHittable)
        let journal = app.tabBars.buttons["日志"].firstMatch
        XCTAssertTrue(journal.waitForExistence(timeout: 5), "Large text should keep tabs available")
        tap("选择日期")
        tap("有记录")
        let days = app.buttons.matching(identifier: "recordedDay")
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5), "Date list did not open")
        XCTAssertEqual(days.count, 2)
        days.element(boundBy: 1).tap()
        XCTAssertTrue(days.firstMatch.waitForNonExistence(timeout: 5), "Date selection did not dismiss")
        XCTAssertNotEqual(picker.value as? String, initial)
        XCTAssertTrue(previous.waitForExistence(timeout: 5), "Previous-day control missing after date change")
        XCTAssertTrue(previous.isHittable, "Changing the date should show the top of the new day")
        XCTAssertTrue(journal.waitForExistence(timeout: 5), "Journal tab is missing after date selection")
        journal.tap()
        let scope = app.buttons["summaryScope"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 5), "Selection button missing")
        XCTAssertEqual(scope.label, "整理范围")
        XCTAssertEqual(scope.value as? String, "已选 0 条，共 24 条")
        tap("summaryScope")
        tap("finishSummaryScope")
        XCTAssertTrue(app.buttons["finishSummaryScope"].firstMatch.waitForNonExistence(timeout: 5), "Scope sheet did not close")
    }

    func testLocalPreview() {
        launch(["-journal", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        defer { app.terminate() }
        tap("localPreview")
        let result = app.descendants(matching: .any).matching(identifier: "localResult").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(result.label.contains("本机预览测试通过") || (result.value as? String)?.contains("本机预览测试通过") == true)
        let close = app.buttons["localClose"].firstMatch
        XCTAssertTrue(close.isHittable)
        XCTAssertLessThan(close.frame.midY, app.frame.height / 3, "Large text needs the full sheet")
        XCTAssertFalse(app.buttons["localCloud"].exists)
        tap("localSources")
        let elements = app.descendants(matching: .any)
        XCTAssertTrue(elements.matching(identifier: "reviewLine-0").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(elements.matching(identifier: "reviewLine-1").firstMatch.exists)
        tap("closeSourceReview")
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        tap("localClose")
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))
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
