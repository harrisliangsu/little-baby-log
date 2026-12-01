import XCTest

final class AIProviderVerificationUITests: XCTestCase {
    func testSavedProviderShowsVerificationWithoutAutomaticallySending() {
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()

        let name = app.textFields["baby-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Verification Test")
        let start = app.buttons["start-tracking"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        let landing = start.isHittable ? start : app.buttons["start-tracking-key"]
        XCTAssertTrue(landing.waitForExistence(timeout: 4))
        landing.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 8))

        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        let assistant = app.descendants(matching: .any)["settings-assistant"]
        XCTAssertTrue(assistant.waitForExistence(timeout: 6))
        assistant.tap()

        let enabled = app.switches["ai-enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        XCTAssertEqual(enabled.value as? String, "0")
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        app.buttons["add-provider"].tap()
        app.buttons["provider-deepseek"].tap()
        let key = app.secureTextFields["ai-key-field"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("test-fixture-not-a-real-token")
        app.buttons["ai-save-key"].tap()

        let verify = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "provider-verify-")
        ).firstMatch
        let status = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "provider-status-")
        ).firstMatch
        XCTAssertTrue(verify.waitForExistence(timeout: 6))
        XCTAssertTrue(verify.isEnabled)
        XCTAssertEqual(verify.label, "验证连接")
        XCTAssertTrue(status.label.contains("未验证"))

        keepScreenshot(app, name: "review-ai-provider-unverified")
        verify.tap()
        let confirm = app.buttons["ai-consent-send"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Return json {\"ok\":true}."].exists)
        keepScreenshot(app, name: "review-ai-provider-verification-consent")
        // A synthetic key and Cancel exercise the UI without contacting the provider.
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(verify.isEnabled)
        XCTAssertTrue(status.label.contains("未验证"))
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        XCTAssertFalse(verify.isEnabled)
    }

    private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
