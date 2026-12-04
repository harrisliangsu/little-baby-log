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
        let body = springboard.staticTexts["Open the wet diaper timeline"].firstMatch
        let title = springboard.staticTexts[fixtureTitle].firstMatch
        let row = springboard.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "ListCell", fixtureTitle
        )).firstMatch

        func notificationRect() -> CGRect? {
            let bounds = springboard.frame
            let candidates = [body, row, title]
            for candidate in candidates where candidate.exists {
                let rect = candidate.frame.intersection(bounds)
                // Notification Center places this fresh notification below the
                // lock-screen header; the fleeting banner is at the very top.
                if !rect.isNull && rect.width > 4 && rect.height > 4 &&
                    rect.height < bounds.height * 0.25 &&
                    rect.midY > bounds.minY + bounds.height * 0.25 {
                    return rect
                }
            }
            return nil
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
        // iOS 26 can expand the stack and then hint a side swipe when a
        // notification is tapped. Reveal its real system Open action explicitly.
        func openAction() -> XCUIElement {
            springboard.buttons.matching(NSPredicate(
                format: "label IN %@", ["Open", "打开", "打開"]
            )).firstMatch
        }

        XCTAssertEqual(app.state, .notRunning, "The tap must start a terminated app")
        let initialBody = try XCTUnwrap(stableNotificationRect(timeout: 25),
                                      "The exact delivered notification must be stable in Notification Center.")
        let stackedY = initialBody.midY
        screenCoordinate(CGPoint(x: initialBody.midX, y: stackedY), in: springboard.frame).tap()
        if !app.wait(for: .runningForeground, timeout: 8) {
            let open = openAction()
            if !open.exists {
                // The same still-visible notification is the swipe target, never
                // an unrelated notification or the home-screen app icon.
                let rect = try XCTUnwrap(stableNotificationRect(timeout: 12),
                                         "The same notification must still be visible before swiping.")
                let bounds = springboard.frame
                let start = CGPoint(x: rect.midX, y: rect.midY)
                let finish = CGPoint(x: min(start.x + bounds.width * 0.26, bounds.maxX - 4), y: start.y)
                XCTAssertGreaterThan(finish.x - start.x, bounds.width * 0.15)
                // Use two independently anchored points. Chaining withOffset on
                // a coordinate can resolve the endpoint relative to the screen
                // origin rather than the positioned start on some test runners.
                screenCoordinate(start, in: bounds).press(forDuration: 0.05,
                    thenDragTo: screenCoordinate(finish, in: bounds))
            }
            if !app.wait(for: .runningForeground, timeout: 5) {
                let systemOpen = openAction()
                XCTAssertTrue(systemOpen.waitForExistence(timeout: 12),
                              "The notification's Open action was not offered. Initial Y: \(stackedY); \(springboard.debugDescription)")
                XCTAssertEqual(app.state, .notRunning, "Showing Open must not start the app")
                systemOpen.tap()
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
