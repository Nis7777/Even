import XCTest

/// Uses the debug-only fixture camera provider. A simulator cannot validate face lock.
final class FreeJourneyUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFreeLoopWithFixtureScan() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestFixtures", "-ResetState"]
        app.launch()

        app.buttons["checkMyBrows"].tap()
        app.buttons["startScan"].tap()
        app.buttons["simulateLock"].tap()

        XCTAssertTrue(app.buttons["seeMyMap"].waitForExistence(timeout: 5))
        app.buttons["seeMyMap"].tap()

        // Eight questions: pick the first answer; tools is multi-select with Continue.
        for _ in 0..<8 {
            if app.buttons["quizContinue"].waitForExistence(timeout: 1) {
                app.buttons["quizContinue"].tap()
            } else {
                let choice = app.scrollViews.buttons.firstMatch
                XCTAssertTrue(choice.waitForExistence(timeout: 2))
                choice.tap()
            }
        }

        XCTAssertTrue(app.buttons["mapContinue"].waitForExistence(timeout: 5))
        app.buttons["mapContinue"].tap()

        // Closing the paywall returns to the map with artist export still available.
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(app.buttons["mapContinue"].waitForExistence(timeout: 5))
    }
}
