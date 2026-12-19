import XCTest

/// Regenerates app/screenshots/{easy-mode,manual,demo-training}.png.
final class ScreenshotTests: XCTestCase {
    @MainActor func shot(_ name: String) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("screenshots")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent(name + ".png"))
    }

    @MainActor func testCaptureHelpScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset", "--template", "--mute-demo"]
        app.launch()
        let badge = app.buttons["tip-control.train"]
        XCTAssertTrue(badge.waitForExistence(timeout: 40))
        sleep(2)
        badge.tap()
        XCTAssertTrue(app.buttons["tipLearnMore"].waitForExistence(timeout: 10))
        sleep(3)
        shot("easy-mode")
        app.buttons["tipLearnMore"].tap()
        XCTAssertTrue(app.otherElements["manualPage"].waitForExistence(timeout: 15) || app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'heading-'")).firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        shot("manual")
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        app.buttons["demoButton"].tap()
        app.buttons["demo-training"].tap()
        XCTAssertTrue(app.staticTexts["demoCaption"].waitForExistence(timeout: 15))
        let step = app.staticTexts["stepLabel"]
        let e = expectation(for: NSPredicate(format: "label.intValue > 5"), evaluatedWith: step)
        _ = XCTWaiter().wait(for: [e], timeout: 120)
        shot("demo-training")
        app.buttons["demoStop"].tap()
    }
}
