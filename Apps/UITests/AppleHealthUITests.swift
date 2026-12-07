import XCTest

final class AppleHealthUITests: XCTestCase {
    @MainActor
    func testTodayShowsReadOnlyHealthAndMovement() {
        let app = XCUIApplication()
        app.launchEnvironment["RHYTHM_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["RHYTHM_SKIP_SETUP"] = "1"
        app.launch()

        let state = app.staticTexts["State of Mind · Apple Health"]
        if !state.isHittable { app.swipeUp() }
        XCTAssertTrue(state.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No State of Mind entries today."].exists)
        XCTAssertTrue(app.staticTexts["Movement"].exists)
    }
}
