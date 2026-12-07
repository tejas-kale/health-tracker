import XCTest

final class PlantDiversityUITests: XCTestCase {
    @MainActor
    func testAddingAnAliasShowsACanonicalPlantInPhaseFourTrends() {
        let app = XCUIApplication()
        app.launchEnvironment["HEALTH_TRACKER_LOCAL_ONLY"] = "1"
        app.launchEnvironment["HEALTH_TRACKER_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_TRACKER_SKIP_SETUP"] = "1"
        app.launch()

        let phase = app.staticTexts["program-phase"]
        XCTAssertTrue(phase.waitForExistence(timeout: 10))
        for number in 2...4 {
            app.buttons["Program options"].tap()
            app.buttons["Advance to Phase \(number)"].tap()
            let update = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Phase \(number)"), object: phase)
            XCTAssertEqual(XCTWaiter.wait(for: [update], timeout: 5), .completed)
        }

        app.buttons["log-intake"].tap()
        app.buttons["manual-intake"].tap()
        let search = app.textFields["plant-species-search"]
        if !search.isHittable { app.swipeUp() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Baby Spinach")
        let canonical = app.buttons["Spinach"]
        XCTAssertTrue(canonical.waitForExistence(timeout: 5))
        canonical.tap()
        app.buttons["save-intake"].tap()

        app.tabBars.buttons["Trends"].tap()
        let count = app.staticTexts["plant-diversity-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "1 Plant Species this week")
        XCTAssertTrue(app.staticTexts["Spinach"].exists)
    }
}
