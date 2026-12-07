import XCTest

final class DailyCheckInUITests: XCTestCase {
    @MainActor
    func testTodayCheckInUpdatesConsistency() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_TRACKER_SKIP_SETUP"] = "1"
        app.launch()

        let checkIn = app.buttons["daily-check-in"]
        XCTAssertTrue(checkIn.waitForExistence(timeout: 10))
        checkIn.tap()

        let habit = app.buttons["check-in-habit-1"]
        XCTAssertTrue(habit.waitForExistence(timeout: 8))
        habit.tap()
        app.buttons["On-Target"].tap()
        app.buttons["save-daily-check-in"].tap()

        let rate = app.staticTexts["rolling-consistency"]
        XCTAssertTrue(rate.waitForExistence(timeout: 8))
        XCTAssertEqual(rate.label, 1.0.formatted(.percent))
    }
}
