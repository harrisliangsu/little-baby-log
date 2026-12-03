import XCTest

final class ChatDataFlowUITests: XCTestCase {
    func testOfflineRecordQueryAndConversationReopen() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lbl-ui-reset", "-lblSeedHistory", "-lbl-language", "zh-Hans", "-lbl-show-chat"]
        app.launch()
        let input = app.descendants(matching: .any)["ai-chat-input"].firstMatch
        let send = app.buttons["ai-chat-send"]
        func sendMessage(_ message: String) {
            XCTAssertTrue(input.waitForExistence(timeout: 12))
            XCTAssertTrue(input.isHittable)
            input.tap()
            input.typeText(message)
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }
        func textContaining(_ needle: String) -> XCUIElement {
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", needle)).firstMatch
        }
        func capture(_ title: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = title
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let original = "How many water records today"
        sendMessage("log directly water 123 ml")
        XCTAssertTrue(textContaining("已记录。").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ai-consent-send"].exists)
        sendMessage(original)
        XCTAssertTrue(textContaining("共 1 条记录").waitForExistence(timeout: 8))
        sendMessage("total water today")
        XCTAssertTrue(textContaining("1次 123 ml").waitForExistence(timeout: 8))
        sendMessage("今天奶粉超过100ml的有几次？")
        XCTAssertTrue(textContaining("暂不支持按数值筛选").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ai-consent-send"].exists)
        sendMessage("log formula 90 ml")
        let review = app.buttons["chat-record-review"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        capture("chat-offline-review-card")
        review.tap()
        let log = app.buttons["save-entry"]
        XCTAssertTrue(log.waitForExistence(timeout: 8))
        XCTAssertEqual(log.label, "记录")
        capture("chat-record-form")
        app.navigationBars.buttons["取消"].tap()

        let history = app.buttons["chat-history-button"]
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        history.tap()
        let fresh = app.buttons["chat-history-new"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 8))
        fresh.tap()
        XCTAssertFalse(app.staticTexts[original].exists)
        sendMessage("show latest temperature")
        app.terminate()

        // No reset on relaunch: both conversations must still be available.
        app.launchArguments = ["-lbl-language", "zh-Hans", "-lbl-show-chat"]
        app.launch()
        XCTAssertTrue(history.waitForExistence(timeout: 12))
        history.tap()
        let sessions = app.buttons.matching(identifier: "chat-history-select")
        XCTAssertTrue(sessions.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(sessions.count, 2)
        capture("chat-conversation-history")
        let first = sessions.containing(NSPredicate(format: "label CONTAINS %@", "log directly water 123 ml")).firstMatch
        XCTAssertTrue(first.exists)
        first.tap()
        XCTAssertTrue(app.staticTexts[original].waitForExistence(timeout: 8)
                      || app.staticTexts["log directly water 123 ml"].exists)
        #else
        throw XCTSkip("Offline chat flows use only an isolated, seeded simulator.")
        #endif
    }
}
