import XCTest

final class TangibilityUITests: XCTestCase {
    @MainActor override func setUp() async throws { continueAfterFailure = false }

    @MainActor func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--reset"] + args
        app.launch()
        return app
    }

    @MainActor func wait(_ app: XCUIApplication, _ element: XCUIElement, _ format: String, timeout: TimeInterval = 60, file: StaticString = #filePath, line: UInt = #line) {
        let e = expectation(for: NSPredicate(format: format), evaluatedWith: element)
        XCTWaiter().wait(for: [e], timeout: timeout)
        XCTAssertTrue(NSPredicate(format: format).evaluate(with: element), "\(element) never matched \(format)", file: file, line: line)
    }

    @MainActor func testTemplatePickerThenTrain() {
        let app = launch(["--detent=medium"])
        app.buttons["template-transformer"].tap()
        let train = app.buttons["trainButton"]
        XCTAssertTrue(train.waitForExistence(timeout: 20))
        train.tap()
        wait(app, app.staticTexts["stepLabel"], "label.intValue > 0")
        wait(app, app.staticTexts["lossLabel"], "label != '—'")
        app.buttons["pauseButton"].tap()
        XCTAssertTrue(app.buttons["trainButton"].waitForExistence(timeout: 10))
    }

    /// Template -> Train -> MLP activation to relu -> Train again -> two runs -> Inference writes characters.
    @MainActor func testFullDesignLoop() {
        let app = launch(["--detent=medium"])
        app.buttons["template-transformer"].tap()
        XCTAssertTrue(app.buttons["trainButton"].waitForExistence(timeout: 20))
        app.buttons["trainButton"].tap()
        wait(app, app.staticTexts["stepLabel"], "label.intValue >= 3")
        app.buttons["pauseButton"].tap()

        // Open Block 1 > MLP and select Activation.
        app.buttons["Model"].tap()
        app.buttons["Sheet Grabber"].press(forDuration: 0.1, thenDragTo: app.staticTexts["stepLabel"])
        let toggleBlock = app.buttons["toggle-h.0"]
        if !toggleBlock.waitForExistence(timeout: 10) { XCTFail("DUMP " + app.debugDescription.replacingOccurrences(of: "\n", with: " ~ ")) }
        XCTAssertTrue(toggleBlock.exists)
        toggleBlock.tap()
        let toggleMLP = app.buttons["toggle-h.0.mlp"]
        for _ in 0..<5 where !toggleMLP.exists { app.buttons["Sheet Grabber"].swipeUp() }
        XCTAssertTrue(toggleMLP.waitForExistence(timeout: 10), app.debugDescription)
        toggleMLP.tap()
        let act = app.otherElements["row-h.0.mlp.act"]
        for _ in 0..<5 where !act.exists { app.buttons["Sheet Grabber"].swipeUp() }
        XCTAssertTrue(act.waitForExistence(timeout: 10))
        act.staticTexts["Activation"].tap()
        app.buttons["Inspect"].tap()
        XCTAssertTrue(app.staticTexts["inspectorTitle"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["inspectorTitle"].label, "Activation")
        app.buttons["relu"].tap()
        let grab = app.buttons["Sheet Grabber"]
        grab.press(forDuration: 0.1, thenDragTo: app.buttons["vp-Overview"])

        // Train again: a second run starts.
        app.buttons["trainButton"].tap()
        wait(app, app.staticTexts["stepLabel"], "label.intValue >= 3")
        app.buttons["pauseButton"].tap()
        app.buttons["Runs"].tap()
        let count = app.staticTexts["runCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertEqual(count.label, "2 runs")

        // Inference.
        app.buttons["Generate"].tap()
        app.buttons["generateButton"].tap()
        wait(app, app.staticTexts["charCount"], "label != '0 chars'", timeout: 30)
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["generateButton"].waitForExistence(timeout: 30))
    }

    @MainActor func testTapMLPInSceneOpensInspector() {
        let app = launch(["--template", "--focus=h.0.mlp"])
        let scene = app.otherElements["scene"]
        XCTAssertTrue(scene.waitForExistence(timeout: 20))
        sleep(3)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let title = app.staticTexts["inspectorTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "MLP")
    }

    @MainActor func testEasyModeTipLearnMoreOpensManual() {
        let app = launch(["--detent=medium", "--template"])
        let easy = app.buttons["easyModeButton"]
        XCTAssertTrue(easy.waitForExistence(timeout: 30))
        // On for the first launch; switch it off and on again.
        XCTAssertEqual(easy.value as? String, "on")
        easy.tap(); XCTAssertEqual(easy.value as? String, "off")
        XCTAssertFalse(app.buttons["tip-control.train"].exists)
        easy.tap(); XCTAssertEqual(easy.value as? String, "on")
        let badge = app.buttons["tip-control.train"]
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        badge.tap()
        XCTAssertTrue(app.staticTexts["tipTitle"].waitForExistence(timeout: 10))
        let more = app.buttons["tipLearnMore"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let heading = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'heading-'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor func testTrainingDemoShowsCaptionAndStepsRise() {
        let app = launch(["--template", "--mute-demo"])
        let demo = app.buttons["demoButton"]
        XCTAssertTrue(demo.waitForExistence(timeout: 30))
        demo.tap()
        app.buttons["demo-training"].tap()
        let caption = app.staticTexts["demoCaption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15))
        XCTAssertFalse(caption.label.isEmpty)
        wait(app, app.staticTexts["stepLabel"], "label.intValue > 0", timeout: 120)
        app.buttons["demoStop"].tap()
        XCTAssertTrue(waitGone(caption))
        XCTAssertTrue(app.buttons["trainButton"].waitForExistence(timeout: 10), "training should have stopped")
    }

    @MainActor func waitGone(_ e: XCUIElement) -> Bool {
        let x = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: e)
        return XCTWaiter().wait(for: [x], timeout: 10) == .completed
    }
}
