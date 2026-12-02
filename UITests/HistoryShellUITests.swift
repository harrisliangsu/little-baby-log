import XCTest

/// The modes must not move the controls a caregiver is using to switch between them.
final class HistoryShellUITests: XCTestCase {
    func testSwitchingModesKeepsSegmentAndAddButtonStationary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-lblSeedHistory",
                                "-interfaceStyle", "liquidGlass"]
        app.launch()

        let history = app.buttons["dock-history"]
        XCTAssertTrue(history.waitForExistence(timeout: 30))
        history.tap()

        let summary = app.buttons["每日汇总"]
        let timeline = app.buttons["时间线"]
        let list = app.buttons["全部记录"]
        let add = app.buttons["history-add-record"]
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(identifier: "daily-summary-day").firstMatch.waitForExistence(timeout: 8))
        let segmentFrame = summary.frame
        let addFrame = add.frame
        func checkGeometry() {
            XCTAssertEqual(summary.frame.minY, segmentFrame.minY, accuracy: 2)
            XCTAssertEqual(summary.frame.minX, segmentFrame.minX, accuracy: 2)
            XCTAssertEqual(add.frame.midX, addFrame.midX, accuracy: 2)
            XCTAssertEqual(add.frame.midY, addFrame.midY, accuracy: 2)
        }
        func shot(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            self.add(image)
        }

        shot("history-consistent-1-daily")
        timeline.tap()
        let selectedDay = app.buttons["recap-selected-day"]
        XCTAssertTrue(selectedDay.waitForExistence(timeout: 8))
        checkGeometry()
        app.buttons["recap-previous-day"].tap()
        let yesterday = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "昨天"), object: selectedDay
        )
        XCTAssertEqual(XCTWaiter.wait(for: [yesterday], timeout: 8), .completed)
        shot("history-consistent-2-timeline")

        list.tap()
        let search = app.textFields["history-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["history-filter"].exists)
        XCTAssertGreaterThanOrEqual(search.frame.minY, summary.frame.maxY)
        checkGeometry()
        shot("history-consistent-3-list")

        search.tap()
        search.typeText("lbl-debug")
        timeline.tap()
        XCTAssertTrue(selectedDay.waitForExistence(timeout: 8))
        XCTAssertTrue(selectedDay.label.contains("昨天"))
        checkGeometry()
        list.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "lbl-debug")
        summary.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "daily-summary-day").firstMatch.waitForExistence(timeout: 8))
        checkGeometry()
        XCTAssertFalse(search.exists)
    }
}
