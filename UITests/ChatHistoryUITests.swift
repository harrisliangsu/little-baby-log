import XCTest

final class ChatHistoryUITests: XCTestCase {
    func testReopenNamedChatAfterRelaunchWithoutSendingAnything() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-lblSeedHistory", "-lbl-show-chat"]
        app.launch()
        let field = app.descendants(matching: .any)["ai-chat-input"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 25))
        field.tap()
        field.typeText("History fixture one")
        app.buttons["ai-chat-send"].tap()
        XCTAssertTrue(app.staticTexts["History fixture one"].firstMatch.waitForExistence(timeout: 6))
        let history = app.buttons["chat-history-button"]
        history.tap()
        let options = app.buttons["chat-history-options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 6))
        options.tap()
        app.buttons["重命名"].tap()
        let rename = app.alerts.textFields.firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 6))
        // The default title is already populated. Appending keeps this gesture independent of clear-button style.
        rename.tap()
        rename.typeText(" named")
        app.alerts.buttons["完成"].tap()
        let newChat = app.buttons["chat-history-new"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6))
        newChat.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["History fixture one"].exists)
        app.terminate()
        app.launchArguments = ["-lbl-language", "zh-Hans", "-lbl-show-chat"]
        app.launch()
        XCTAssertTrue(history.waitForExistence(timeout: 25))
        history.tap()
        let saved = app.buttons.matching(identifier: "chat-history-select")
            .matching(NSPredicate(format: "label CONTAINS %@", "named")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "chat-history-relaunch"; image.lifetime = .keepAlways; add(image)
        saved.tap()
        XCTAssertTrue(app.staticTexts["History fixture one"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.progressIndicators.firstMatch.exists)
    }
}
