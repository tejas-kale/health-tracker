import XCTest

final class JournalUITests: XCTestCase {
    @MainActor
    func testFreshLaunchNavigationAndProgramOnRelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["RHYTHM_LOCAL_ONLY"] = "1"
        app.launchEnvironment["RHYTHM_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["RHYTHM_SKIP_SETUP"] = "1"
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

    @MainActor
    func testManualIntakeCanBeEditedAndDeletedAfterRelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["RHYTHM_LOCAL_ONLY"] = "1"
        app.launchEnvironment["RHYTHM_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["RHYTHM_SKIP_SETUP"] = "1"
        app.launch()

        let log = app.buttons["log-intake"]
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        log.tap()
        app.buttons["manual-intake"].tap()
        let label = app.textFields["intake-label"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        label.tap()
        label.typeText("Dal")
        app.buttons["save-intake"].tap()

        let row = app.buttons["intake-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Dal"))

        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let name = app.textFields["review-dish-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))

        app.buttons["edit-intake-date-time"].tap()
        XCTAssertTrue(app.navigationBars["Date and time"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        app.buttons["edit-intake-kind"].tap()
        app.buttons["Snack"].tap()
        name.tap()
        name.typeText(" and rice")
        app.buttons["save-intake"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Dal and rice"))

        row.tap()
        let kind = app.buttons["edit-intake-kind"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5))
        XCTAssertTrue(kind.label.contains("Snack") || (kind.value as? String) == "Snack")
        app.buttons["delete-intake"].tap()
        app.sheets["Delete this Intake?"].buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["No Intake logged today."].waitForExistence(timeout: 5))
    }
}
