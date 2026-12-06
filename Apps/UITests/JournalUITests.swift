import XCTest

final class JournalUITests: XCTestCase {
    @MainActor
    func testFreshLaunchNavigationAndProgramOnRelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_LOCAL_ONLY"] = "1"
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launch()

        let phase = app.staticTexts["program-phase"]
        XCTAssertTrue(phase.waitForExistence(timeout: 10))
        XCTAssertEqual(phase.label, "Phase 1 · Day 1")

        app.buttons["log-intake"].tap()
        XCTAssertTrue(app.staticTexts["Log Intake"].waitForExistence(timeout: 5))
        app.buttons["close-log"].tap()

        app.tabBars.buttons["Trends"].tap()
        XCTAssertTrue(app.staticTexts["trends-heading"].exists)
        app.tabBars.buttons["Review"].tap()
        XCTAssertTrue(app.staticTexts["Weekly Review"].exists)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(phase.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(phase.waitForExistence(timeout: 10))
        XCTAssertEqual(phase.label, "Phase 1 · Day 1")
    }
}
