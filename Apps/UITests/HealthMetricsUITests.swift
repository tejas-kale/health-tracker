import XCTest

final class HealthMetricsUITests: XCTestCase {
    @MainActor
    func testLoggingWeightAndMovementUpdatesTrends() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_TRACKER_SKIP_SETUP"] = "1"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        app.tabBars.buttons["Trends"].tap()
        let weight = app.buttons["Log Weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 10))
        weight.tap()

        let measurement = app.textFields["Weight (kg)"]
        XCTAssertTrue(measurement.waitForExistence(timeout: 5))
        measurement.tap()
        measurement.typeText("72")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["72.0 kg"].waitForExistence(timeout: 5))

        let movement = app.buttons["Log Movement"]
        app.swipeUp()
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        movement.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Walking"].waitForExistence(timeout: 5))
        let workoutTarget = app.descendants(matching: .any)["weekly-workout-target"].firstMatch
        XCTAssertTrue(workoutTarget.exists)
        XCTAssertEqual(workoutTarget.value as? String, "1 / 3")
    }
}
