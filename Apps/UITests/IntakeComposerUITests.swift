import XCTest

final class IntakeComposerUITests: XCTestCase {
    @MainActor
    func testCaptureKeepsActionsNearDescription() {
        let app = XCUIApplication()
        app.launchEnvironment["RHYTHM_LOCAL_ONLY"] = "1"
        app.launchEnvironment["RHYTHM_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["RHYTHM_SKIP_SETUP"] = "1"
        app.launch()

        let log = app.buttons["log-intake"]
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        log.tap()

        let description = app.descendants(matching: .any)["capture-description"].firstMatch
        let continueButton = app.buttons["continue-intake"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        XCTAssertTrue(continueButton.exists)
        XCTAssertLessThan(continueButton.frame.minY - description.frame.maxY, 60)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Compact Log Intake"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testRememberedDishOpensReviewAndSaveForMacLogsPendingIntake() {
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
        row.tap()
        let sweetened = app.switches["Liquid Sugar or sweetener"]
        XCTAssertTrue(sweetened.waitForExistence(timeout: 5))
        sweetened.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(sweetened.value as? String, "1")
        app.buttons["save-intake"].tap()

        log.tap()
        let remembered = app.buttons["recent-saved-dish"]
        XCTAssertTrue(remembered.waitForExistence(timeout: 5))
        XCTAssertEqual(remembered.label, "Dal")
        remembered.tap()
        let name = app.textFields["review-dish-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Dal")
        app.buttons["save-intake"].tap()

        log.tap()
        let multiline = app.textViews["capture-description"]
        let text = multiline.exists ? multiline : app.textFields["capture-description"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Rotis")
        XCTAssertFalse(remembered.exists)
        app.buttons["defer-intake"].tap()
        let pendingRows = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "intake-row", "Pending extraction"))
        XCTAssertTrue(pendingRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(pendingRows.firstMatch.label.contains("Rotis"))
    }

    @MainActor
    func testUnavailableSimulatorInferenceLeavesCaptureReadyToDefer() {
        let app = XCUIApplication()
        app.launchEnvironment["RHYTHM_LOCAL_ONLY"] = "1"
        app.launchEnvironment["RHYTHM_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["RHYTHM_SKIP_SETUP"] = "1"
        app.launch()

        let log = app.buttons["log-intake"]
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        log.tap()
        let multiline = app.textViews["capture-description"]
        let text = multiline.exists ? multiline : app.textFields["capture-description"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Methi and dal")
        app.buttons["continue-intake"].tap()

        let fallback = app.staticTexts["Automatic extraction is unavailable. Use Manual or Save for Mac."]
        XCTAssertTrue(fallback.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["manual-intake"].isEnabled)
        app.buttons["defer-intake"].tap()

        let pendingRows = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "intake-row", "Pending extraction"))
        XCTAssertTrue(pendingRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(pendingRows.firstMatch.label.contains("Methi and dal"))
    }
}
