import XCTest

/// Exercise Launch Services rather than an in-app shortcut. The separate, optional gallery
/// test covers installing/tapping a real widget; these tests always exercise its actual URL.
final class ExternalEntryUITests: XCTestCase {
    func testDeliveredReminderBannerColdLaunchShowsScopedTimelineWithoutCrash() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lbl-ui-reset", "-lblSeedHistory", "-lbl-language", "zh-Hans", "-cloudSyncEnabled", "NO", "-lblUITestReminderTap"]
        app.launch()

        let arm = app.buttons["test-reminder-arm"]
        XCTAssertTrue(arm.waitForExistence(timeout: 60), "The app and its seeded baby must be ready before scheduling")
        arm.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let scheduled = app.staticTexts["test-reminder-scheduled"]
        let unavailable = app.staticTexts["test-reminder-schedule-failed"]
        let allowPredicate = NSPredicate(format: "label IN %@", ["Allow", "允许", "允許"])
        let springboardAllow = springboard.alerts.buttons.matching(allowPredicate).firstMatch
        let appAllow = app.alerts.buttons.matching(allowPredicate).firstMatch
        // Permission prompts can surface well after launch on a loaded simulator.
        // Wait for permission or a definite scheduling result instead of probing the alert once.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            scheduled.exists || unavailable.exists || springboardAllow.exists || appAllow.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 90), .completed,
                       "No notification permission prompt or scheduling result. \(app.debugDescription)")
        if !scheduled.exists && !unavailable.exists {
            if springboardAllow.exists { springboardAllow.tap() }
            else if appAllow.exists { appAllow.tap() }
        }
        XCTAssertTrue(scheduled.waitForExistence(timeout: 60),
                      "A real local notification must be scheduled before termination. \(app.debugDescription)")
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launchArguments = [] // SpringBoard should open the existing store, not repeat setup.
        let title = springboard.staticTexts["Baby Log routing test"].firstMatch
        let banner = springboard.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Baby Log routing test")
        ).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 110), "The system must actually deliver the banner")
        if title.exists && title.isHittable { title.tap() } else { banner.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 45))
        // The notification response may arrive well after the app first appears on a loaded runner.
        XCTAssertTrue(app.descendants(matching: .any)["timeline-total"].firstMatch.waitForExistence(timeout: 90),
                      "App state: \(app.state.rawValue)\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars["小便"].exists)
        XCTAssertFalse(app.buttons["save-entry"].exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "notification-cold-tap-wet-timeline"
        image.lifetime = .keepAlways
        add(image)
    }

    func testWidgetURLFromTerminatedBackgroundAndVisibleOtherTabOpensCorrectDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-lblSeedHistory"]
        app.launch()
        let history = app.buttons["dock-history"]
        XCTAssertTrue(history.waitForExistence(timeout: 25))
        app.terminate()
        // Do not allow another launch to recreate the store (or hide an owner-routing error).
        app.launchArguments = []

        func assertDraft(_ card: String, _ shotName: String) throws {
            let url = try XCTUnwrap(URL(string: "littlebabylog://start/" + card))
            app.open(url)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            let target = app.descendants(matching: .any)["composer-card"].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            XCTAssertEqual(target.label, card)
            XCTAssertTrue(app.descendants(matching: .any)["composer-baby"].firstMatch.label.contains("Juniper"))
            XCTAssertTrue(app.buttons["save-entry"].isHittable)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = shotName
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(target.waitForNonExistence(timeout: 8))
        }

        try assertDraft("formula", "widget-url-cold-formula")
        history.tap()
        XCUIDevice.shared.press(.home)
        try assertDraft("wet", "widget-url-background-from-history")
        history.tap()
        try assertDraft("dirty", "widget-url-foreground-from-history")
    }
}
