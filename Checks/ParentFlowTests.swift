import XCTest

final class ParentFlowTests: XCTestCase {
    @MainActor
    func testSetupAndHeadphoneGuard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let gear = app.descendants(matching: .any)["settingsGear"].firstMatch
        let start = app.buttons["Start Translating"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Tiếng Việt"].exists)
        saveScreen("Home")

        start.tap()
        XCTAssertTrue(app.staticTexts["Put on your AirPods to start"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Stop"].exists)
        saveScreen("Headphones")

        gear.tap()
        XCTAssertFalse(app.navigationBars["Settings"].exists)
        gear.press(forDuration: 1.8)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.secureTextFields.count, 1)
        let live = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "gpt-live-1.2")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Speed"].exists)
        live.tap()
        XCTAssertTrue(app.staticTexts["Speed"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Eagerness"].exists)
        saveScreen("Live settings")
        app.buttons["Done"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.press(forDuration: 1.8)
        XCTAssertTrue(app.staticTexts["Speed"].waitForExistence(timeout: 4))
        let translate = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "gpt-realtime-translate")).firstMatch
        translate.tap()
        XCTAssertTrue(app.staticTexts["Speed"].waitForNonExistence(timeout: 3))
        app.buttons["Done"].tap()

        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(vi)", "-AppleLocale", "vi_VN"]
        app.launch()
        let startVi = app.buttons["Bắt đầu dịch"]
        XCTAssertTrue(startVi.waitForExistence(timeout: 10))
        startVi.tap()
        XCTAssertTrue(app.staticTexts["Đeo AirPods để bắt đầu"].waitForExistence(timeout: 3))
        saveScreen("Vietnamese")

        // Switch the existing prompt to English without changing the target or Settings.
        gear.press(forDuration: 1.8)
        let english = app.buttons["English (EN)"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        app.buttons["Xong"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Put on your AirPods to start"].exists)
        XCTAssertTrue(app.staticTexts["Tiếng Việt"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Translate into"].exists)
        XCTAssertTrue(app.staticTexts["Tiếng Việt"].exists)
        gear.press(forDuration: 1.8)
        let vietnamese = app.buttons["Tiếng Việt (VN)"]
        XCTAssertTrue(vietnamese.waitForExistence(timeout: 5))
        vietnamese.tap()
        app.buttons["Xong"].tap()
        XCTAssertTrue(startVi.waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(startVi.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Dịch sang"].exists)
        XCTAssertTrue(app.staticTexts["Tiếng Việt"].exists)
        saveScreen("Vietnamese home on English iPhone")
    }

    @MainActor
    private func saveScreen(_ name: String) {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = name
        screen.lifetime = .keepAlways
        add(screen)
    }
}
