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
        XCTAssertEqual(app.secureTextFields.count, 0)
        let local = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Offline")).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Speed"].exists)
        XCTAssertFalse(app.staticTexts["Eagerness"].exists)
        saveScreen("Engine")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Set up offline"].waitForExistence(timeout: 4))
        let pronunciation = app.switches.matching(identifier: "useEnglishVoice").firstMatch
        XCTAssertTrue(pronunciation.waitForExistence(timeout: 4))
        XCTAssertEqual(pronunciation.value as? String, "1")
        pronunciation.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(pronunciation.value as? String, "0")
        saveScreen("Vietnamese voice only")
        XCTAssertFalse(app.switches["Adaptive catch-up"].exists)
        let advanced = app.descendants(matching: .any)["Advanced settings"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 4))
        advanced.tap()
        XCTAssertTrue(app.switches["Adaptive catch-up"].exists)
        XCTAssertTrue(app.staticTexts["Noise suppression"].exists)
        XCTAssertFalse(app.switches["Directional microphone"].exists)
        saveScreen("Offline controls")
        advanced.tap()
        app.swipeDown()
        let live = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "gpt-live-1.2")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 3))
        live.tap()
        XCTAssertFalse(pronunciation.exists)
        XCTAssertTrue(app.staticTexts["Speed"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Eagerness"].exists)
        app.swipeUp()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(app.secureTextFields.count, 1)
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
        local.tap()
        XCTAssertTrue(app.staticTexts["Speed"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.secureTextFields.count, 0)
        app.swipeUp()
        XCTAssertTrue(pronunciation.waitForExistence(timeout: 4))
        XCTAssertEqual(pronunciation.value as? String, "0")
        pronunciation.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(pronunciation.value as? String, "1")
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
