import Vision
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
        // On this simulator SpringBoard can reveal Open for about three
        // seconds, without exposing it as a hittable AX button. Confirm the
        // visible label and fixture title on the same row before tapping it.
        func tapVisibleOpen(near rect: CGRect, in bounds: CGRect) -> Bool {
            let deadline = Date().addingTimeInterval(2.4)
            let normalizedY = (rect.midY - bounds.minY) / bounds.height
            let lowerY = max(0, 1 - normalizedY - 0.06)
            let upperY = min(1, 1 - normalizedY + 0.095)
            repeat {
                let screenshot = XCUIScreen.main.screenshot()
                guard let image = screenshot.image.cgImage else { return false }
                let imageHeight = CGFloat(image.height)
                let strip = CGRect(x: 0, y: (1 - upperY) * imageHeight,
                                   width: CGFloat(image.width), height: (upperY - lowerY) * imageHeight).integral
                guard let cropped = image.cropping(to: strip) else { return false }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .fast
                request.recognitionLanguages = ["en-US"]
                request.usesLanguageCorrection = false
                let handler = VNImageRequestHandler(cgImage: cropped, options: [:])
                if (try? handler.perform([request])) != nil, let matches = request.results {
                    let action = matches.first { match in
                        guard let label = match.topCandidates(1).first?.string else { return false }
                        return label == "Open" && (0.04...0.24).contains(match.boundingBox.midX)
                    }
                    if let action, matches.contains(where: { match in
                        guard let label = match.topCandidates(1).first?.string else { return false }
                        return label.contains(fixtureTitle)
                            && match.boundingBox.minX > action.boundingBox.maxX
                            && abs(match.boundingBox.midY - action.boundingBox.midY) * strip.height / imageHeight < 0.04
                    }) {
                        let center = CGPoint(
                            x: bounds.minX + action.boundingBox.midX * bounds.width,
                            y: bounds.minY + (strip.minY + (1 - action.boundingBox.midY) * strip.height) / imageHeight * bounds.height
                        )
                        screenCoordinate(center, in: bounds).tap()
                        let proof = XCTAttachment(screenshot: screenshot)
                        proof.name = "notification-center-open-action"
                        proof.lifetime = .keepAlways
                        add(proof)
                        return true
                    }
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            } while Date() < deadline
            return false
        }

        // The first tap may expand a group. Find the same full fixture row
        // again for each attempt; do not reuse its earlier position.
        XCTAssertEqual(app.state, .notRunning, "The tap must start a terminated app")
        var tapped = false
        for _ in 0..<3 {
            if app.state == .runningForeground { break }
            guard let rect = stableNotificationRect(timeout: tapped ? 8 : 25) else { break }
            let bounds = springboard.frame
            guard bounds.contains(rect) else { break }
            screenCoordinate(CGPoint(x: rect.midX, y: rect.midY), in: bounds).tap()
            tapped = true
            if tapVisibleOpen(near: rect, in: bounds) { break }
            if app.wait(for: .runningForeground, timeout: 2) { break }
        }
        XCTAssertTrue(tapped, "The exact delivered notification must be stable in Notification Center.")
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
