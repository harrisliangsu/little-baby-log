import XCTest

final class GrowthCurveUITests: XCTestCase {
    func testAddGrowthFromCurveThenOpenSavedRecord() {
        let app = XCUIApplication()
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()
        let name = app.textFields["baby-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Growth test")
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        let start = app.buttons["start-tracking"]
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        start.tap()
        let trends = app.buttons["dock-trends"]
        XCTAssertTrue(trends.waitForExistence(timeout: 8))
        trends.tap()
        let open = app.buttons["growth-curve-link"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let plus = app.buttons["growth-add"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap()
        let length = app.textFields["growth-length"]
        XCTAssertTrue(length.waitForExistence(timeout: 5))
        for _ in 0..<3 where !length.isHittable { app.swipeUp() }
        XCTAssertTrue(length.isHittable)
        length.tap()
        length.typeText("62")
        let save = app.buttons["save-entry"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        if !save.isHittable && app.keyboards.firstMatch.exists { app.swipeDown() }
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 8))
        let chartShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        chartShot.name = "audit-growth-curve-with-length-record"
        chartShot.lifetime = .keepAlways
        add(chartShot)
        let record = app.buttons["growth-record"].firstMatch
        for _ in 0..<3 where !record.isHittable { app.swipeUp() }
        XCTAssertTrue(record.isHittable)
        XCTAssertTrue(record.label.contains("62"))
        record.tap()
        XCTAssertTrue(length.waitForExistence(timeout: 5))
        XCTAssertEqual(length.value as? String, "62")
    }
}
