import UIKit
import XCTest

/// Simulator smoke test: create a baby, log formula, diapers, sleep, and nursing,
/// relaunch, and check the widget snapshot the extension reads.
final class SmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testLogPersistAndWidgetSnapshot() throws {
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()
        shot("01-launch")

        createBabyNamed("Beibei")

        let formula = element("summary-formula")
        XCTAssertTrue(formula.waitForExistence(timeout: 8))
        XCTAssertTrue(formula.label.contains("还没有"))
        XCTAssertFalse(app.staticTexts["回顾"].exists)
        XCTAssertFalse(app.staticTexts["时间线"].exists)
        XCTAssertGreaterThanOrEqual(app.buttons["add-formula"].frame.height, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["add-wet"].frame.height, 44)
        shot("02-empty-cards")

        openWidgetPreview()
        let emptyWidget = element("widget-summary")
        XCTAssertTrue(emptyWidget.waitForExistence(timeout: 8))
        XCTAssertTrue(emptyWidget.label.contains("还没有记录") || emptyWidget.label.contains("奶粉0次"))
        let emptyFace = element("widget-face-small")
        XCTAssertTrue(emptyFace.waitForExistence(timeout: 4))
        XCTAssertTrue(emptyFace.label.contains("还没有"))
        assertPreviewChrome(title: "小组件", done: "完成")
        shot("03-widget-empty")
        closeWidgetPreview()

        logFormula(millilitres: "120")
        saveCurrentForm("add-wet")
        logStoolDetails()
        saveCurrentForm("add-diaper-change")
        saveCurrentForm("add-sleep")
        app.swipeDown()
        app.swipeDown()
        logNursing()

        XCTAssertTrue(formula.label.contains("120"))
        let formulaParts = formula.label.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertGreaterThanOrEqual(formulaParts.count, 3)
        if formulaParts.count >= 3 {
            XCTAssertTrue(loggedAge(formulaParts[1]), "Last recorded time precedes the amount")
            XCTAssertTrue(formulaParts[2].contains("120"))
        }
        XCTAssertFalse(formula.label.contains("今日"))
        XCTAssertTrue(loggedAge(element("summary-wet").label), "wet card stayed \(element("summary-wet").label) \(saveTrace)")
        XCTAssertTrue(loggedAge(element("summary-dirty").label), "dirty card stayed \(element("summary-dirty").label) \(saveTrace)")
        XCTAssertTrue(element("summary-dirty").label.contains("量中等"))
        XCTAssertTrue(element("summary-dirty").label.contains("糊状"))
        XCTAssertTrue(element("summary-dirty").label.contains("黄色"))
        XCTAssertTrue(loggedAge(element("summary-change").label), "change card stayed \(element("summary-change").label) \(saveTrace)")
        let breast = element("summary-breast")
        let showedDuration = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "1分钟"),
            object: breast
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [showedDuration], timeout: 4),
            .completed,
            "breast card stayed \(breast.label) \(saveTrace)"
        )
        let sleep = requireSleepCard()
        XCTAssertTrue(loggedAge(sleep.label), "sleep card stayed \(sleep.label) \(saveTrace)")
        XCTAssertFalse(sleep.label.contains("还没有"), "sleep card stayed \(sleep.label)")
        shot("04-after-logging")

        openWidgetPreview()
        let widget = element("widget-summary")
        XCTAssertTrue(widget.waitForExistence(timeout: 8))
        XCTAssertTrue(widget.label.contains("奶粉1次"))
        XCTAssertTrue(widget.label.contains("120"))
        XCTAssertTrue(widget.label.contains("24小时"))
        XCTAssertTrue(widget.label.contains("小便1"))
        XCTAssertTrue(widget.label.contains("睡眠1"))
        let mediumFace = element("widget-face-medium")
        XCTAssertTrue(mediumFace.waitForExistence(timeout: 4))
        XCTAssertTrue(mediumFace.label.contains("今日"))
        XCTAssertTrue(mediumFace.label.contains("120"))
        XCTAssertTrue(mediumFace.label.contains("小便"))
        XCTAssertFalse(mediumFace.label.contains("formula"))
        XCTAssertFalse(mediumFace.label.contains("ago"))
        XCTAssertFalse(mediumFace.label.contains("Next feed"))
        let sized = element("widget-face-check")
        XCTAssertTrue(sized.waitForExistence(timeout: 4))
        XCTAssertTrue(sized.label.contains("距上次"))
        XCTAssertFalse(sized.label.contains("…"))
        XCTAssertFalse(sized.label.contains("formula"))
        shot("05-widget-filled")
        closeWidgetPreview()

        relaunchFromHomeScreen()

        let kept = element("summary-formula")
        // SpringBoard can mark the process foreground while SwiftUI is still cold-starting.
        XCTAssertTrue(kept.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(kept.label.contains("120"))
        XCTAssertTrue(loggedAge(element("summary-wet").label))
        let sleepKept = requireSleepCard()
        XCTAssertFalse(sleepKept.label.contains("还没有"), "sleep card stayed \(sleepKept.label)")
        XCTAssertTrue(loggedAge(sleepKept.label), "sleep card stayed \(sleepKept.label)")
        shot("06-after-relaunch")

        openWidgetPreview()
        let again = element("widget-summary")
        XCTAssertTrue(again.waitForExistence(timeout: 8))
        XCTAssertTrue(again.label.contains("奶粉1次"))
        XCTAssertTrue(again.label.contains("120"))
        shot("07-widget-after-relaunch")
        closeWidgetPreview()

        app.buttons["summary-formula"].tap()
        let total = element("timeline-total")
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        XCTAssertTrue(total.label.contains("120"))
        XCTAssertTrue(total.label.contains("1次"))
        shot("09-timeline")
        app.navigationBars.buttons["Beibei"].tap()
        requireAppearance("dark", settingsTab: "设置", homeTab: "今天", name: "12-zh-home-dark")
        requireAppearance("light", settingsTab: "设置", homeTab: "今天", name: "11-home-light")

        returnToSettingsHub(tabTitle: "设置")
        let languageModule = app.descendants(matching: .any)["settings-module-language"]
        XCTAssertTrue(languageModule.waitForExistence(timeout: 4), "settings-module-language")
        languageModule.tap()
        let languagePicker = app.buttons["app-language"]
        for _ in 0..<6 where !languagePicker.exists {
            app.swipeDown()
        }
        XCTAssertTrue(languagePicker.waitForExistence(timeout: 6))
        languagePicker.tap()
        let english = app.buttons["英文"]
        XCTAssertTrue(english.waitForExistence(timeout: 4))
        english.tap()
        if tab("Today").waitForExistence(timeout: 4) {
            tab("Today").tap()
        }
        let englishHome = element("summary-formula")
        XCTAssertTrue(englishHome.waitForExistence(timeout: 6))
        XCTAssertTrue(englishHome.label.contains("Formula") || englishHome.label.contains("Last"))
        assertEnglishClock()
        captureCheckedAppearance("light", name: "16-english-home")
        openWidgetPreview()
        let englishWidget = element("widget-summary")
        XCTAssertTrue(englishWidget.waitForExistence(timeout: 8))
        XCTAssertTrue(englishWidget.label.contains("Formula") || englishWidget.label.contains("Last feed"))
        let englishFace = element("widget-face-small")
        XCTAssertTrue(englishFace.waitForExistence(timeout: 4))
        XCTAssertTrue(englishFace.label.contains("Formula") || englishFace.label.contains("Since last"))
        XCTAssertFalse(englishFace.label.contains("奶粉"))
        XCTAssertFalse(englishFace.label.contains("距上次"))
        assertPreviewChrome(title: "Widget", done: "Done")
        shot("18-english-widget")
        closeWidgetPreview()
        requireAppearance("dark", settingsTab: "Settings", homeTab: "Today", name: "17-english-dark")
        assertEnglishClock()
    }

    /// Changes Appearance in Settings, then refuses the screenshot unless the resolved scheme and the pixels agree.
    private func requireAppearance(_ expected: String, settingsTab: String, homeTab: String, name: String) {
        returnToSettingsHub(tabTitle: settingsTab)
        let appearanceModule = app.descendants(matching: .any)["settings-module-appearance"]
        XCTAssertTrue(appearanceModule.waitForExistence(timeout: 4), "settings-module-appearance")
        appearanceModule.tap()
        let option = appearanceControl(expected, chinese: settingsTab == "设置")
        for _ in 0..<8 where !option.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(option.waitForExistence(timeout: 4), "Appearance option \(expected) was not on screen")
        option.tap()
        let probe = app.descendants(matching: .any)["appearance-scheme"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 8), .completed, "appearance stayed \(probe.label) after choosing \(expected)")
        assertRendered(expected, name: "\(name)-page")
        XCTAssertEqual(app.descendants(matching: .any)["appearance-\(expected)"].value as? String, "selected")
        XCTAssertEqual(app.descendants(matching: .any)["style-classic"].value as? String, "selected")
        XCTAssertEqual(app.descendants(matching: .any)["style-liquidGlass"].value as? String, "unselected")
        let style = app.descendants(matching: .any)["style-applied"]
        XCTAssertEqual(style.label, "classic")
        if name == "review-25-today-dark" {
            shot("review-26-appearance-groups")
            app.descendants(matching: .any)["style-liquidGlass"].tap()
            let glass = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "liquidGlass"), object: style)
            XCTAssertEqual(XCTWaiter().wait(for: [glass], timeout: 8), .completed, "style stayed \(style.label)")
            XCTAssertEqual(probe.label, expected, "style changed the appearance")
            XCTAssertEqual(app.descendants(matching: .any)["appearance-\(expected)"].value as? String, "selected")
            shot("review-27-liquid-glass")
            app.descendants(matching: .any)["style-classic"].tap()
            let classic = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "classic"), object: style)
            XCTAssertEqual(XCTWaiter().wait(for: [classic], timeout: 8), .completed, "style stayed \(style.label)")
        }
        popNavigation(hub: settingsTab)
        let hub = app.descendants(matching: .any)["appearance-scheme"]
        let still = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: hub)
        XCTAssertEqual(XCTWaiter().wait(for: [still], timeout: 4), .completed, "settings hub stayed \(hub.label)")
        assertRendered(expected, name: "\(name)-settings")
        tab(homeTab).tap()
        captureCheckedAppearance(expected, name: name)
    }

    private func appearanceControl(_ expected: String, chinese: Bool) -> XCUIElement {
        let identified = app.descendants(matching: .any)["appearance-\(expected)"]
        if identified.exists { return identified }
        let label: String
        if expected == "dark" {
            label = chinese ? "深色" : "Dark"
        } else {
            label = chinese ? "浅色" : "Light"
        }
        return app.buttons[label]
    }

    private func assertRendered(_ expected: String, name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let luma = averageLuminance(screenshot.image)
        if expected == "dark" {
            XCTAssertLessThan(luma, 0.45, "\(name) luminance \(luma) is still light")
        } else {
            XCTAssertGreaterThan(luma, 0.55, "\(name) luminance \(luma) is still dark")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func captureCheckedAppearance(_ expected: String, name: String) {
        let probe = app.descendants(matching: .any)["appearance-scheme"]
        XCTAssertTrue(probe.waitForExistence(timeout: 4))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 8), .completed, "appearance stayed \(probe.label)")
        let screenshot = XCUIScreen.main.screenshot()
        let luma = averageLuminance(screenshot.image)
        if expected == "dark" {
            XCTAssertLessThan(luma, 0.45, "\(name) luminance \(luma) is still a light screen")
        } else {
            XCTAssertGreaterThan(luma, 0.60, "\(name) luminance \(luma) is still a dark screen")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertEnglishClock() {
        let since = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'ago' OR label CONTAINS 'Just now' OR label BEGINSWITH 'Since '")).firstMatch
        XCTAssertTrue(since.waitForExistence(timeout: 6))
        XCTAssertFalse(since.label.contains("上午") || since.label.contains("下午"))
        XCTAssertFalse(since.label.contains("分钟前"))
    }

    private func assertPreviewChrome(title: String, done: String) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 4) || app.navigationBars[title].exists)
        XCTAssertTrue(app.buttons[done].waitForExistence(timeout: 4))
    }

    private func averageLuminance(_ image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 1 }
        let width = 24
        let height = 24
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 1 }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0
        let count = width * height
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = Double(pixels[index]) / 255
            let green = Double(pixels[index + 1]) / 255
            let blue = Double(pixels[index + 2]) / 255
            sum += 0.2126 * red + 0.7152 * green + 0.0722 * blue
        }
        return sum / Double(count)
    }

    /// Adds 宝宝小记 from the widget gallery and checks a real record appears on the Home Screen.
    /// The CI simulator's SpringBoard gallery is often empty, including system widgets.
    /// This check is manual. It does not gate a TestFlight upload. Set LBL_HOME_SCREEN_WIDGET=1 to run it.
    func testAddHomeScreenWidget() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["LBL_HOME_SCREEN_WIDGET"] == "1",
            "Home Screen widget gallery check is manual. The CI simulator gallery is unstable and does not gate release."
        )
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        // WidgetKit often omits the extension from the gallery until the app has been open.
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        app.terminate()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.activate()
        let icon = springboard.icons["宝宝小记"]
        XCTAssertTrue(icon.waitForExistence(timeout: 15))

        let wallpaper = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        wallpaper.press(forDuration: 1.2)
        let edit = requireControl(springboard, labels: ["Edit", "编辑"], shot: "14-edit-mode")
        edit.tap()
        let addGallery = requireControl(springboard, labels: ["Add Widget", "添加小组件"], shot: "14-edit-menu")
        addGallery.tap()
        shotSpringboard("14-widget-gallery")

        func findWidget(_ name: String, matching size: (CGRect) -> Bool) throws -> XCUIElement {
            // SpringBoard can return to the first page after placing a widget.
            // Locate the real app widget (not its icon or an Apple widget)
            // across the adjacent pages before asserting its content or tapping.
            for direction in [0, -1, -1, 1, 1, 1, -1, -1] {
                if direction == -1 { springboard.swipeLeft() }
                if direction == 1 { springboard.swipeRight() }
                let deadline = Date().addingTimeInterval(3)
                repeat {
                    if let found = widget(on: springboard, matching: size) { return found }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                } while Date() < deadline
            }
            attachTree(name, springboard)
            shotSpringboard(name)
            return try XCTUnwrap(nil as XCUIElement?, "No installed \(name) widget found on the Home Screen.")
        }
        let smallSize: (CGRect) -> Bool = { $0.width > 120 && $0.width < 210 && $0.height < 230 }
        let mediumSize: (CGRect) -> Bool = { $0.width >= 210 && $0.height < 260 }

        addGalleryWidget(springboard, query: "宝宝小记", choice: "宝宝小记", swipes: 0)
        finishEditing(springboard)
        _ = try findWidget("15-small-locate-empty", matching: smallSize)
        shotSpringboard("15-small-before-empty-assertion")
        assertEmptyWidget(springboard)

        openWidgetGallery(springboard)
        addGalleryWidget(springboard, query: "宝宝小记", choice: "宝宝小记", swipes: 1)
        finishEditing(springboard)
        _ = try findWidget("15-medium-locate-empty", matching: mediumSize)
        shotSpringboard("15-medium-empty")

        let appIcon = try XCTUnwrap(homeAppIcon(springboard),
                                      "The app icon was not separate from the widget.\n\(widgetFrameText(springboard))")
        appIcon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        if app.textFields["baby-name"].waitForExistence(timeout: 4) {
            createBabyNamed("Beibei")
        }
        logFormula(millilitres: "120")
        saveCurrentForm("add-wet")
        app.terminate()
        springboard.activate()

        let small = try findWidget("15-small-locate-populated", matching: smallSize)
        let updated = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '120'")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 25), "The small widget did not show the 120 ml record.")
        shotSpringboard("15-small-populated")
        XCTAssertEqual(app.state, .notRunning)
        small.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        XCTAssertTrue(element("composer-card").waitForExistence(timeout: 12))
        XCTAssertEqual(element("composer-card").label, "formula")
        XCTAssertTrue(element("composer-baby").label.contains("Beibei"))
        XCTAssertTrue(app.buttons["save-entry"].exists)
        shot("15-small-tap-formula")
        app.buttons["取消"].tap()

        app.terminate()
        springboard.activate()
        let medium = try findWidget("15-medium-locate-populated", matching: mediumSize)
        let peeButton = springboard.buttons.matching(NSPredicate(format: "label CONTAINS '小便'")).firstMatch
        let peeVisible = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '小便'")).firstMatch
        XCTAssertTrue(peeVisible.waitForExistence(timeout: 20), "The medium widget must show 小便.")
        let frame = medium.frame
        XCTAssertTrue(frame.contains(CGPoint(x: peeVisible.frame.midX, y: peeVisible.frame.midY)),
                      "The 小便 label must belong to the medium widget being tapped.")
        XCUIDevice.shared.appearance = .dark
        shotSpringboard("15-widget-dark")
        XCUIDevice.shared.appearance = .light
        shotSpringboard("15-medium-before-wet-tap")
        XCTAssertEqual(app.state, .notRunning)
        if peeButton.exists, frame.contains(CGPoint(x: peeButton.frame.midX, y: peeButton.frame.midY)) {
            peeButton.tap()
        } else {
            let target = peeVisible.frame
            medium.coordinate(withNormalizedOffset: CGVector(
                dx: (target.midX - frame.minX) / frame.width,
                dy: (target.midY - frame.minY) / frame.height
            )).tap()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        XCTAssertTrue(element("composer-card").waitForExistence(timeout: 12))
        XCTAssertEqual(element("composer-card").label, "wet")
        XCTAssertTrue(element("composer-baby").label.contains("Beibei"))
        XCTAssertTrue(app.buttons["save-entry"].exists)
        shot("15-medium-tap-wet")
        app.buttons["取消"].tap()

        let formula = element("summary-formula")
        XCTAssertTrue(formula.waitForExistence(timeout: 8))
        XCTAssertTrue(formula.label.contains("120"))
        XCTAssertTrue(loggedAge(element("summary-wet").label))
        XCTAssertFalse(element("summary-wet").label.contains("2次"))
    }

    private func openWidgetGallery(_ springboard: XCUIApplication) {
        if springboard.buttons["Edit"].exists || springboard.buttons["编辑"].exists {
            requireControl(springboard, labels: ["Edit", "编辑"], shot: "14-edit-mode-again").tap()
        } else {
            let wallpaper = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            wallpaper.press(forDuration: 1.2)
            requireControl(springboard, labels: ["Edit", "编辑"], shot: "14-edit-mode-again").tap()
        }
        requireControl(springboard, labels: ["Add Widget", "添加小组件"], shot: "14-edit-menu-again").tap()
    }

    private func addGalleryWidget(_ springboard: XCUIApplication, query: String, choice: String, swipes: Int = 0) {
        func listed(_ name: String) -> XCUIElement {
            springboard.cells.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        }
        var match = listed(choice)
        if !match.waitForExistence(timeout: 4) {
            waitForGalleryEntries(springboard)
            let search = springboard.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 8), "Widget gallery did not show a search field.\n\(visibleControls(springboard))")
            searchForWidget(springboard, search: search, query: query)
            match = listed(choice)
            if !match.waitForExistence(timeout: 8) {
                if springboard.buttons["Clear text"].exists { springboard.buttons["Clear text"].tap() }
                searchForWidget(springboard, search: search, query: "LittleBabyLog")
                match = listed("LittleBabyLog")
                if !match.exists { match = listed(choice) }
            }
            XCTAssertTrue(match.waitForExistence(timeout: 12), "Gallery has no \(choice).\n\(visibleControls(springboard))")
        }
        match.tap()
        selectGallerySize(springboard, swipes: swipes)
        let confirm = requireControl(springboard, labels: ["Add Widget", "添加小组件"], shot: "14-gallery-\(query)")
        confirm.tap()
    }

    /// The gallery sheet can open blank. Searching then stays on "No Results" for every widget, including the system's.
    /// Close it and open it again once the list has had a chance to load.
    private func waitForGalleryEntries(_ springboard: XCUIApplication) {
        if springboard.cells.firstMatch.waitForExistence(timeout: 8) { return }
        let lower = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        lower.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        if springboard.cells.firstMatch.waitForExistence(timeout: 4) { return }
        _ = tapControl(springboard, labels: ["Close", "Done", "完成"], timeout: 2)
        if springboard.buttons["Edit"].waitForExistence(timeout: 3) || springboard.buttons["编辑"].exists {
            _ = tapControl(springboard, labels: ["Edit", "编辑"], timeout: 3)
        } else {
            let wallpaper = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            wallpaper.press(forDuration: 1.2)
            _ = tapControl(springboard, labels: ["Edit", "编辑"], timeout: 4)
        }
        _ = tapControl(springboard, labels: ["Add Widget", "添加小组件"], timeout: 6)
        _ = springboard.cells.firstMatch.waitForExistence(timeout: 12)
    }

    private func searchForWidget(_ springboard: XCUIApplication, search: XCUIElement, query: String) {
        search.tap()
        search.typeText(query)
        _ = tapControl(springboard, labels: ["search", "Search", "搜索"], timeout: 2)
    }

    /// Small is the gallery's first page. Medium and large are the next pages, or a size button when one is exposed.
    private func selectGallerySize(_ springboard: XCUIApplication, swipes: Int) {
        let labels: [String]
        switch swipes {
        case 1: labels = ["Medium", "中号"]
        case 2: labels = ["Large", "大号"]
        default: return
        }
        if tapControl(springboard, labels: labels, timeout: 2) { return }
        let preview = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.36))
        let aside = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.36))
        for _ in 0..<swipes {
            preview.press(forDuration: 0.08, thenDragTo: aside)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
    }

    private func finishEditing(_ springboard: XCUIApplication) {
        _ = tapControl(springboard, labels: ["Done", "完成"], timeout: 4)
    }

    private func assertEmptyWidget(_ springboard: XCUIApplication) {
        let empty = springboard.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS '还没有记录' OR label CONTAINS '打开宝宝小记' OR label CONTAINS 'Nothing logged yet' OR label CONTAINS '还没有'")
        ).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 20), "The Home Screen widget is blank. Empty data must show the empty-state words, not only the name under a white square.")
    }

    private func assertWidgetSizes(_ springboard: XCUIApplication) {
        var frames = widgetFrames(springboard)
        if !frames.contains(where: { $0.height > 280 }) {
            springboard.swipeLeft()
            frames = widgetFrames(springboard)
            springboard.swipeRight()
        }
        attachText("15-widget-frames", frames.map { "\($0.width)x\($0.height)" }.joined(separator: "\n"))
        XCTAssertTrue(frames.contains { $0.width >= 210 && $0.height < 280 }, "Medium widget was not on the Home Screen.\n\(widgetFrameText(springboard))")
        XCTAssertTrue(frames.contains { $0.height > 280 }, "Large widget was not on the Home Screen.\n\(widgetFrameText(springboard))")
    }

    /// The app icon shares the widget's name. Off-screen copies report a zero frame and are not tappable.
    private func homeAppIcon(_ springboard: XCUIApplication) -> XCUIElement? {
        func match() -> XCUIElement? {
            let named = springboard.icons.matching(NSPredicate(format: "label == %@", "宝宝小记"))
            for index in 0..<min(named.count, 8) {
                let element = named.element(boundBy: index)
                let frame = element.frame
                guard element.exists, element.isHittable else { continue }
                guard frame.width > 44, frame.width < 120, frame.height > 44 else { continue }
                return element
            }
            return nil
        }
        if let found = match() { return found }
        springboard.swipeLeft()
        if let found = match() { return found }
        springboard.swipeRight()
        springboard.swipeRight()
        return match()
    }

    private func widget(on springboard: XCUIApplication, matching matches: (CGRect) -> Bool) -> XCUIElement? {
        let named = springboard.icons.matching(NSPredicate(format: "label CONTAINS %@", "宝宝小记"))
        for index in 0..<min(named.count, 8) {
            let element = named.element(boundBy: index)
            guard element.exists, element.isHittable, matches(element.frame) else { continue }
            return element
        }
        return nil
    }

    private func widgetFrames(_ springboard: XCUIApplication) -> [CGRect] {
        let named = springboard.icons.matching(NSPredicate(format: "label CONTAINS %@", "宝宝小记"))
        var frames: [CGRect] = []
        for index in 0..<min(named.count, 6) {
            let element = named.element(boundBy: index)
            guard element.exists, element.frame.width > 120 else { continue }
            frames.append(element.frame)
        }
        return frames
    }

    private func widgetFrameText(_ springboard: XCUIApplication) -> String {
        widgetFrames(springboard).map { "\($0.width)x\($0.height)" }.joined(separator: ", ")
    }

    /// Removes the large widget we just added. Its delete badge has no name, so the
    /// badge is the small button at that widget's corner, not a badge on another icon.
    private func removeOnlyTheTestWidget(_ springboard: XCUIApplication, name: String) {
        let named = springboard.icons.matching(NSPredicate(format: "label == %@", name))
        var widget: XCUIElement?
        var width: CGFloat = 0
        for index in 0..<min(named.count, 4) {
            let element = named.element(boundBy: index)
            guard element.exists, element.frame.width > width else { continue }
            width = element.frame.width
            widget = element
        }
        guard let widget, width > 120 else {
            attachTree("15-remove-not-named", springboard)
            shotSpringboard("15-remove-not-named")
            XCTFail("Could not find a large \(name) widget to remove.")
            return
        }
        let corner = CGPoint(x: widget.frame.minX, y: widget.frame.minY)
        let badges = springboard.buttons.allElementsBoundByIndex.filter { $0.frame.width < 44 && $0.frame.height < 44 }
        let nearest = badges.min { lhs, rhs in
            hypot(lhs.frame.midX - corner.x, lhs.frame.midY - corner.y)
                < hypot(rhs.frame.midX - corner.x, rhs.frame.midY - corner.y)
        }
        guard let nearest, hypot(nearest.frame.midX - corner.x, nearest.frame.midY - corner.y) < 40 else {
            attachTree("15-remove-not-named", springboard)
            shotSpringboard("15-remove-not-named")
            XCTFail("No delete badge sits on the \(name) widget. Other icons were left alone.")
            return
        }
        nearest.tap()
        _ = tapControl(springboard, labels: ["Remove Widget", "Remove", "移除小组件", "删除小组件"], timeout: 4)
    }

    private func requireControl(_ app: XCUIApplication, labels: [String], shot name: String) -> XCUIElement {
        if let found = waitControl(app, labels: labels, timeout: 8) {
            return found
        }
        attachTree(name, app)
        shotSpringboard(name)
        XCTFail("Missing \(labels.joined(separator: " / ")).\n\(visibleControls(app))")
        return app.buttons[labels[0]]
    }

    private func tapControl(_ app: XCUIApplication, labels: [String], timeout: TimeInterval) -> Bool {
        guard let found = waitControl(app, labels: labels, timeout: timeout) else { return false }
        found.tap()
        return true
    }

    private func waitControl(_ app: XCUIApplication, labels: [String], timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for label in labels {
                let predicate = NSPredicate(format: "label CONTAINS %@", label)
                for query in [app.buttons, app.menuItems] {
                    let match = query.matching(predicate).firstMatch
                    if match.exists { return match }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return nil
    }

    private func visibleControls(_ app: XCUIApplication) -> String {
        func lines(_ query: XCUIElementQuery, _ kind: String) -> [String] {
            query.allElementsBoundByIndex.prefix(40).compactMap { element in
                let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return nil }
                return "\(kind) \(label)"
            }
        }
        return (lines(app.buttons, "button") + lines(app.menuItems, "menu") + lines(app.cells, "cell") + lines(app.searchFields, "search"))
            .joined(separator: "\n")
    }

    private func attachTree(_ name: String, _ app: XCUIApplication) {
        attachText(name, visibleControls(app))
    }

    private func attachText(_ name: String, _ body: String) {
        let attachment = XCTAttachment(data: Data(body.utf8), uniformTypeIdentifier: "public.plain-text")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func shotSpringboard(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForHomeLabel(_ app: XCUIApplication, containing needle: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let query = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", needle))
        while Date() < deadline {
            if query.firstMatch.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return query.firstMatch.exists
    }

    /// Xcode 26 times out when the test runner launches the same app a second time
    /// through the debugger. Opening the home-screen icon is a real restart.
    private func relaunchFromHomeScreen() {
        app.terminate()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.activate()
        XCTAssertTrue(springboard.icons["宝宝小记"].waitForExistence(timeout: 15))
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "08-home-screen"
        home.lifetime = .keepAlways
        add(home)
        let appIcon = homeAppIcon(springboard)
        XCTAssertNotNil(appIcon, "The app icon was not separate from the widget.")
        appIcon?.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func tap(_ identifier: String) {
        let button = app.buttons[identifier]
        XCTAssertTrue(
            scrollUntilOnScreen(button),
            "\(identifier) is not on screen frame=\(button.frame) app=\(app.frame)\n\(app.debugDescription)"
        )
        tapVisible(button)
    }

    /// Lazy rows are missing from the tree until they are scrolled in. `isHittable` fails the test on a zero frame.
    private func scrollUntilOnScreen(_ element: XCUIElement) -> Bool {
        if onScreen(element) { return true }
        for _ in 0..<8 where !onScreen(element) {
            app.swipeDown()
        }
        if !onScreen(element) {
            for _ in 0..<10 where !onScreen(element) {
                app.swipeUp()
            }
        }
        return awaitOnScreen(element)
    }

    /// One snapshot can report an empty frame for a button that is on screen. The next one usually has the real frame.
    private func awaitOnScreen(_ element: XCUIElement) -> Bool {
        if onScreen(element) { return true }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            if onScreen(element) { return true }
        }
        return false
    }

    /// Off-screen list rows stay in the tree with an invalid hit point.
    /// Other-log icons are buttons that contain the 记录 button. On the iOS 26 simulator that
    /// container sometimes reports an empty `frame` while its label is still on screen, so a
    /// single `frame` read falsely fails the review screenshots.
    private func onScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        if visibleEnough(frame) { return true }
        guard frame.width <= 8 || frame.height <= 8 else { return false }
        return nestedContentIsOnScreen(element)
    }

    private func visibleEnough(_ frame: CGRect) -> Bool {
        guard frame.width > 8, frame.height > 8 else { return false }
        let bounds = app.frame.width > 8 && app.frame.height > 8 ? app.frame : app.windows.element(boundBy: 0).frame
        guard bounds.width > 8, bounds.height > 8 else {
            return frame.minX >= -8 && frame.minY >= -8 && frame.maxX <= 1200 && frame.maxY <= 1400
        }
        let visible = frame.intersection(bounds)
        return visible.width > 8 && visible.height > 8
    }

    /// The nested 记录 button is what makes the outer icon an accessibility container.
    /// Its label (or that nested button) keeps a normal frame when the container's frame is empty.
    private func nestedContentIsOnScreen(_ element: XCUIElement) -> Bool {
        let nested = element.buttons.allElementsBoundByIndex.filter { $0.identifier != element.identifier }
        guard !nested.isEmpty else { return false }
        if nested.contains(where: { visibleEnough($0.frame) }) { return true }
        let nestedFrames = nested.map(\.frame)
        return element.staticTexts.allElementsBoundByIndex.contains { label in
            guard visibleEnough(label.frame) else { return false }
            let point = CGPoint(x: label.frame.midX, y: label.frame.midY)
            return !nestedFrames.contains { $0.contains(point) }
        }
    }

    /// Taps the icon, not the nested 记录 button, even when the container frame is empty.
    private func tapVisible(_ element: XCUIElement) {
        if visibleEnough(element.frame) {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        if let label = visibleTitle(in: element) {
            label.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        let nested = element.buttons.allElementsBoundByIndex.first {
            $0.identifier != element.identifier && visibleEnough($0.frame)
        }
        if let nested {
            // The title sits just above the nested 记录 button.
            let point = CGPoint(x: nested.frame.midX, y: nested.frame.minY - 24)
            let bounds = app.frame.width > 8 ? app.frame : app.windows.element(boundBy: 0).frame
            if bounds.contains(point) {
                let window = app.windows.element(boundBy: 0)
                let origin = window.frame.origin
                window.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: point.x - origin.x, dy: point.y - origin.y))
                    .tap()
                return
            }
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
    }

    private func visibleTitle(in element: XCUIElement) -> XCUIElement? {
        let nestedFrames = element.buttons.allElementsBoundByIndex
            .filter { $0.identifier != element.identifier }
            .map(\.frame)
        return element.staticTexts.allElementsBoundByIndex.first { label in
            guard visibleEnough(label.frame) else { return false }
            let point = CGPoint(x: label.frame.midX, y: label.frame.midY)
            return !nestedFrames.contains { $0.contains(point) }
        }
    }

    /// The bottle editor now starts with a real value, not a placeholder.
    private func replaceAmount(_ field: XCUIElement, with value: String) {
        let clear = app.buttons["bottle-amount-clear"]
        if clear.exists && clear.isHittable {
            clear.tap()
        } else {
            field.tap()
        }
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "Wait for the amount keyboard before typing.")
        // A disabled Clear node can remain in the AX tree while the field is
        // already empty. Check the field's value, not the presence of the button.
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let current = field.value as? String else { return field.value == nil }
            return current.isEmpty || current == field.placeholderValue
        }, object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 8), .completed,
                       "Clear must remove the previous amount before typing.")
        field.typeText(value)
        let exactValue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [exactValue], timeout: 6), .completed,
                       "The amount field must contain only the newly entered number.")
        XCTAssertEqual(field.value as? String, value)
    }

    private func hasExactMillilitres(_ label: String, _ value: String) -> Bool {
        let pattern = #"(?<![0-9.,])"# + NSRegularExpression.escapedPattern(for: value) + #"\s*ml\b"#
        return label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func logFormula(millilitres: String) {
        app.buttons["add-formula"].tap()
        XCTAssertFalse(app.staticTexts["备注"].exists)
        let amount = app.textFields["bottle-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(amount.frame.height, 44)
        let now = app.buttons["time-now"]
        revealFormControl(now)
        XCTAssertTrue(now.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(now.frame.height, 44)
        XCTAssertTrue(app.descendants(matching: .any)["time-heading"].waitForExistence(timeout: 4))
        let wheel = app.descendants(matching: .any)["time-wheel"]
        revealFormControl(wheel)
        XCTAssertTrue(wheel.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(wheel.frame.height, 120, "time control is still the compact picker")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "time-heading").count, 1)
        for _ in 0..<4 where !amount.isHittable { app.swipeDown() }
        XCTAssertTrue(amount.isHittable)
        XCTAssertTrue(app.staticTexts["成品奶量"].exists)
        replaceAmount(amount, with: millilitres)
        let save = tapSave("formula")
        XCTAssertTrue(save.waitForNonExistence(timeout: 4), "formula form stayed open")
        let card = element("summary-formula")
        let deadline = Date().addingTimeInterval(4)
        var label = card.label
        while !hasExactMillilitres(label, millilitres), Date() < deadline {
            label = card.label
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(hasExactMillilitres(label, millilitres), "formula card stayed \(label) \(saveTrace)")
    }

    private func saveCurrentForm(_ addIdentifier: String) {
        if addIdentifier == "add-sleep" {
            // This last row can be present in the tree but its center is behind the tab bar.
            // Bring the actual Today plus button fully into the viewport before pressing it.
            let button = app.buttons[addIdentifier]
            let viewport = app.windows.element(boundBy: 0).frame.insetBy(dx: 8, dy: 85)
            func ready() -> Bool {
                guard button.exists, button.isHittable else { return false }
                let frame = button.frame
                return frame.width >= 44 && frame.height >= 44 && viewport.contains(frame)
            }
            for _ in 0..<6 where !ready() { app.swipeUp() }
            XCTAssertTrue(ready(), "Sleep plus is not tappable in Today")
            button.tap()
        } else {
            tap(addIdentifier)
        }
        let save = tapSave(addIdentifier)
        XCTAssertTrue(save.waitForNonExistence(timeout: 4), "\(addIdentifier) form stayed open, so it was not saved")
    }

    private func loggedAge(_ label: String) -> Bool {
        label.contains("刚刚") || label.contains("分钟前") || label.contains("小时")
    }

    /// Taps start only after the field value is the full name and the button is enabled.
    /// A tap while the name is still arriving is ignored, and the welcome screen stays up.
    private func createBabyNamed(_ babyName: String) {
        let field = app.textFields["baby-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        if (field.value as? String) != babyName {
            // Target the editable text, not the trailing blank part of the row.
            let textArea = field.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
            let keyboard = app.keyboards.firstMatch
            textArea.tap()
            if !keyboard.waitForExistence(timeout: 8) {
                textArea.tap()
            }
            XCTAssertTrue(keyboard.waitForExistence(timeout: 12), "Baby name must focus before typing")
            guard keyboard.exists else { return }
            field.typeText(babyName)
        }
        let deadline = Date().addingTimeInterval(8)
        var seen = field.value as? String
        while seen != babyName, Date() < deadline {
            seen = field.value as? String
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(seen, babyName, "baby name stayed \(seen ?? "nil")")
        let giveUp = Date().addingTimeInterval(16)
        while field.exists, Date() < giveUp {
            if app.keyboards.firstMatch.exists {
                app.swipeDown()
            }
            XCTAssertEqual(field.value as? String, babyName, "name changed before start")
            let start = app.buttons["start-tracking"]
            let key = app.buttons["start-tracking-key"]
            let button = start.exists && onScreen(start) ? start : key
            XCTAssertTrue(button.waitForExistence(timeout: 2), "start missing after the name was \(field.value ?? "nil")")
            XCTAssertTrue(button.isEnabled, "start stayed disabled after the name was \(field.value ?? "nil")")
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if field.waitForNonExistence(timeout: 2) { break }
        }
        XCTAssertFalse(field.exists, "welcome stayed open after start, name \(field.value ?? "nil")")
    }

    /// Taps the save control that is actually hittable. Does not dismiss the keyboard first.
    @discardableResult
    private func tapSave(_ note: String) -> XCUIElement {
        let target = app.buttons["save-entry"]
        XCTAssertTrue(target.waitForExistence(timeout: 4), note)
        XCTAssertTrue(target.isHittable, "\(note) save is not hittable")
        XCTAssertGreaterThanOrEqual(target.frame.height, 44, note)
        target.tap()
        return target
    }

    private var saveTrace: String {
        let probe = app.descendants(matching: .any)["save-trace"]
        return probe.exists ? probe.label : "no-trace"
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Sleep is the last home card. A list drops that row from the accessibility tree while it is off screen.
    /// Scroll it back, then the caller checks the saved text. The card stays in the layout.
    private func requireSleepCard() -> XCUIElement {
        XCTAssertTrue(reveal("summary-sleep", swiping: .up), "summary-sleep was not in the Today list")
        let sleep = element("summary-sleep")
        XCTAssertTrue(sleep.waitForExistence(timeout: 4))
        return sleep
    }

    /// The dock draws the four tabs. A hidden system tab bar is only a fallback.
    private func tab(_ title: String) -> XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", title))
        if let hit = buttons.allElementsBoundByIndex.first(where: { $0.isHittable }) {
            return hit
        }
        if buttons.firstMatch.exists { return buttons.firstMatch }
        return app.tabBars.buttons[title]
    }

    /// Premise: the minute must be stored and the sheet must close. The card then shows that duration.
    /// A label that still says 还没有 means the save did not happen, not a missing accessibility string.
    private func logNursing() {
        tap("add-breast")
        let minutes = app.textFields["breast-left-minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        minutes.tap()
        minutes.typeText("1")
        let shown = minutes.value as? String ?? ""
        XCTAssertTrue(shown.contains("1"), "typed minute was not in the field: \(shown)")
        let save = tapSave("nursing")
        XCTAssertTrue(save.waitForNonExistence(timeout: 4), "nursing form stayed open, so the minute was not saved")
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 2), "nursing minute field still open")
    }

    private func openWidgetPreview() {
        let title = tab("设置").exists ? "设置" : "Settings"
        returnToSettingsHub(tabTitle: title)
        let widgets = app.descendants(matching: .any)["settings-module-widgets"]
        XCTAssertTrue(widgets.waitForExistence(timeout: 4), "settings-module-widgets")
        widgets.tap()
        let button = app.buttons["show-widget-preview"]
        for _ in 0..<5 where !button.exists { app.swipeUp() }
        XCTAssertTrue(button.waitForExistence(timeout: 4))
        button.tap()
    }

    /// Settings tabs keep the last page. Nested widget, baby, and provider screens hide the hub.
    private func returnToSettingsHub(tabTitle: String) {
        tab(tabTitle).tap()
        let hub = app.descendants(matching: .any)["settings-module-records"]
        for _ in 0..<5 {
            if hub.exists, hub.isHittable { return }
            if app.buttons["close-widget-preview"].exists {
                app.buttons["close-widget-preview"].tap()
                continue
            }
            if app.navigationBars.buttons["取消"].exists {
                app.navigationBars.buttons["取消"].tap()
                continue
            }
            if !hub.exists {
                let back = app.navigationBars.buttons.element(boundBy: 0)
                if back.exists, back.isHittable {
                    back.tap()
                    continue
                }
            }
            app.swipeDown()
        }
    }

    private func closeWidgetPreview() {
        let close = app.buttons["close-widget-preview"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        let visible = app.buttons.allElementsBoundByIndex.first { $0.identifier == "close-widget-preview" && $0.isHittable } ?? close
        visible.tap()
        if close.exists {
            _ = close.waitForNonExistence(timeout: 4)
        }
        if close.exists, close.isHittable {
            close.tap()
        }
        XCTAssertTrue(close.waitForNonExistence(timeout: 8), "widget preview stayed open")
        let today = app.buttons["dock-today"]
        XCTAssertTrue(today.waitForExistence(timeout: 4), "today dock did not return after the widget preview closed")
        today.tap()
        let formula = app.buttons["add-formula"]
        if !formula.waitForExistence(timeout: 2) {
            for _ in 0..<6 where !formula.exists {
                app.swipeDown()
            }
        }
        XCTAssertTrue(formula.waitForExistence(timeout: 4), "today did not appear after the dock tap")
    }

    func testFormulaShortcutsAndStepFollowTheLastSavedAmount() {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()
        createBabyNamed("Quick Amount")
        app.buttons["add-formula"].tap()
        let amount = app.textFields["bottle-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "60")
        for preset in [60, 90, 120, 150] {
            let shortcut = app.buttons["bottle-preset-\(preset)"]
            XCTAssertTrue(shortcut.exists)
            XCTAssertGreaterThanOrEqual(shortcut.frame.height, 44)
        }
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "历史不足")).firstMatch.exists)
        app.buttons["bottle-preset-120"].tap()
        XCTAssertEqual(amount.value as? String, "120")
        app.buttons["bottle-amount-up"].tap()
        XCTAssertEqual(amount.value as? String, "130")
        app.buttons["bottle-amount-down"].tap()
        XCTAssertEqual(amount.value as? String, "120")
        app.buttons["bottle-amount-up"].tap()
        let save = tapSave("formula shortcuts")
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        app.buttons["add-formula"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "120")
        XCTAssertTrue(app.buttons["bottle-preset-210"].exists)
    }

    func testRecordAccessoriesOpenSeparatelyAndReuseSavedNames() {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()
        createBabyNamed("Record accessories")
        func revealAccessory(_ control: XCUIElement) {
            for _ in 0..<3 where !control.isHittable { app.swipeUp() }
            for _ in 0..<3 where !control.isHittable { app.swipeDown() }
            XCTAssertTrue(control.isHittable)
        }
        openCatalogueItem("add-solids")
        let addFood = app.buttons["solids-add"]
        revealAccessory(addFood)
        XCTAssertTrue(addFood.isHittable)
        let addFrame = addFood.frame
        addFood.tap()

        let name = app.textFields["record-name-entry"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["record-name-common-0"].exists)
        shot("audit-record-add-food-sheet")
        app.buttons["record-name-cancel"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        revealAccessory(addFood)
        XCTAssertEqual(addFood.frame.midY, addFrame.midY, accuracy: 3)
        addFood.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Pear puree")
        let done = app.buttons["record-name-done"]
        XCTAssertTrue(done.isEnabled)
        done.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "solids-item-")).firstMatch.exists)

        let end = app.buttons["add-record-end"]
        revealAccessory(end)
        end.tap()
        let endDone = app.buttons["record-end-done"]
        XCTAssertTrue(endDone.waitForExistence(timeout: 6))
        shot("audit-record-end-time-sheet")
        app.buttons["record-end-cancel"].tap()
        XCTAssertTrue(endDone.waitForNonExistence(timeout: 6))
        XCTAssertTrue(tapSave("solids name").waitForNonExistence(timeout: 6))
        openCatalogueItem("add-solids")
        revealAccessory(addFood)
        addFood.tap()
        let recent = app.buttons["record-name-recent-0"]
        XCTAssertTrue(recent.waitForExistence(timeout: 6))
        XCTAssertTrue(recent.label.contains("Pear puree"))
        app.buttons["record-name-cancel"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["save-entry"].waitForNonExistence(timeout: 6))

        openCatalogueItem("add-medicine")
        let medicine = app.buttons["medicine-select"]
        revealAccessory(medicine)
        medicine.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Recorded medicine")
        done.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        XCTAssertTrue(medicine.label.contains("Recorded medicine"))
        shot("audit-record-medicine-selected")
        XCTAssertTrue(tapSave("medicine name").waitForNonExistence(timeout: 6))
    }

    func testFormulaOuncesArePersistedAsMilliliters() throws {
        app.launchArguments += ["-lbl-ui-reset", "-volumeUnit", "ounces"]
        app.launch()
        createBabyNamed("Volume test")
        app.buttons["add-formula"].tap()
        let amount = app.textFields["bottle-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["bottle-unit"].label.contains("oz"))
        replaceAmount(amount, with: "2")
        let save = tapSave("formula-ounces")
        XCTAssertTrue(save.waitForNonExistence(timeout: 4))

        app.terminate()
        app.launchArguments = ["-volumeUnit", "milliliters"]
        app.launch()
        let card = element("summary-formula")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(hasExactMillilitres(card.label, "59"), "Expected 2 oz ≈ 59 mL, got \(card.label)")
    }

    func testVaccinePanelCityAndExplicitlySavedDose() {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()
        createBabyNamed("Vaccine fixture")
        tab("趋势").tap()
        XCTAssertTrue(reveal("vaccine-panel-link", swiping: .up))
        app.buttons["vaccine-panel-link"].tap()
        let city = app.buttons["vaccine-city"]
        XCTAssertTrue(city.waitForExistence(timeout: 6))
        city.tap()
        let hangzhou = app.buttons["vaccine-city-hangzhou"]
        XCTAssertTrue(hangzhou.waitForExistence(timeout: 5))
        hangzhou.tap()
        XCTAssertTrue(city.waitForExistence(timeout: 5))
        XCTAssertTrue(city.label.contains("杭州"))
        let sortDate = app.buttons["vaccine-sort-date"]
        XCTAssertTrue(sortDate.waitForExistence(timeout: 5))
        XCTAssertEqual(sortDate.label, "参考日期")
        XCTAssertEqual(sortDate.value as? String, "从早到晚")
        let referenceRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vaccine-dose-"))
        let firstReference = referenceRows.firstMatch.identifier
        XCTAssertFalse(firstReference.isEmpty)
        sortDate.tap()
        XCTAssertEqual(sortDate.value as? String, "从晚到早")
        XCTAssertNotEqual(referenceRows.firstMatch.identifier, firstReference)
        sortDate.tap()
        XCTAssertEqual(referenceRows.firstMatch.identifier, firstReference)
        shot("audit-vaccine-city-and-planned")

        let dose = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vaccine-dose-")).firstMatch
        XCTAssertTrue(dose.waitForExistence(timeout: 5))
        dose.tap()
        let closeDetail = app.buttons["vaccine-detail-close"]
        XCTAssertTrue(closeDetail.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["vaccine-record-dose"].isHittable)
        shot("audit-vaccine-dose-reference")
        closeDetail.tap()
        XCTAssertTrue(closeDetail.waitForNonExistence(timeout: 6))
        let record = app.buttons["vaccine-log-" + String(firstReference.dropFirst("vaccine-dose-".count))]
        XCTAssertTrue(record.waitForExistence(timeout: 6))
        record.tap()
        XCTAssertTrue(app.buttons["record-vaccine-select"].waitForExistence(timeout: 6))
        XCTAssertTrue(tapSave("linked vaccine").waitForNonExistence(timeout: 6))
        app.buttons["已接种"].tap()
        let savedRow = app.buttons.matching(identifier: "vaccine-record").firstMatch
        XCTAssertTrue(savedRow.waitForExistence(timeout: 6))
        XCTAssertEqual(sortDate.label, "接种时间")
        XCTAssertTrue((savedRow.value as? String)?.contains("费用参考") == true)
        XCTAssertTrue((savedRow.value as? String)?.contains("已关联") == true)
        shot("audit-vaccine-recorded-dose")
        let addVaccine = app.buttons["vaccine-add"]
        XCTAssertTrue(addVaccine.waitForExistence(timeout: 5))
        addVaccine.tap()
        let chooser = app.buttons["record-vaccine-select"]
        revealFormControl(chooser)
        XCTAssertTrue(chooser.isHittable)
        XCTAssertTrue(chooser.label.contains("第"))
        chooser.tap()
        let firstDose = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vaccine-picker-dose-")).firstMatch
        XCTAssertTrue(firstDose.waitForExistence(timeout: 5))
        XCTAssertNotEqual(firstDose.identifier, "vaccine-picker-dose-" + String(firstReference.dropFirst("vaccine-dose-".count)))
        shot("audit-vaccine-dose-picker")
        app.buttons["vaccine-picker-cancel"].tap()
        XCTAssertTrue(chooser.waitForExistence(timeout: 5))
        app.navigationBars.buttons["取消"].tap()
    }

    func testCatalogueSavesWaterAndStopsBathTimer() {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans", "-volumeUnit", "milliliters"]
        app.launch()
        createBabyNamed("Care examples")
        openCatalogueItem("add-water")
        let increase = app.buttons["extra-water-increase"]
        for _ in 0..<4 where !increase.isHittable { app.swipeUp() }
        XCTAssertTrue(increase.isHittable)
        increase.tap()
        let water = app.textFields["extra-water"]
        XCTAssertEqual(water.value as? String, "10")
        XCTAssertTrue(tapSave("water").waitForNonExistence(timeout: 5))

        openCatalogueItem("add-bath")
        let timer = app.buttons["计时"]
        XCTAssertTrue(timer.waitForExistence(timeout: 5))
        timer.tap()
        XCTAssertTrue(tapSave("bath timer").waitForNonExistence(timeout: 5))
        let stop = app.buttons["active-timer-bath"]
        XCTAssertTrue(reveal("active-timer-bath", swiping: .down))
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 6))
        tab("历史").tap()
        let day = app.buttons.matching(identifier: "daily-summary-day").firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 6))
        day.tap()
        let entries = app.buttons.matching(identifier: "recap-entry")
        XCTAssertTrue(entries.matching(NSPredicate(format: "label CONTAINS %@", "喝水")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(entries.matching(NSPredicate(format: "label CONTAINS %@", "洗澡")).firstMatch.exists)
    }

    func testBottomOfTodayStaysInteractive() throws {
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()
        createBabyNamed("Beibei")
        XCTAssertTrue(app.buttons["add-formula"].waitForExistence(timeout: 8))

        XCTAssertFalse(app.buttons["add-solids"].exists, "secondary entries should not be scattered on Today")
        openForm("add-solids", shotName: "audit-catalog-solids", check: nil)
        tab("历史").tap()
        XCTAssertTrue(app.navigationBars["历史"].waitForExistence(timeout: 4))
        tab("今天").tap()
        openForm("add-growth", shotName: "audit-catalog-growth", check: nil)

        let voice = app.buttons["voice-log"]
        XCTAssertTrue(voice.waitForExistence(timeout: 4))
        voice.tap()
        XCTAssertTrue(app.navigationBars["AI 助手"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["voice-start"].exists)
        tab("今天").tap()
        XCTAssertTrue(reveal("add-formula", swiping: .down))
    }

    func testVoiceButtonDoesNotAskForTheMicrophoneWhenAIIsOff() throws {
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()
        createBabyNamed("Beibei")

        let voice = app.buttons["voice-log"]
        XCTAssertTrue(voice.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(voice.frame.height, 44)
        voice.tap()
        XCTAssertTrue(app.navigationBars["AI 助手"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["voice-start"].exists)
        XCTAssertFalse(app.buttons["ai-verify"].exists)
        app.buttons["add-provider"].tap()
        app.buttons["provider-deepseek"].tap()
        let keyField = app.secureTextFields["ai-key-field"]
        XCTAssertTrue(keyField.waitForExistence(timeout: 4))
        let model = app.descendants(matching: .any)["ai-model"]
        XCTAssertTrue(model.waitForExistence(timeout: 4))
        XCTAssertTrue(model.label.contains("Flash"))
        choosePicker("ai-model", option: "V4 Pro")
        waitUntil(model, contains: "V4 Pro")
        app.navigationBars.buttons["取消"].tap()
        app.buttons["add-provider"].tap()
        app.buttons["provider-kimiAI"].tap()
        XCTAssertTrue(model.waitForExistence(timeout: 4))
        waitUntil(model, contains: "K3.1 Pro")
        choosePicker("ai-model", option: "K3", exact: true)
        waitUntil(model, contains: "K3", excluding: "K3.1")
        XCTAssertTrue(tab("历史").exists)
        XCTAssertTrue(tab("趋势").exists)
        XCTAssertTrue(tab("设置").exists)
    }

    func testChatComposerStaysAboveTheKeyboard() {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-show-chat"]
        app.launch()
        createBabyNamed("Beibei")
        let field = app.descendants(matching: .any)["ai-chat-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "chat composer did not open")
        let bar = app.descendants(matching: .any)["composer-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(bar.frame.width, app.frame.width * 0.8)
        XCTAssertGreaterThanOrEqual(bar.frame.height, 52)
        shot("review-chat-composer")
        field.tap()
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 2) {
            field.tap()
        }
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
        XCTAssertLessThanOrEqual(bar.frame.maxY, keyboard.frame.minY + 8)
        shot("review-chat-keyboard")
    }

    /// Opens the screens this build can reach in the simulator and keeps a screenshot of each.
    /// A missing control fails the test. Screens that need a microphone, a real model, or SpringBoard are not opened.
    func testAppearanceRelationDetailAndOrder() {
        app.launchArguments += ["-lbl-ui-reset"]
        app.launch()
        createBabyNamed("Beibei")
        tab("设置").tap()
        let appearance = app.descendants(matching: .any)["settings-module-appearance"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 6))
        appearance.tap()
        chooseAppearance("light")
        assertRendered("light", name: "cycle-light")
        chooseAppearance("dark")
        assertRendered("dark", name: "cycle-dark")
        popNavigation()
        assertRendered("dark", name: "cycle-dark-settings")
        assertSettingsModule("settings-module-baby", title: "宝宝")
        assertSettingsModule("settings-module-records", title: "记录")
        app.descendants(matching: .any)["settings-module-baby"].tap()
        XCTAssertTrue(app.navigationBars["宝宝"].waitForExistence(timeout: 4))
        assertAddBabyIsItsOwnCard()
        app.buttons["settings-baby"].tap()
        let relation = app.buttons["caregiver-relation"]
        for _ in 0..<4 where !relation.isHittable { app.swipeUp() }
        XCTAssertTrue(relation.isHittable)
        relation.tap()
        XCTAssertTrue(app.buttons["caregiver-relation-cancel"].waitForExistence(timeout: 4))
        assertRendered("dark", name: "cycle-dark-sheet")
        app.buttons["caregiver-relation-cancel"].tap()
        XCTAssertTrue(app.buttons["caregiver-relation-cancel"].waitForNonExistence(timeout: 4))
        // The explicit dark choice must survive a cold launch while the simulated device is light.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-lbl-ui-reset" }
        app.launch()
        captureCheckedAppearance("dark", name: "cycle-dark-relaunch")
        tab("设置").tap()
        app.descendants(matching: .any)["settings-module-appearance"].tap()
        chooseAppearance("light")
        assertRendered("light", name: "cycle-light-again")
        XCTAssertEqual(app.descendants(matching: .any)["style-classic"].value as? String, "selected")
        app.descendants(matching: .any)["style-liquidGlass"].tap()
        let glass = app.descendants(matching: .any)["style-applied"]
        let glassReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "liquidGlass"), object: glass)
        XCTAssertEqual(XCTWaiter().wait(for: [glassReady], timeout: 8), .completed)
        XCTAssertEqual(app.descendants(matching: .any)["appearance-scheme"].label, "light")
        let classic = app.buttons["style-classic"]
        XCTAssertTrue(classic.isHittable)
        classic.tap()
        let classicSelected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "selected"), object: classic
        )
        let classicApplied = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "classic"), object: glass
        )
        XCTAssertEqual(XCTWaiter().wait(for: [classicSelected, classicApplied], timeout: 8), .completed)
        chooseAppearance("dark")
        chooseAppearance("system")
        let followed = app.descendants(matching: .any)["appearance-scheme"]
        let systemLight = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "light"), object: followed)
        XCTAssertEqual(XCTWaiter().wait(for: [systemLight], timeout: 8), .completed, "follow system stayed \(followed.label)")
        assertRendered("light", name: "cycle-system-light")
        popNavigation()
        app.descendants(matching: .any)["settings-module-baby"].tap()
        app.buttons["settings-baby"].tap()
        for _ in 0..<4 where !relation.isHittable { app.swipeUp() }
        XCTAssertTrue(relation.isHittable)
        relation.tap()
        app.buttons["caregiver-relation-father"].tap()
        app.buttons["caregiver-relation-save"].tap()
        let value = app.descendants(matching: .any)["caregiver-relation-value"]
        let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "爸爸"), object: value)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: 4), .completed, "relation stayed \(value.label)")
        popNavigation(hub: "宝宝")
        popNavigation()
        app.descendants(matching: .any)["settings-module-records"].tap()
        XCTAssertTrue(app.navigationBars["记录"].waitForExistence(timeout: 4))
        app.descendants(matching: .any)["settings-home-cards"].tap()
        let details = app.switches["record-details"]
        XCTAssertTrue(details.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["detail-formula"].exists)
        setSwitch(details, on: true)
        popNavigation()
        popNavigation()
        tab("今天").tap()
        XCTAssertTrue(reveal("summary-breast", swiping: .down), "today did not settle\n\(app.debugDescription)")
        XCTAssertTrue(reveal("home-cards-config", swiping: .down), "today header did not settle\n\(app.debugDescription)")
        let order = app.descendants(matching: .any)["home-card-order"]
        XCTAssertTrue(order.waitForExistence(timeout: 4))
        let before = order.label
        func dragSleep(onto identifier: String) {
            let sleep = requireSleepCard()
            let target = app.buttons[identifier]
            XCTAssertTrue(onScreen(sleep), "summary-sleep left the screen\n\(app.debugDescription)")
            XCTAssertTrue(onScreen(target), "\(identifier) is not on screen\n\(app.debugDescription)")
            let window = app.windows.element(boundBy: 0)
            let viewport = window.frame.insetBy(dx: 8, dy: 85)
            let startFrame = sleep.frame.intersection(viewport)
            let endFrame = target.frame.intersection(viewport)
            let startX = startFrame.midX
            let endY = endFrame.midY
            XCTAssertGreaterThan(startFrame.height, 16, "Not enough of the source is visible for a reliable press.")
            XCTAssertGreaterThan(endFrame.height, 16, "Not enough of the target is visible for a reliable drop.")
            XCTAssertTrue(endFrame.contains(CGPoint(x: startX, y: endY)), "Drop must land inside the target.")
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: startX - window.frame.minX, dy: startFrame.midY - window.frame.minY))
            let end = origin.withOffset(CGVector(dx: startX - window.frame.minX, dy: endY - window.frame.minY))
            start.press(forDuration: 1.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)
        }
        func neighbor(except skip: String?) -> String? {
            _ = requireSleepCard()
            return ["summary-change", "summary-dirty", "summary-wet"].first {
                $0 != skip && app.buttons[$0].isHittable &&
                    app.buttons[$0].frame.intersection(app.windows.element(boundBy: 0).frame.insetBy(dx: 8, dy: 85)).height > 16
            }
        }
        let beside = neighbor(except: nil)
        XCTAssertNotNil(beside, "no card beside sleep\n\(app.debugDescription)")
        dragSleep(onto: beside!)
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label != %@ AND label != ''", before),
            object: order
        )
        if XCTWaiter().wait(for: [moved], timeout: 2) != .completed, let other = neighbor(except: beside) {
            dragSleep(onto: other)
        }
        XCTAssertTrue(reveal("home-cards-config", swiping: .down))
        XCTAssertTrue(order.waitForExistence(timeout: 4))
        XCTAssertNotEqual(order.label, before, "order stayed \(order.label)")
        let saved = order.label
        XCTAssertTrue(reveal("summary-formula", swiping: .down))
        let formula = app.buttons["summary-formula"]
        let window = app.windows.element(boundBy: 0)
        let formulaVisible = formula.frame.intersection(window.frame.insetBy(dx: 8, dy: 85))
        XCTAssertTrue(formula.isHittable)
        XCTAssertGreaterThan(formulaVisible.height, 28)
        let hold = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: formulaVisible.midX - window.frame.minX, dy: formulaVisible.midY - window.frame.minY)
        )
        hold.press(forDuration: 0.8)
        XCTAssertEqual(order.label, saved, "stationary long press changed the order")
        XCTAssertFalse(app.navigationBars["奶粉"].exists, "long press opened the record")
        app.buttons["summary-formula"].tap()
        XCTAssertTrue(app.navigationBars["奶粉"].waitForExistence(timeout: 6))
        popNavigation(hub: "Beibei")
        relaunchFromHomeScreen()
        XCTAssertEqual(app.descendants(matching: .any)["appearance-scheme"].label, "light")
        XCTAssertEqual(app.descendants(matching: .any)["home-card-order"].label, saved)
        tab("设置").tap()
        app.descendants(matching: .any)["settings-module-baby"].tap()
        app.buttons["settings-baby"].tap()
        for _ in 0..<4 where !relation.isHittable { app.swipeUp() }
        XCTAssertEqual(app.descendants(matching: .any)["caregiver-relation-value"].label, "爸爸")
    }

    /// CI runs this only after `simctl ui appearance dark`, and only after follow-system was saved.
    /// The test bundle is an iOS target, so it cannot call simctl itself.
    func testSavedSystemModeOpensDark() {
        app.launch()
        let probe = app.descendants(matching: .any)["appearance-scheme"]
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
        let deadline = Date().addingTimeInterval(8)
        var scheme = probe.label
        while scheme != "dark", Date() < deadline {
            scheme = probe.label
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(scheme, "dark", "follow system stayed \(scheme)")
        assertRendered("dark", name: "cycle-system-dark")
        tab("设置").tap()
        let appearance = app.descendants(matching: .any)["settings-module-appearance"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 6))
        appearance.tap()
        let system = app.buttons["appearance-system"]
        XCTAssertTrue(system.waitForExistence(timeout: 6))
        XCTAssertEqual(system.value as? String, "selected", "appearance came from an override, not saved System mode")
    }

    private func chooseAppearance(_ raw: String) {
        let option = app.buttons["appearance-\(raw)"]
        XCTAssertTrue(option.waitForExistence(timeout: 4))
        // A Form may keep an accessibility entry for a row behind the navigation bar.
        // Bring the center below the bar before using the coordinate-based tap.
        func ready() -> Bool {
            option.isHittable && onScreen(option) &&
                option.frame.midY > app.navigationBars.firstMatch.frame.maxY + 8
        }
        for _ in 0..<3 where !ready() { app.swipeDown() }
        guard ready() else {
            XCTFail("Appearance row \(raw) is not tappable: \(option.debugDescription)")
            return
        }
        XCTAssertGreaterThanOrEqual(option.frame.height, 44)
        // The middle of the row is blank between the label and checkmark.
        // It is still part of the tap target.
        option.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "selected"), object: option)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 8), .completed)
        let probe = app.descendants(matching: .any)["appearance-scheme"]
        if raw != "system" {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", raw), object: probe)
            XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 8), .completed, "scheme stayed \(probe.label)")
        }
    }

    func testDailySummaryDrillsDownToSavedRecord() throws {
        app.launchArguments += ["-lbl-ui-reset", "-lbl-language", "zh-Hans"]
        app.launch()
        createBabyNamed("Daily Summary")
        logFormula(millilitres: "120")

        tab("历史").tap()
        XCTAssertTrue(app.buttons["history-add-record"].waitForExistence(timeout: 5))
        let day = app.buttons.matching(identifier: "daily-summary-day").firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 6))
        let volume = element("daily-summary-metric-bottle")
        XCTAssertTrue(volume.waitForExistence(timeout: 5))
        XCTAssertTrue(volume.label.contains("120"))
        XCTAssertTrue(volume.label.contains("1次"))
        XCTAssertLessThan(volume.frame.height, 38, "Default-size day metric is one compact data row")
        shot("audit-history-daily-summary")
        day.tap()

        let close = app.buttons["daily-summary-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let event = app.buttons.matching(identifier: "recap-entry").firstMatch
        for _ in 0..<4 where !event.isHittable { app.swipeUp() }
        XCTAssertTrue(event.isHittable)
        shot("audit-history-day-detail")
        event.tap()
        XCTAssertTrue(app.textFields["bottle-amount"].waitForExistence(timeout: 5))
        shot("audit-history-record-editor")
        app.navigationBars.buttons["取消"].tap()
        XCTAssertTrue(app.textFields["bottle-amount"].waitForNonExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        // Edit from History, then return to Today without reopening a Today editor.
        day.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        for _ in 0..<4 where !event.isHittable { app.swipeUp() }
        XCTAssertTrue(event.isHittable)
        event.tap()
        let editedAmount = app.textFields["bottle-amount"]
        XCTAssertTrue(editedAmount.waitForExistence(timeout: 5))
        revealFormControl(editedAmount)
        replaceAmount(editedAmount, with: "150")
        XCTAssertTrue(tapSave("history formula edit").waitForNonExistence(timeout: 5))
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        tab("今天").tap()
        let latestAmount = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "150"),
            object: element("summary-formula")
        )
        XCTAssertEqual(XCTWaiter.wait(for: [latestAmount], timeout: 6), .completed)

        tab("趋势").tap()
        XCTAssertFalse(app.staticTexts["今日记录"].exists)
        let info = app.buttons["trends-info"]
        XCTAssertTrue(reveal("trends-info", swiping: .up))
        info.tap()
        let infoDone = app.buttons["trends-info-done"]
        XCTAssertTrue(infoDone.waitForExistence(timeout: 6))
        infoDone.tap()
        XCTAssertTrue(infoDone.waitForNonExistence(timeout: 6))
        let metricPicker = app.buttons["trends-metric-picker"]
        XCTAssertTrue(reveal("trends-metric-picker", swiping: .up))
        metricPicker.tap()
        let bottle = app.buttons["trends-metric-bottle"]
        XCTAssertTrue(bottle.waitForExistence(timeout: 5))
        bottle.tap()
        let historyLink = app.buttons["trends-open-history-day"]
        XCTAssertTrue(reveal("trends-open-history-day", swiping: .up))
        shot("audit-trends-open-history-day")
        historyLink.tap()
        for _ in 0..<4 where !event.isHittable { app.swipeUp() }
        XCTAssertTrue(event.isHittable)
        shot("audit-trends-targeted-history")
    }

    func testReviewSurfacesLeaveScreenshots() throws {
        // Clear preview deliberately excludes CloudKit-backed stores. Keep this fixture local.
        app.launchArguments += ["-lbl-ui-reset", "-cloudSyncEnabled", "NO"]
        app.launch()
        let name = app.textFields["baby-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        shot("review-01-new-baby")
        createBabyNamed("Beibei")
        XCTAssertTrue(app.buttons["add-formula"].waitForExistence(timeout: 8))
        let icon = app.descendants(matching: .any)["icon-formula"]
        XCTAssertTrue(icon.waitForExistence(timeout: 4))
        XCTAssertLessThanOrEqual(icon.frame.width, 48)
        XCTAssertLessThanOrEqual(icon.frame.height, 48)
        shot("review-02-today")
        app.buttons["home-cards-config"].tap()
        let sleep = app.switches["home-card-sleep"]
        let breast = app.switches["home-card-breast"]
        XCTAssertTrue(sleep.waitForExistence(timeout: 4))
        XCTAssertTrue(breast.exists)
        let breastWasOn = breast.value as? String == "1"
        shot("review-02b-home-cards")
        setHomeCardSwitch(sleep, on: false)
        setHomeCardSwitch(breast, on: false)
        app.buttons["home-cards-done"].tap()
        XCTAssertTrue(app.buttons["home-cards-done"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["summary-sleep"].exists)
        let catalog = app.buttons["open-record-catalog"]
        let configure = app.buttons["home-cards-config"]
        XCTAssertTrue(catalog.waitForExistence(timeout: 4) && catalog.isHittable,
                      "Other records must be reachable from the initial Today viewport")
        XCTAssertTrue(configure.exists && configure.isHittable)
        XCTAssertLessThan(catalog.frame.midX, configure.frame.midX)
        XCTAssertEqual(catalog.frame.midY, configure.frame.midY, accuracy: 2)
        XCTAssertGreaterThanOrEqual(catalog.frame.width, 44)
        XCTAssertGreaterThanOrEqual(catalog.frame.height, 44)
        XCTAssertEqual(app.buttons.matching(identifier: "open-record-catalog").count, 1)
        XCTAssertFalse(app.buttons["add-solids"].exists)
        shot("review-02c-other-records-entry")
        catalog.tap()
        XCTAssertTrue(app.buttons["record-catalog-close"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["catalog-breast"].exists)
        XCTAssertTrue(app.buttons["add-solids"].exists)
        shot("review-02d-other-records-sheet")
        XCTAssertTrue(reveal("catalog-sleep", swiping: .up))
        app.buttons["record-catalog-close"].tap()
        XCTAssertTrue(app.buttons["record-catalog-close"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(reveal("home-cards-config", swiping: .down))
        app.buttons["home-cards-config"].tap()
        XCTAssertTrue(sleep.waitForExistence(timeout: 4))
        assertHomeCardSwitchValue(sleep, on: false)
        setHomeCardSwitch(breast, on: breastWasOn)
        setHomeCardSwitch(sleep, on: true)
        app.buttons["home-cards-done"].tap()
        XCTAssertTrue(app.buttons["home-cards-done"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(reveal("summary-sleep", swiping: .up))

        openForm("add-formula", shotName: "review-03-formula") {
            XCTAssertTrue(self.app.textFields["bottle-amount"].waitForExistence(timeout: 3))
            let wheel = self.app.descendants(matching: .any)["time-wheel"]
            self.revealFormControl(wheel)
            XCTAssertTrue(wheel.waitForExistence(timeout: 4))
            XCTAssertGreaterThanOrEqual(wheel.frame.height, 120)
            XCTAssertEqual(self.app.descendants(matching: .any).matching(identifier: "time-heading").count, 1)
        }
        for pair in [
            ("add-breast", "review-04-breast"),
            ("add-sleep", "review-05-sleep"),
            ("add-wet", "review-06-wet"),
            ("add-dirty", "review-07-dirty"),
            ("add-diaper-change", "review-08-change"),
            ("add-solids", "review-09-solids"),
            ("add-pump", "review-10-pump"),
            ("add-growth", "review-11-growth"),
            ("add-medicine", "review-12-medicine"),
            ("catalog-breast-bottle", "review-breast-bottle"),
            ("add-temperature", "review-temperature"),
            ("add-water", "review-water"),
            ("add-supplement", "review-supplement"),
            ("add-vaccine", "review-vaccine"),
            ("add-memo", "review-memo"),
            ("add-bath", "review-bath"),
            ("add-outing", "review-outing"),
            ("add-custom", "review-custom"),
        ] {
            openForm(pair.0, shotName: pair.1, check: nil)
        }

        for _ in 0..<4 { app.swipeDown() }
        logFormula(millilitres: "120")
        shot("review-13-today-after-formula")
        app.buttons["summary-formula"].tap()
        XCTAssertTrue(element("timeline-total").waitForExistence(timeout: 5))
        shot("review-14-formula-timeline")
        // The back button uses the previous title, which is the baby's name, not the tab title.
        let back = app.navigationBars.buttons["BackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        back.tap()

        tab("历史").tap()
        XCTAssertTrue(app.navigationBars["历史"].waitForExistence(timeout: 4))
        shot("review-15-history")
        app.buttons["全部记录"].tap()
        let entry = app.buttons["history-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        entry.tap()
        XCTAssertTrue(app.buttons["save-entry"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.textFields["bottle-amount"].exists)
        shot("review-16-edit-formula")
        app.navigationBars.buttons["取消"].tap()

        tab("趋势").tap()
        XCTAssertTrue(app.navigationBars["趋势"].waitForExistence(timeout: 4))
        shot("review-17-trends")

        tab("设置").tap()
        for _ in 0..<4 { app.swipeDown() }
        shot("review-18-settings")
        let babyModule = app.descendants(matching: .any)["settings-module-baby"]
        XCTAssertTrue(babyModule.waitForExistence(timeout: 4))
        babyModule.tap()
        let baby = app.buttons["settings-baby"]
        XCTAssertTrue(baby.waitForExistence(timeout: 4))
        baby.tap()
        let babyName = app.textFields["baby-name"]
        XCTAssertTrue(babyName.waitForExistence(timeout: 8), "edit form did not open\n\(app.debugDescription)")
        let title = app.navigationBars["编辑宝宝"]
        XCTAssertTrue(title.waitForExistence(timeout: 4), "edit title missing\n\(app.debugDescription)")
        let formBack = title.buttons["BackButton"]
        XCTAssertTrue(formBack.waitForExistence(timeout: 4), "back missing\n\(app.debugDescription)")
        XCTAssertTrue(formBack.isHittable, "back not hittable\n\(app.debugDescription)")
        shot("review-19-baby-form")
        formBack.tap()
        popNavigation()

        openLabeled("settings-module-records")
        openLabeled("settings-home-cards")
        waitForStablePosition(app.switches["home-card-sleep"])
        shot("review-21-home-cards")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openLabeled("settings-reminders")
        let reminders = app.navigationBars["提醒"]
        let notifications = app.navigationBars["通知"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reminders.exists || notifications.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        waitForStablePosition(reminders.exists ? reminders : notifications)
        shot("review-20-reminders")
        popNavigation()
        openLabeled("settings-assistant")
        XCTAssertTrue(app.navigationBars["AI 助手"].waitForExistence(timeout: 4))
        waitForStablePosition(app.buttons["add-provider"])
        shot("review-22-ai-settings")
        app.buttons["add-provider"].tap()
        app.buttons["provider-deepseek"].tap()
        let keyField = app.secureTextFields["ai-key-field"]
        XCTAssertTrue(keyField.waitForExistence(timeout: 4))
        waitForStablePosition(keyField)
        shot("audit-ai-provider-editor")
        if app.navigationBars.buttons["取消"].exists {
            app.navigationBars.buttons["取消"].tap()
        }
        returnToSettingsHub(tabTitle: "设置")

        let dataModule = app.descendants(matching: .any)["settings-module-data"]
        XCTAssertTrue(dataModule.waitForExistence(timeout: 4), "settings-module-data")
        dataModule.tap()
        let sync = app.staticTexts["iCloud 同步"]
        var syncSwipes = 0
        while syncSwipes < 8 && !sync.exists {
            app.swipeUp()
            syncSwipes += 1
        }
        XCTAssertTrue(sync.waitForExistence(timeout: 4))
        let importer = app.descendants(matching: .any)["import-ordinary"]
        XCTAssertTrue(importer.waitForExistence(timeout: 4), "import-ordinary")
        shot("review-23-sync-import")
        let clear = app.buttons["settings-clear-records"]
        for _ in 0..<5 where !clear.isHittable { app.swipeUp() }
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        let allRecords = app.buttons["clear-records-all"]
        let reviewClear = app.buttons["clear-records-review"]
        XCTAssertTrue(allRecords.waitForExistence(timeout: 8), app.staticTexts["clear-records-status"].exists
                      ? app.staticTexts["clear-records-status"].label : "Expected synthetic records in the clear preview")
        XCTAssertFalse(reviewClear.isEnabled)
        allRecords.tap()
        XCTAssertTrue(reviewClear.isEnabled)
        shot("review-23b-clear-records-preview")
        app.navigationBars.buttons["关闭"].tap()
        XCTAssertTrue(reviewClear.waitForNonExistence(timeout: 5))


        openWidgetPreview()
        assertWidgetSample("widget-sample-small-1", cards: ["breast"])
        assertWidgetSample("widget-sample-small-2", cards: ["breast", "formula"])
        assertWidgetSample("widget-sample-small-6", cards: ["breast", "formula", "wet", "dirty", "diaperChange", "sleep"])
        assertWidgetSample("widget-sample-medium-4", cards: ["breast", "formula", "wet", "dirty"])
        assertWidgetSample("widget-sample-medium-6", cards: ["breast", "formula", "wet", "dirty", "diaperChange", "sleep"])
        assertWidgetSample("widget-sample-large-6", cards: ["breast", "formula", "wet", "dirty", "diaperChange", "sleep"])
        assertWidgetSample("widget-sample-dark-6", cards: ["breast", "formula", "wet", "dirty", "diaperChange", "sleep"])
        shot("review-24-widget-samples")
        closeWidgetPreview()
        requireAppearance("dark", settingsTab: "设置", homeTab: "今天", name: "review-25-today-dark")
    }

    /// The switch sits beside another button. Tap the knob, then wait until the value actually changes.
    private func setSwitch(_ control: XCUIElement, on: Bool) {
        let wanted = on ? "1" : "0"
        if control.value as? String == wanted { return }
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        var ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: control)
        if XCTWaiter().wait(for: [ready], timeout: 2) == .completed { return }
        control.tap()
        ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: control)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 4), .completed, "switch stayed \(control.value ?? "nil")")
    }

    /// Home Cards usually expose the full settings row as the switch AX frame.
    /// The visual track is centered about 44 points from that row's trailing edge.
    private func setHomeCardSwitch(_ control: XCUIElement, on: Bool) {
        if control.value as? String == (on ? "1" : "0") { return }
        let width = control.frame.width
        XCTAssertGreaterThan(width, 0, "Home Card switch has no frame")
        guard width > 0 else { return }
        let x = width > 100 ? 1 - 44 / width : 0.5
        control.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        // A slow AX query isn't a missed tap. A second tap may undo the first.
        assertHomeCardSwitchValue(control, on: on)
    }

    private func assertHomeCardSwitchValue(_ control: XCUIElement, on: Bool) {
        let wanted = on ? "1" : "0"
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: control)
        if XCTWaiter().wait(for: [ready], timeout: 15) != .completed {
            XCTAssertEqual(control.value as? String, wanted, "Home Card switch did not settle at \(wanted)")
        }
    }

    /// A tall form keeps the wheel below the first screen. Scroll until it is in the tree.
    private func revealFormControl(_ element: XCUIElement) {
        var swipes = 0
        while swipes < 4 && !element.exists {
            app.swipeUp()
            swipes += 1
        }
    }

    private func logStoolDetails() {
        tap("add-dirty")
        let save = app.buttons["save-entry"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        for identifier in ["stool-color-yellow", "stool-amount-medium", "stool-texture-pasty"] {
            let option = app.buttons[identifier]
            for _ in 0..<6 where !option.isHittable { app.swipeUp() }
            XCTAssertTrue(option.isHittable, identifier)
            option.tap()
        }
        let change = app.switches["diaper-companion-change"]
        for _ in 0..<6 where !change.isHittable { app.swipeUp() }
        XCTAssertTrue(change.isHittable)
        XCTAssertEqual(change.value as? String, "1")
        XCTAssertEqual(app.switches["diaper-companion-pee"].value as? String, "0")
        setSwitch(change, on: false)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
    }

    private func openForm(_ identifier: String, shotName: String, check: (() -> Void)?) {
        let primary = ["add-breast": "catalog-breast", "add-formula": "catalog-formula",
                       "add-sleep": "catalog-sleep", "add-wet": "catalog-wet",
                       "add-dirty": "catalog-dirty", "add-diaper-change": "catalog-diaperChange"]
        if primary[identifier] != nil, reveal(identifier, swiping: .down) {
            app.buttons[identifier].tap()
        } else {
            openCatalogueItem(primary[identifier] ?? identifier)
        }
        let save = app.buttons["save-entry"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), identifier)
        XCTAssertGreaterThanOrEqual(save.frame.height, 44, identifier)
        check?()
        shot(shotName)
        app.navigationBars.buttons["取消"].tap()
        // The list unloads rows that scrolled away, so return to the top before looking for the first card.
        XCTAssertTrue(reveal("add-formula", swiping: .down), identifier)
    }

    private func openCatalogueItem(_ item: String) {
        XCTAssertTrue(reveal("open-record-catalog", swiping: .down), item)
        app.buttons["open-record-catalog"].tap()
        let close = app.buttons["record-catalog-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6), item)
        XCTAssertTrue(reveal(item, swiping: .up), item)
        app.buttons[item].tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), item)
    }

    /// Settings rows are links, and a lazy list drops the ones that scrolled away.
    private func openLabeled(_ label: String) {
        for _ in 0..<6 { app.swipeDown() }
        let element = app.descendants(matching: .any)[label]
        XCTAssertTrue(scrollUntilOnScreen(element), "\(label) is not on screen\n\(app.debugDescription)")
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func popNavigation(hub: String = "设置") {
        let back = app.navigationBars.buttons["BackButton"]
        if back.waitForExistence(timeout: 2) {
            back.tap()
        } else if app.navigationBars.buttons.element(boundBy: 0).exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        _ = app.navigationBars[hub].waitForExistence(timeout: 4)
    }

    private func assertSettingsModule(_ identifier: String, title: String) {
        let row = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(row.waitForExistence(timeout: 4), identifier)
        XCTAssertTrue(row.label.contains(title), "\(identifier) label \(row.label)")
        XCTAssertFalse(row.label.contains("设置"), "\(identifier) label \(row.label)")
    }

    /// Editing is a compact trailing action. Family relation belongs inside that editor.
    private func assertAddBabyIsItsOwnCard() {
        let edit = app.buttons["settings-baby"]
        let add = app.buttons["add-baby"]
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["caregiver-relation"].exists)
        XCTAssertGreaterThanOrEqual(edit.frame.height, 44)
        XCTAssertLessThan(edit.frame.width, add.frame.width)
        XCTAssertGreaterThan(add.frame.minY, edit.frame.maxY)
        shot("audit-baby-profile-card")
    }

    private enum SwipeDirection {
        case up, down
    }

    /// Lazy lists omit off-screen buttons. Swipe until the identifier is back in the tree.
    private func reveal(_ identifier: String, swiping direction: SwipeDirection) -> Bool {
        let element = app.buttons[identifier]
        if element.waitForExistence(timeout: 2), onScreen(element) { return true }
        for _ in 0..<8 {
            switch direction {
            case .up: app.swipeUp()
            case .down: app.swipeDown()
            }
            if onScreen(element) { return true }
        }
        return element.waitForExistence(timeout: 2) && onScreen(element)
    }

    private func assertWidgetSample(_ identifier: String, cards: [String]) {
        let sample = bringOnScreen(identifier)
        shot(identifier)
        let labels = sample.descendants(matching: .any).allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertFalse(labels.contains("贝贝"), identifier)
        XCTAssertFalse(labels.contains("Beibei"), identifier)
        for card in cards {
            let item = sample.descendants(matching: .any)["widget-item-\(card)"]
            XCTAssertTrue(item.waitForExistence(timeout: 2), "\(identifier) \(card)")
            let visible = item.frame.intersection(sample.frame)
            XCTAssertGreaterThanOrEqual(visible.height, 16, "\(identifier) \(card)")
            XCTAssertGreaterThanOrEqual(visible.width, 40, "\(identifier) \(card)")
        }
    }

    private func bringOnScreen(_ identifier: String) -> XCUIElement {
        let element = self.element(identifier)
        for _ in 0..<12 {
            if element.exists, element.frame.height > 40,
               element.frame.minY > 40, element.frame.maxY < app.frame.maxY - 8 {
                return element
            }
            if element.exists, element.frame.minY > app.frame.midY {
                app.swipeUp()
            } else {
                app.swipeUp()
            }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 2), identifier)
        return element
    }

    private func waitUntil(_ element: XCUIElement, contains text: String, excluding: String? = nil) {
        let predicate = excluding == nil
            ? NSPredicate(format: "label CONTAINS %@", text)
            : NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS %@", text, excluding!)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 4), .completed)
    }

    private func choosePicker(_ identifier: String, option: String, exact: Bool = false) {
        let control = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(control.waitForExistence(timeout: 4))
        control.tap()
        let query = exact
            ? NSPredicate(format: "label == %@", option)
            : NSPredicate(format: "label == %@ OR label BEGINSWITH %@", option, option)
        let choice = app.descendants(matching: .any).matching(query).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        choice.tap()
        if app.navigationBars[option].exists || app.navigationBars["模型"].exists || app.navigationBars["供应商"].exists {
            let back = app.navigationBars.buttons["AI 助手"]
            if back.exists { back.tap() }
        }
    }

    private func waitForStablePosition(_ anchor: XCUIElement) {
        XCTAssertTrue(anchor.waitForExistence(timeout: 6))
        var previous = CGRect.null
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let frame = anchor.frame
            if anchor.isHittable, frame == previous, !frame.isEmpty { return }
            previous = frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTFail("Screenshot anchor never settled: \(anchor)")
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
