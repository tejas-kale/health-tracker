import XCTest

final class SettingsUITests: XCTestCase {
    @MainActor
    func testFreshSetupCanFinishAndSettingsOpensAfterRelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launch()

        let skip = app.buttons["setup-skip-health"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()

        let height = app.textFields["measurement-height"]
        XCTAssertTrue(height.waitForExistence(timeout: 8))
        height.tap()
        height.typeText("175")
        app.buttons["setup-next"].tap()

        let profile = app.descendants(matching: .any)["setup-dietary-profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        XCTAssertTrue(String(describing: profile.value).contains("Maharashtrian"))
        app.buttons["setup-next"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["setup-program-start"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["setup-next"].tap()
        XCTAssertTrue(app.buttons["setup-model-settings"].waitForExistence(timeout: 8))
        app.buttons["setup-finish"].tap()

        let settings = app.buttons["open-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        XCTAssertFalse(skip.exists)
        settings.tap()
        app.buttons["settings-measurements"].tap()
        XCTAssertTrue(height.waitForExistence(timeout: 8))
        XCTAssertEqual(height.value as? String, "175")
    }

    @MainActor
    func testNudgesAndLocalModelSettingsAreReachable() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_TRACKER_SKIP_SETUP"] = "1"
        app.launch()

        let settings = app.buttons["open-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        app.buttons["settings-nudges"].tap()
        let nudge = app.switches["nudge-dailyCheckIn"]
        XCTAssertTrue(nudge.waitForExistence(timeout: 8))
        let original = nudge.value as? String
        nudge.tap()
        XCTAssertNotEqual(nudge.value as? String, original)
        nudge.tap()
        XCTAssertEqual(nudge.value as? String, original)

        app.navigationBars["Nudges"].buttons.firstMatch.tap()
        app.buttons["settings-mlx-models"].tap()
        XCTAssertTrue(app.staticTexts["Local inference requires a physical device."].waitForExistence(timeout: 8))
    }
}
