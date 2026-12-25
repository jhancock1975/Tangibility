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

    @MainActor func testRoomTrainsMovesAndLeavesToTheEditor() {
        let app = launch(["--template", "--room"])
        XCTAssertTrue(app.buttons["roomNext"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["trainButton"].exists)
        // The hall is already learning when you arrive.
        XCTAssertTrue(app.staticTexts["roomLoss"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["roomNext"].label.contains("Look-up table"))
        app.buttons["roomNext"].tap()
        let after = NSPredicate(format: "label CONTAINS 'Text as numbers'")
        expectation(for: after, evaluatedWith: app.buttons["roomNext"]); waitForExpectations(timeout: 10)
        XCTAssertTrue(app.staticTexts["roomCaption"].exists)
        app.buttons["roomBack"].tap()
        app.buttons["roomWrite"].tap()
        expectation(for: NSPredicate(format: "label == 'Writing'"), evaluatedWith: app.staticTexts["roomLoss"]); waitForExpectations(timeout: 15)
        app.buttons["roomWrite"].tap()
        expectation(for: NSPredicate(format: "label == 'Write'"), evaluatedWith: app.buttons["roomWrite"]); waitForExpectations(timeout: 10)
        app.buttons["roomTrain"].tap()
        for _ in 0..<2 {     // leave while training, come back, leave again
            app.buttons["roomExit"].tap()
            XCTAssertTrue(app.buttons["pauseButton"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Inspect"].waitForExistence(timeout: 10), "the editing sheet comes back")
            XCTAssertTrue(app.buttons["vp-Overview"].exists)
            app.buttons["roomButton"].tap()
            XCTAssertTrue(app.buttons["roomExit"].waitForExistence(timeout: 10))
        }
        app.buttons["roomTrain"].tap()
        app.buttons["roomExit"].tap()
        XCTAssertTrue(app.buttons["trainButton"].waitForExistence(timeout: 10), "pausing in the room carries over")
    }

    @MainActor func testRoomStickAndReset() {
        let app = launch(["--template", "--room"])
        let next = app.buttons["roomNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 30))
        XCTAssertTrue(next.label.contains("Look-up table"))
        let stick = app.descendants(matching: .any)["roomStick"].firstMatch
        let c = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Movement per frame is capped, so a busy Mac drawing a few frames a second needs more than one push.
        for _ in 0..<4 where next.label.contains("Look-up table") {
            c.press(forDuration: 0.1, thenDragTo: c.withOffset(CGVector(dx: 0, dy: -60)), withVelocity: .fast, thenHoldForDuration: 3)
        }
        expectation(for: NSPredicate(format: "NOT label CONTAINS 'Look-up table'"), evaluatedWith: next); waitForExpectations(timeout: 5)
        app.buttons["roomPosition"].tap()
        app.buttons["Back to the start"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS 'Look-up table'"), evaluatedWith: next); waitForExpectations(timeout: 5)
        let title = app.staticTexts["roomCaptionTitle"]
        app.buttons["roomTurnRight"].press(forDuration: 2.3)      // about 180 degrees: the text wall
        for _ in 0..<12 where !title.label.contains("The text it is reading") { app.buttons["roomTurnRight"].press(forDuration: 0.4) }
        expectation(for: NSPredicate(format: "label == 'The text it is reading'"), evaluatedWith: title); waitForExpectations(timeout: 5)
    }

    @MainActor func testRoomTour() {
        let app = launch(["--template", "--room", "--mute-demo"])
        XCTAssertTrue(app.buttons["roomTour"].waitForExistence(timeout: 30))
        app.buttons["roomTour"].tap()
        let title = app.staticTexts["roomCaptionTitle"]
        expectation(for: NSPredicate(format: "label == 'Tour · 1 of 16'"), evaluatedWith: title); waitForExpectations(timeout: 5)
        app.buttons["tourNext"].tap()
        XCTAssertTrue(app.staticTexts["roomHint"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["roomHint"].label, "Turn around")
        app.buttons["tourPause"].tap()
        for _ in 0..<12 { app.buttons["tourNext"].tap() }
        // The step about chance has the slider it talks about.
        XCTAssertTrue(app.sliders["roomDaring"].waitForExistence(timeout: 10))
        app.sliders["roomDaring"].adjust(toNormalizedSliderPosition: 0)
        app.buttons["tourNext"].tap()
        expectation(for: NSPredicate(format: "label == 'Writing'"), evaluatedWith: app.staticTexts["roomLoss"]); waitForExpectations(timeout: 20)
        app.buttons["tourStop"].tap()
        XCTAssertTrue(app.buttons["roomNext"].waitForExistence(timeout: 5) || app.buttons["roomBack"].exists)
        expectation(for: NSPredicate(format: "label == 'Write'"), evaluatedWith: app.buttons["roomWrite"]); waitForExpectations(timeout: 10)
    }

    /// Sliding to Safe redraws the chances on the wall, with learning paused so nothing else can.
    @MainActor func testDaringSliderReshapesTheChances() {
        let app = launch(["--template", "--room", "--room-spot=Chances", "--room-yaw=90"])
        let slider = app.sliders["roomDaring"], caption = app.staticTexts["roomCaption"]
        XCTAssertTrue(slider.waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "label CONTAINS '%'"), evaluatedWith: caption); waitForExpectations(timeout: 20)
        app.buttons["roomTrain"].tap()
        expectation(for: NSPredicate(format: "label == 'Learn'"), evaluatedWith: app.buttons["roomTrain"]); waitForExpectations(timeout: 10)
        func keep(_ app: XCUIApplication) { let a = XCTAttachment(screenshot: app.screenshot()); a.lifetime = .keepAlways; add(a) }
        func favourite() -> Int {     // the first percentage after the colon
            let list = caption.label.components(separatedBy: "bigger chance:").last ?? ""
            return list.range(of: "[0-9]+%", options: .regularExpression).flatMap { Int(list[$0].dropLast()) } ?? -1
        }
        slider.adjust(toNormalizedSliderPosition: 1); sleep(4)      // the caption refreshes every 3 seconds
        let daring = favourite()
        keep(app)
        slider.adjust(toNormalizedSliderPosition: 0); sleep(4)
        keep(app)
        XCTAssertGreaterThan(daring, 0)
        XCTAssertGreaterThan(favourite(), daring + 10)
    }

    /// The viewpoint buttons used to vanish on every training update that carried no scene.
    @MainActor func testViewpointButtonsDoNotFlashWhileTraining() {
        let app = launch(["--template", "--train"])
        let b = app.buttons["vp-Overview"]
        XCTAssertTrue(b.waitForExistence(timeout: 30))
        for _ in 0..<25 { XCTAssertTrue(b.exists) }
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
