import XCTest

final class WeeklyReviewUITests: XCTestCase {
    @MainActor
    func testOpeningACompletedWeekArchivesItsReviewAndRequestsMacRegeneration() {
        let app = XCUIApplication()
        let store = UUID().uuidString
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = store
        app.launchEnvironment["HEALTH_TRACKER_SKIP_SETUP"] = "1"
        app.launchEnvironment["HEALTH_TRACKER_TEST_WEEKLY_REVIEW"] = "1"
        app.launch()

        app.tabBars.buttons["Review"].tap()
        let headline = app.staticTexts["weekly-review-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 10))
        XCTAssertEqual(headline.label, "A quiet week in your journal")
        XCTAssertTrue(app.staticTexts["Next week"].exists)
        XCTAssertTrue(app.buttons["weekly-review-archive"].exists)

        let regenerate = app.buttons["regenerate-weekly-review"]
        if !regenerate.isHittable { app.swipeUp() }
        regenerate.tap()
        XCTAssertTrue(app.staticTexts["Regeneration requested on Mac"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "HEALTH_TRACKER_TEST_WEEKLY_REVIEW")
        app.launch()
        app.tabBars.buttons["Review"].tap()
        XCTAssertTrue(headline.waitForExistence(timeout: 10))
        XCTAssertEqual(headline.label, "A quiet week in your journal")
    }
}
