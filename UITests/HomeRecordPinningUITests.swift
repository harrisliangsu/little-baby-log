import UIKit
import XCTest

final class HomeRecordPinningUITests: XCTestCase {
    func testWaterCanMoveToTodayAndBackToOtherRecords() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()

        let baby = app.textFields["baby-name"]
        XCTAssertTrue(baby.waitForExistence(timeout: 8))
        baby.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { baby.tap() }
        baby.typeText("Pin Test")
        let nameReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Pin Test"), object: baby
        )
        XCTAssertEqual(XCTWaiter.wait(for: [nameReady], timeout: 8), .completed)
        let dismissDeadline = Date().addingTimeInterval(16)
        while baby.exists, Date() < dismissDeadline {
            if app.keyboards.firstMatch.exists { app.swipeDown() }
            let start = app.buttons["start-tracking"]
            let button = start.isHittable ? start : app.buttons["start-tracking-key"]
            XCTAssertTrue(button.waitForExistence(timeout: 3))
            button.tap()
            if baby.waitForNonExistence(timeout: 2) { break }
        }
        XCTAssertTrue(baby.waitForNonExistence(timeout: 8))

        let catalog = app.buttons["open-record-catalog"]
        let configuration = app.buttons["home-cards-config"]
        let closeCatalog = app.buttons["record-catalog-close"]
        let done = app.buttons["home-cards-done"]
        let water = app.buttons["add-water"]
        XCTAssertTrue(reveal(catalog, in: app, scrollingDown: false))
        catalog.tap()
        XCTAssertTrue(closeCatalog.waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(water, in: app))
        closeCatalog.tap()
        XCTAssertTrue(closeCatalog.waitForNonExistence(timeout: 5))

        XCTAssertTrue(reveal(configuration, in: app, scrollingDown: false))
        configuration.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let toggle = app.switches["home-card-water"]
        XCTAssertTrue(reveal(toggle, in: app))
        set(toggle, to: "1")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))

        XCTAssertTrue(reveal(water, in: app), "pinned water entry was not available from Today")
        water.tap()
        let increase = app.buttons["extra-water-increase"]
        XCTAssertTrue(reveal(increase, in: app))
        increase.tap()
        let save = app.buttons["save-entry"]
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        let summary = app.buttons["summary-water"]
        XCTAssertTrue(reveal(summary, in: app))
        summary.tap()
        let total = app.staticTexts["timeline-total"]
        XCTAssertTrue(total.waitForExistence(timeout: 6))
        XCTAssertTrue(total.label.contains("10"), "water history did not show the saved volume")
        app.navigationBars.buttons["BackButton"].tap()

        XCTAssertTrue(reveal(configuration, in: app, scrollingDown: false))
        configuration.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(toggle, in: app))
        XCTAssertEqual(toggle.value as? String, "1")
        set(toggle, to: "0")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(reveal(catalog, in: app, scrollingDown: false))
        XCTAssertFalse(summary.exists)
        catalog.tap()
        XCTAssertTrue(closeCatalog.waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(water, in: app), "unpinned water entry did not return to Other records")
    }

    private func set(_ toggle: XCUIElement, to value: String) {
        if toggle.value as? String == value { return }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        if (toggle.value as? String) != value {
            let changed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", value), object: toggle
            )
            if XCTWaiter.wait(for: [changed], timeout: 2) != .completed { toggle.tap() }
        }
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: toggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }

    private func reveal(_ item: XCUIElement, in app: XCUIApplication, scrollingDown: Bool = true) -> Bool {
        func ready() -> Bool {
            guard item.exists, item.isHittable else { return false }
            let safeArea = app.windows.firstMatch.frame.insetBy(dx: 8, dy: 70)
            return safeArea.contains(CGPoint(x: item.frame.midX, y: item.frame.midY))
        }
        for _ in 0..<8 {
            if ready() { return true }
            // Moderate drags avoid scrolling past a lazily loaded toggle.
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: scrollingDown ? 0.71 : 0.38))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: scrollingDown ? 0.38 : 0.71))
            from.press(forDuration: 0.08, thenDragTo: to)
        }
        return ready()
    }
}
