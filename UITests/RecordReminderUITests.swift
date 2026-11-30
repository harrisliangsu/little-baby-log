import XCTest

final class RecordReminderUITests: XCTestCase {
    func testRecordBellOpensContextualReminderWithoutSavingDraft() {
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()

        let name = app.textFields["baby-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Beibei")
        let start = app.buttons["start-tracking"]
        let startReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [startReady], timeout: 8), .completed)
        if !start.isHittable { app.swipeDown() }
        start.tap()

        let addFormula = app.buttons["add-formula"]
        XCTAssertTrue(addFormula.waitForExistence(timeout: 8))
        addFormula.tap()
        let amount = app.textFields["bottle-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        app.buttons["bottle-preset-120"].tap()
        XCTAssertEqual(amount.value as? String, "120")

        let bell = app.buttons["record-reminder-button"]
        XCTAssertTrue(bell.waitForExistence(timeout: 4))
        bell.tap()
        let text = app.textFields["record-reminder-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "奶粉提醒")
        XCTAssertTrue(app.descendants(matching: .any)["record-reminder-fire-time"].exists)
        let reminderShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        reminderShot.name = "audit-record-reminder-sheet"
        reminderShot.lifetime = .keepAlways
        add(reminderShot)

        app.buttons["record-reminder-cancel"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "120")
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(addFormula.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["summary-formula"].label.contains("还没有"))
    }
}
