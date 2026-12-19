import XCTest

final class TangibilityUITests: XCTestCase {
    @MainActor override func setUp() async throws { continueAfterFailure = false }

    @MainActor func testLaunchShowsSceneAndViewpoints() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.otherElements["scene"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["vp-Overview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["status"].label.contains("none"))
    }

    /// Tap the MLP in the middle of the screen: it must open (drill down) and the status must say so.
    @MainActor func testTapMLPDrillsDown() {
        let app = XCUIApplication()
        app.launchArguments = ["--focus=h.0.mlp"]
        app.launch()
        let scene = app.otherElements["scene"]
        XCTAssertTrue(scene.waitForExistence(timeout: 20))
        let status = app.staticTexts["status"]
        XCTAssertTrue(status.label.contains("none"))
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
        let opened = NSPredicate(format: "label CONTAINS 'h.0.mlp'")
        expectation(for: opened, evaluatedWith: status)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.staticTexts["info"].waitForExistence(timeout: 5))
    }

    @MainActor func testViewpointButtonAndCollapse() {
        let app = XCUIApplication()
        app.launchArguments = ["--expand=h.0.mlp"]
        app.launch()
        let status = app.staticTexts["status"]
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        XCTAssertTrue(status.label.contains("h.0.mlp"))
        app.buttons["vp-Block 1"].tap()
        app.buttons["collapse"].tap()
        XCTAssertTrue(status.label.contains("none"))
    }
}
