import XCTest

/// Exercise Launch Services rather than an in-app shortcut. The separate, optional gallery
/// test covers installing/tapping a real widget; these tests always exercise its actual URL.
final class ExternalEntryUITests: XCTestCase {
    func testDeliveredReminderColdLaunchShowsScopedTimelineWithoutCrash() throws {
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
        // Do not tap a transient top banner: if it vanishes between AX lookup
        // and injection, the tap can open an unrelated Home Screen icon.
        // Let the 60-second delivery and its banner finish before opening the
        // persistent Notification Center.
        Thread.sleep(forTimeInterval: 82)
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.27, dy: 0.001))
        let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.27, dy: 0.76))
        top.press(forDuration: 0.05, thenDragTo: bottom)
        let fixtureTitle = "Baby Log routing test"
        let fixtureBody = "Open the wet diaper timeline"
        let row = springboard.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "ListCell", fixtureTitle, fixtureBody
        )).firstMatch

        func notificationRect() -> CGRect? {
            let bounds = springboard.frame
            guard row.exists else { return nil }
            let rect = row.frame
            // Restrict taps to a fully visible, persistent Notification Center
            // row for this exact fixture, not its independently animated text.
            guard !rect.isNull, bounds.contains(rect),
                  rect.width > bounds.width * 0.5, rect.height >= 40,
                  rect.height < bounds.height * 0.25,
                  rect.minY > bounds.minY + bounds.height * 0.25 else { return nil }
            return rect
        }

        func stableNotificationRect(timeout: TimeInterval) -> CGRect? {
            let deadline = Date().addingTimeInterval(timeout)
            var previous: CGRect?
            repeat {
                if let rect = notificationRect() {
                    if let previous, abs(previous.midY - rect.midY) < 2,
                       abs(previous.midX - rect.midX) < 2 { return rect }
                    previous = rect
                } else {
                    previous = nil
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            } while Date() < deadline
            return nil
        }

        func screenCoordinate(_ point: CGPoint, in bounds: CGRect) -> XCUICoordinate {
            springboard.coordinate(withNormalizedOffset: CGVector(
                dx: (point.x - bounds.minX) / bounds.width,
                dy: (point.y - bounds.minY) / bounds.height
            ))
        }
        // A tap can expand the stack or briefly hint at the Open action.
        // A deliberate right swipe on the expanded card reveals the native
        // persistent swipe action without racing the temporary tap hint.
        XCTAssertEqual(app.state, .notRunning, "The tap must start a terminated app")
        let initial = try XCTUnwrap(stableNotificationRect(timeout: 25),
                                    "The exact notification must be stable in Notification Center.")
        let initialBounds = springboard.frame
        screenCoordinate(CGPoint(x: initial.midX, y: initial.midY), in: initialBounds).tap()
        if !app.wait(for: .runningForeground, timeout: 4) {
            let rect = try XCTUnwrap(stableNotificationRect(timeout: 12),
                                     "The exact notification must still be visible after expansion.")
            let bounds = springboard.frame
            let start = CGPoint(x: rect.minX + rect.width * 0.22, y: rect.midY)
            let finish = CGPoint(x: rect.minX + rect.width * 0.68, y: rect.midY)
            screenCoordinate(start, in: bounds).press(forDuration: 0.06,
                thenDragTo: screenCoordinate(finish, in: bounds))
            if !app.wait(for: .runningForeground, timeout: 1) {
                let open = springboard.buttons.matching(NSPredicate(
                    format: "identifier == %@ AND label IN %@",
                    "swipe-action-button-identifier", ["Open", "打开", "打開"]
                )).firstMatch
                XCTAssertTrue(open.waitForExistence(timeout: 8),
                              "The native Open action must be exposed by the deliberate swipe. \(springboard.debugDescription)")
                let action = open.frame
                XCTAssertTrue(action.minX >= bounds.minX && action.midX < rect.midX
                              && abs(action.midY - rect.midY) < rect.height * 0.5,
                              "Open must be on the same row as the scheduled notification.")
                XCTAssertEqual(app.state, .notRunning, "The app must still be terminated before opening the notification")
                let proof = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                proof.name = "notification-center-open-action"
                proof.lifetime = .keepAlways
                add(proof)
                open.tap()
            }
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 45), "The real notification did not open the app")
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
