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
        let excluded = app.switches.matching(identifier: "clipParticipation")
            .matching(NSPredicate(format: "value == %@", "0")).firstMatch
        XCTAssertTrue(include.waitForExistence(timeout: 6))
        XCTAssertTrue(include.isHittable)
        include.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        // Wait for the new accessibility value. A second tap could silently re-enable sharing.
        XCTAssertTrue(excluded.waitForExistence(timeout: 6), "The draft switch did not turn off")
        XCTAssertEqual(include.value as? String, "0")
        tap("clipEditorClose")
        tap("存为草稿")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))

        app.terminate()
        launch()
        tap("继续写手记")
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, marker)
        XCTAssertTrue(excluded.waitForExistence(timeout: 6), "The draft lost its exclusion after relaunch")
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

    func testRecallSources() {
        launch()
        defer { app.terminate() }
        tap("查找记录")
        tap("askRecords")
        let prompt = app.descendants(matching: .any)["recallQuestion"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 6))
        prompt.tap()
        prompt.typeText("离散数学作业什么时候交")
        let matches = app.buttons.matching(identifier: "recallSource")
        XCTAssertTrue(matches.element(boundBy: 1).waitForExistence(timeout: 10))
        tap("endRecallTyping")
        XCTAssertEqual(matches.count, 2)
        XCTAssertTrue(matches.firstMatch.label.contains("本周五"))
        XCTAssertFalse(matches.allElementsBoundByIndex.contains { $0.label.contains("私人草稿") })
        XCTAssertFalse(app.buttons["partialSource"].exists)
        tap("recallScope")
        tap("recallScope-时间线所选日")
        XCTAssertTrue(matches.element(boundBy: 1).waitForNonExistence(timeout: 6))
        tap("recallSource")
        let slider = app.sliders["录音进度"]
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        XCTAssertEqual(slider.value as? String, "31 秒")
        tap("clipEditorClose")
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(matches.count, 1)
    }

    func testAskThisRecording() throws {
        launch()
        defer { app.terminate() }
        tap("timelineFilter")
        tap("kind-续听")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "上节课复习了组合数学")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        tap("openParts")
        tap("readSeries")
        tap("askRecording")
        XCTAssertFalse(app.buttons["recallScope"].exists)
        tap("作业什么时候交？")
        let matches = app.buttons.matching(identifier: "recallSource")
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(matches.count, 1)
        XCTAssertTrue(matches.firstMatch.label.contains("本周五"))
        XCTAssertFalse(app.buttons["partialSource"].exists)
        tap("recallSource")
        let slider = app.sliders["录音进度"]
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(identifier: "clipEditorClose").count, 1)
        XCTAssertEqual(slider.value as? String, "31 秒")
        tap("播放")
        tap("暂停")
        tap("前进 10 秒")
        let latest = try XCTUnwrap((slider.value as? String)?.split(separator: " ").first.flatMap { Int($0) })
        tap("clipEditorClose")
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["askRecording"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        tap("closeParts")
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        // The label rounds to nearest while the checkpoint keeps completed seconds.
        let restored = try XCTUnwrap((slider.value as? String)?.split(separator: " ").first.flatMap { Int($0) })
        XCTAssertTrue((latest - 1...latest).contains(restored))
        tap("clipEditorClose")
        XCTAssertTrue(row.waitForExistence(timeout: 6))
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
        let audioNotice = elements.matching(identifier: "localAudioConsent").firstMatch
        XCTAssertFalse(audioNotice.exists)
        tap("localClose")
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))

        // Simulate an existing preference in the unpaired simulator with text-only fixtures.
        app.terminate()
        launch(["-journal", "-audio", "YES"])
        tap("localPreview")
        XCTAssertTrue(audioNotice.waitForExistence(timeout: 5))
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["localCloud"].exists)
        tap("localClose")
    }

    func testChineseDateSearch() {
        launch()
        defer { app.terminate() }
        tap("查找记录")
        let records = app.buttons.matching(identifier: "recordSearchResult")
        XCTAssertTrue(records.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertTrue(records.firstMatch.label.contains("2026年12月26日"))
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("2月26日")
        XCTAssertTrue(records.element(boundBy: 1).waitForNonExistence(timeout: 6))
        XCTAssertTrue(records.firstMatch.label.contains("2026年2月26日"))
        for (link, result) in [("findJournals", "journalMatch"), ("findTasks", "taskSource")] {
            tap(link)
            let matches = app.buttons.matching(identifier: result)
            XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 6))
            XCTAssertEqual(matches.count, 1)
            XCTAssertTrue(matches.firstMatch.label.contains("2026年2月26日"))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 6))
        }
        tap("手记")
        XCTAssertTrue(app.buttons["findJournals"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(records.firstMatch.label.contains("2026年2月26日"))
        tap("清除文本")
        XCTAssertTrue(records.element(boundBy: 1).waitForExistence(timeout: 6))
        field.tap()
        field.typeText("２月２６日 天文课")
        XCTAssertTrue(records.element(boundBy: 1).waitForNonExistence(timeout: 6))
        XCTAssertTrue(records.firstMatch.label.contains("2026年2月26日"))
    }

    func testFilteredPreview() {
        launch(["-journal", "-audio", "NO"])
        defer { app.terminate() }
        tap("summaryScope")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("Lunar")
        let excluded = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "private 4712")).firstMatch
        XCTAssertTrue(excluded.waitForExistence(timeout: 5))
        tap("previewMatches")
        let items = app.descendants(matching: .any)
        let result = items.matching(identifier: "localResult").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(excluded.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["localCloud"].exists)
        tap("localSources")
        XCTAssertTrue(items.matching(identifier: "reviewLine-0").firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(items.matching(identifier: "reviewLine-1").firstMatch.exists)
        XCTAssertFalse(excluded.exists)
        tap("closeSourceReview")
        tap("localClose")
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(excluded.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Lunar")
        tap("清除文本")
        XCTAssertTrue(app.buttons["previewMatches"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已选 2 / 3"].waitForExistence(timeout: 5))
    }

    func testUpcomingAgendaSource() {
        launch()
        defer { app.terminate() }
        let upcoming = app.buttons["upcomingAgenda"].firstMatch
        XCTAssertTrue(upcoming.waitForExistence(timeout: 10))
        XCTAssertTrue(upcoming.label.contains("项目讨论") || (upcoming.value as? String)?.contains("项目讨论") == true)
        tap("upcomingAgenda")
        XCTAssertTrue(app.navigationBars["待办与日程"].waitForExistence(timeout: 6))
        // Check availability only. Never launch the system calendar editor.
        let calendar = app.buttons["agendaCalendar"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 6))
        XCTAssertTrue(calendar.label.contains("加入日历"))
        let source = app.buttons["planSource"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 6))
        let quote = "后天下午三点在图书馆讨论项目"
        XCTAssertTrue(source.label.contains(quote) || (source.value as? String)?.contains(quote) == true)
        tap("planSource")
        let original = app.textViews.matching(NSPredicate(format: "value == %@", "小组说，" + quote + "。记得带草图。")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        tap("clipEditorClose")
        XCTAssertTrue(original.waitForNonExistence(timeout: 6))
        tap("closeAgenda")
        XCTAssertTrue(upcoming.waitForExistence(timeout: 6))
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
