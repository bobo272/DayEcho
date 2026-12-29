"""Check the shared SwiftUI gesture in an iOS host without starting audio or a Watch session."""

import os
from pathlib import Path
import shutil
import tempfile

from ui_check import ROOT, build_tests, project, temporary_phone


HOST = r"""import SwiftUI
#if !DEBUG || !targetEnvironment(simulator)
#error("This harness must run on a debug simulator.")
#endif
@main struct StopTest: App {
    @State private var pressing = false
    @State private var count = 0
    var body: some Scene {
        WindowGroup {
            VStack {
                HoldToStop(size: 50, red: .red, animated: true, pressing: $pressing) {
                    count += 1
                }
                Text("停止 \(count) 次").accessibilityIdentifier("count")
                Text(pressing ? "按下" : "已松开").accessibilityIdentifier("state")
            }
        }
    }
}
"""

CHECK = """import XCTest
@MainActor final class JournalFlow: XCTestCase {
    func testHoldToStop() {
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        let button = app.buttons["停止录音"]
        let count = app.staticTexts["count"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        button.press(forDuration: 0.45)
        XCTAssertEqual(count.label, "停止 0 次")
        XCTAssertEqual(app.staticTexts["state"].label, "已松开")
        let center = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 80, dy: 0)))
        XCTAssertEqual(count.label, "停止 0 次")
        XCTAssertEqual(app.staticTexts["state"].label, "已松开")
        button.press(forDuration: 1.35)
        XCTAssertEqual(count.label, "停止 1 次")
    }
}
"""


if __name__ == "__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="DayEcho-Stop-") as temp:
        folder = Path(temp)
        fixture = project(folder)
        # Only the isolated scratch project receives this entry point and test bundle.
        for name in ("Phone", "Shared"):
            (folder / name).rename(folder / ("old-" + name))
            (folder / name).mkdir()
        (folder / "Phone/App.swift").write_text(HOST, encoding="utf-8")
        shutil.copyfile(ROOT / "Watch/HoldToStop.swift", folder / "Phone/HoldToStop.swift")
        (folder / "UITests/JournalFlow.swift").write_text(CHECK, encoding="utf-8")
        with temporary_phone() as phone:
            run = build_tests(folder, fixture, phone)
            run("testHoldToStop")
        print("PASS short tap, early release, drag cancellation and one deliberate stop")
