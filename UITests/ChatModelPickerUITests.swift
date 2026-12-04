import XCTest

final class ChatModelPickerUITests: XCTestCase {
    func testChooseModelAndDepthFromChatAndRestoreAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-lblSeedHistory", "-lbl-show-chat"]
        app.launch()
        let options = app.buttons["chat-model-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 25))
        options.tap()

        // Keep AI disabled and save only a simulator fixture, never verify or send a message.
        let configure = app.buttons["chat-provider-settings"]
        XCTAssertTrue(configure.waitForExistence(timeout: 8))
        configure.tap()
        app.buttons["add-provider"].tap()
        app.buttons["provider-deepseek"].tap()
        let key = app.secureTextFields["ai-key-field"]
        XCTAssertTrue(key.waitForExistence(timeout: 8))
        key.tap()
        key.typeText("fixture-model-picker")
        app.buttons["ai-save-key"].tap()
        XCTAssertTrue(app.buttons["add-provider"].waitForExistence(timeout: 8))
        app.navigationBars["AI 助手"].buttons.element(boundBy: 0).tap()

        let model = app.buttons["chat-model-picker"]
        XCTAssertTrue(model.waitForExistence(timeout: 8))
        model.tap()
        app.buttons["V4 Pro"].tap()
        let depth = app.buttons["chat-thinking-picker"]
        depth.tap()
        app.buttons["最高"].tap()
        app.buttons["chat-model-done"].tap()
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = ["-lbl-language", "zh-Hans", "-lbl-show-chat"]
        app.launch()
        XCTAssertTrue(options.waitForExistence(timeout: 25))
        options.tap()
        XCTAssertTrue(model.waitForExistence(timeout: 8))
        XCTAssertTrue((model.label + (model.value as? String ?? "")).contains("V4 Pro"))
        XCTAssertTrue((depth.label + (depth.value as? String ?? "")).contains("最高"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "chat-model-depth-persisted"; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}
