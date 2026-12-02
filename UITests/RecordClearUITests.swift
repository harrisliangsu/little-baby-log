import XCTest

final class RecordClearUITests: XCTestCase {
    func testCancellationKeepsAllSeededRecordsAndReopensUnselected() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-lblSeedHistory",
                                "-interfaceStyle", "liquidGlass", "-cloudSyncEnabled", "NO"]
        app.launch()
        let settings = app.buttons["dock-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        func reveal(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            for _ in 0..<6 {
                if item.waitForExistence(timeout: 1), item.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(item.isHittable, id)
            return item
        }
        reveal("settings-module-data").tap()
        reveal("settings-clear-records").tap()
        let all = app.buttons["clear-records-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        let original = all.label
        let review = app.buttons["clear-records-review"]
        XCTAssertFalse(review.isEnabled)
        all.tap()
        XCTAssertTrue(review.isEnabled)
        review.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["永久删除"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "clear-records-confirmation"
        shot.lifetime = .keepAlways
        add(shot)
        alert.buttons["取消"].tap()
        app.navigationBars.buttons["关闭"].tap()
        reveal("settings-clear-records").tap()
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertEqual(all.label, original)
        XCTAssertFalse(review.isEnabled)
        #else
        throw XCTSkip("Seeded clear-records tests are restricted to an isolated simulator.")
        #endif
    }
}
