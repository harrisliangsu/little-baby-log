import XCTest

final class RecordReminderUITests: XCTestCase {
    func testRecordBellOpensContextualReminderWithoutSavingDraft() {
        let app = launchTracker()
        let addFormula = app.buttons["add-formula"]
        XCTAssertTrue(addFormula.waitForExistence(timeout: 8))
        let summary = app.buttons["summary-formula"]
        let order = app.descendants(matching: .any)["home-card-order"]
        XCTAssertTrue(order.waitForExistence(timeout: 4))
        let startingOrder = order.label
        summary.swipeLeft()
        let revealed = app.buttons["card-swipe-reminder"]
        let reminder = revealed.exists ? revealed : app.buttons["设提醒"]
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        XCTAssertEqual(order.label, startingOrder)
        let swipeShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        swipeShot.name = "audit-record-card-swipe-reminder"
        swipeShot.lifetime = .keepAlways
        add(swipeShot)
        reminder.tap()
        let swipeText = app.textFields["record-reminder-text"]
        XCTAssertTrue(app.buttons["record-reminder-save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["record-reminder-save"].isEnabled)
        XCTAssertFalse(swipeText.exists)
        app.buttons["record-reminder-advanced"].tap()
        XCTAssertTrue(swipeText.waitForExistence(timeout: 4))
        XCTAssertEqual(swipeText.value as? String, "奶粉提醒")
        app.buttons["record-reminder-advanced-done"].tap()
        XCTAssertTrue(app.buttons["record-reminder-advanced-done"].waitForNonExistence(timeout: 5))
        app.buttons["record-reminder-cancel"].tap()
        XCTAssertTrue(swipeText.waitForNonExistence(timeout: 5))
        XCTAssertTrue(addFormula.isHittable)
        addFormula.tap()
        let amount = app.textFields["bottle-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        app.buttons["bottle-preset-120"].tap()
        XCTAssertEqual(amount.value as? String, "120")

        let bell = app.buttons["record-reminder-button"]
        XCTAssertTrue(bell.waitForExistence(timeout: 4))
        bell.tap()
        let text = app.textFields["record-reminder-text"]
        let advanced = app.buttons["record-reminder-advanced"]
        let timing = app.buttons["record-reminder-timing"]
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        XCTAssertTrue(timing.exists)
        XCTAssertFalse(text.exists)
        XCTAssertTrue(app.descendants(matching: .any)["record-reminder-fire-time"].exists)
        shot("audit-record-reminder-sheet")
        timing.tap()
        let hour = app.buttons["record-reminder-option-hour"]
        guard hour.waitForExistence(timeout: 8) else { return XCTFail("Reminder delay sheet did not open") }
        shot("audit-record-reminder-delay-choices")
        hour.tap()
        XCTAssertTrue(hour.waitForNonExistence(timeout: 8))
        let selectedOneHour = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@ OR label CONTAINS %@", "1 小时后", "1 小时后"), object: timing)
        XCTAssertEqual(XCTWaiter.wait(for: [selectedOneHour], timeout: 8), .completed, "The chosen reminder delay should update")
        timing.tap()
        XCTAssertTrue(hour.waitForExistence(timeout: 5))
        XCTAssertTrue(hour.isSelected)
        app.buttons["record-reminder-option-custom"].tap()
        let customDone = app.buttons["record-reminder-timing-done"]
        XCTAssertTrue(customDone.waitForExistence(timeout: 8))
        app.buttons["record-reminder-panel-cancel"].tap()
        XCTAssertTrue(customDone.waitForNonExistence(timeout: 5))
        XCTAssertEqual(timing.value as? String, "1 小时后", "Cancelling custom delay must keep the previous preset")
        advanced.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        XCTAssertEqual(text.value as? String, "奶粉提醒")
        if #available(iOS 26, *) {
            XCTAssertTrue(app.switches["record-reminder-alarm"].exists)
        }
        shot("audit-record-reminder-advanced")

        app.buttons["record-reminder-advanced-done"].tap()
        XCTAssertTrue(app.buttons["record-reminder-advanced-done"].waitForNonExistence(timeout: 5))
        app.buttons["record-reminder-cancel"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "120")
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(addFormula.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["summary-formula"].label.contains("还没有"))
    }

    func testReminderSettingsKeepsTemplatesAndAdvancedOptionsBehindEntries() {
        let app = launchTracker()
        let settings = app.buttons.matching(NSPredicate(format: "label == %@", "设置")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        let link = app.descendants(matching: .any)["settings-reminders"]
        for _ in 0..<3 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()

        let addReminder = app.navigationBars.buttons["care-reminders-add"]
        let custom = app.buttons["care-reminders-custom"]
        XCTAssertTrue(addReminder.waitForExistence(timeout: 5))
        XCTAssertFalse(custom.exists)
        shot("audit-reminder-settings-simple")

        addReminder.tap()
        let fixedTemplate = app.buttons["每天固定时间"]
        guard fixedTemplate.waitForExistence(timeout: 5) else { return XCTFail("Reminder template sheet did not open") }
        XCTAssertTrue(app.navigationBars["选择提醒"].exists)
        XCTAssertTrue(custom.exists)
        shot("audit-reminder-settings-templates")
        fixedTemplate.tap()
        let editor = app.navigationBars["添加提醒"]
        let saveRule = app.buttons["care-rule-save"]
        guard saveRule.waitForExistence(timeout: 12) else {
            shot("audit-reminder-editor-not-present")
            return XCTFail("Daily reminder editor did not remain open")
        }
        XCTAssertTrue(editor.exists)
        XCTAssertTrue(saveRule.isEnabled)
        shot("audit-reminder-editor-simple")
        let editorAdvanced = app.buttons["care-rule-advanced"]
        let trigger = app.descendants(matching: .any)["care-rule-trigger"]
        XCTAssertFalse(trigger.exists)
        editorAdvanced.tap()
        XCTAssertTrue(trigger.waitForExistence(timeout: 4))
        shot("audit-reminder-editor-advanced")
        let advancedCancel = app.buttons["care-rule-advanced-cancel"]
        advancedCancel.tap()
        XCTAssertTrue(advancedCancel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(trigger.exists)
        XCTAssertTrue(saveRule.isEnabled)
        app.buttons["care-rule-cancel"].tap()
        XCTAssertTrue(saveRule.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["还没有提醒"].exists, "Canceling the template does not create a rule")

        XCTAssertFalse(custom.exists)
        addReminder.tap()
        let nap = app.buttons["care-reminders-nap"]
        XCTAssertTrue(nap.waitForExistence(timeout: 5))
        nap.tap()
        let napCancel = app.buttons["care-nap-cancel"]
        XCTAssertTrue(napCancel.waitForExistence(timeout: 8))
        shot("audit-reminder-settings-nap")
        napCancel.tap()
        XCTAssertTrue(napCancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["还没有提醒"].exists)
        XCTAssertFalse(app.switches["care-reminders-nap-switch"].exists)
    }

    private func launchTracker() -> XCUIApplication {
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

        return app
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
