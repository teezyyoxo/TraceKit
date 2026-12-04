import XCTest

final class DiagnosticWorkspaceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testPracticeBoardDiagnosticSessionResumes() throws {
        let app = XCUIApplication()
        app.launch()
        try openPractice(in: app)
        tap("Diagnostics", in: app)
        tap("New session", in: app)
        reach(app.buttons["Start No Power session"].firstMatch, in: app)
        tap("Start No Power session", in: app)
        XCTAssertTrue(app.staticTexts["USB-C input"].firstMatch.waitForExistence(timeout: 8))
        reach(app.buttons["Skip check"].firstMatch, in: app)
        tap("Skip check", in: app)
        app.swipeDown()
        tap("History", in: app)
        XCTAssertTrue(app.staticTexts["Skipped · Observation"].firstMatch.waitForExistence(timeout: 8))
        tap("Close", in: app)

        app.terminate()
        app.launch()
        try openPractice(in: app)
        tap("Diagnostics", in: app)
        tap("Resume session", in: app)
        tap("History", in: app)
        XCTAssertTrue(app.staticTexts["Skipped · Observation"].firstMatch.waitForExistence(timeout: 8))
        let share = app.buttons["Share Markdown and CSV"].firstMatch
        XCTAssertTrue(share.exists)
        tap("Check list", in: app)
        let mainBus = app.buttons.containing(.staticText, identifier: "Main bus to ground").firstMatch
        reach(mainBus, in: app)
        mainBus.tap()
        let exactNet = app.textFields["Exact net name"].firstMatch
        reach(exactNet, in: app)
        exactNet.tap()
        exactNet.typeText("LED_A")
        let pads = app.buttons["Same-net pads"].firstMatch
        reach(pads, in: app)
        pads.tap()
        let pin = app.buttons["D1.1"].firstMatch
        reach(pin, in: app)
        pin.tap()
        let bottom = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Flip board. BOTTOM side shown")).firstMatch
        XCTAssertTrue(bottom.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "D1.1 · Bottom")).firstMatch.exists)

    }

    @MainActor
    func testSchematicSearchReferenceHistoryAndViewportRestore() throws {
        let app = XCUIApplication()
        app.launch()
        try openPractice(in: app)
        if app.buttons["Schematic"].firstMatch.exists { tap("Schematic", in: app) }
        XCTAssertTrue(app.buttons["Close Schematic"].firstMatch.waitForExistence(timeout: 12))
        if app.frame.width >= 760 {
            let divider = app.descendants(matching: .any)["Schematic split width"].firstMatch
            XCTAssertTrue(divider.exists)
            let before = divider.frame.midX
            let direction: CGFloat = before > app.frame.width * 0.53 ? -64 : 64
            let start = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: direction, dy: 0)))
            XCTAssertGreaterThan(abs(divider.frame.midX - before), 20)
        }

        tap("Find in Schematic", in: app)
        let field = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Find PDF text")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.typeText("GND")
        XCTAssertTrue(app.staticTexts["1 of 2 · Page 1"].firstMatch.waitForExistence(timeout: 10))
        tap("Next PDF Match", in: app)
        XCTAssertTrue(app.staticTexts["2 of 2 · Page 1"].firstMatch.waitForExistence(timeout: 8))
        tap("Show GND on Board", in: app)
        let history = app.buttons["Reference History"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                                                       object: history)], timeout: 10), .completed)
        if app.buttons["Close Schematic"].firstMatch.exists { tap("Close Schematic", in: app) }

        let flipTop = "Flip board. TOP side shown"
        let flipBottom = "Flip board. BOTTOM side shown"
        let current = app.buttons[flipTop].firstMatch.exists ? flipTop : flipBottom
        let restored = current == flipTop ? flipBottom : flipTop
        tap(current, in: app)
        XCTAssertTrue(app.buttons[restored].firstMatch.waitForExistence(timeout: 8))
        tap("Schematic", in: app)
        XCTAssertTrue(app.buttons["Close Schematic"].firstMatch.waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        app.terminate()

        app.launch()
        try openPractice(in: app)
        XCTAssertTrue(app.buttons["Close Schematic"].firstMatch.waitForExistence(timeout: 10))
        tap("Close Schematic", in: app)
        XCTAssertTrue(app.buttons[restored].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Reference History"].firstMatch.isEnabled)
        tap("Reference History", in: app)
        tap("Net GND · Page 1", in: app)
        tap("Show in Schematic", in: app)
        XCTAssertTrue(app.buttons["Close Schematic"].firstMatch.waitForExistence(timeout: 10))
        tap("Close Schematic", in: app)
    }

    @MainActor
    func testUnifiedBoardToolbarOnIPad() throws {
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.orientation = .landscapeLeft
        defer { device.orientation = .portrait }
        app.launch()
        guard app.frame.width >= 1_360 else { throw XCTSkip("Requires a 12.9-inch iPad in landscape") }
        XCTAssertEqual(app.buttons.matching(identifier: "Open Board").count, 1)
        XCTAssertFalse(app.buttons["Folder"].exists)
        XCTAssertFalse(app.buttons["Recent"].exists)
        let emptyToolbar = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        emptyToolbar.name = "iPad toolbar with disabled Rotate"
        emptyToolbar.lifetime = .keepAlways
        add(emptyToolbar)
        try openPractice(in: app)
        if app.buttons["Close Schematic"].firstMatch.exists { tap("Show Board", in: app) }

        let title = app.staticTexts["LED Practice Board"].firstMatch
        XCTAssertTrue(title.exists)
        let schematic = app.buttons["Schematic"].firstMatch
        let history = app.buttons["Reference History"].firstMatch
        let titleCenter = (history.frame.maxX + schematic.frame.minX) / 2
        XCTAssertEqual(title.frame.midX, titleCenter, accuracy: 1)
        let diagram = app.buttons["Traces"].firstMatch
        let rotateLeft = app.buttons["Rotate Left"].firstMatch
        let rotateRight = app.buttons["Rotate Right"].firstMatch
        let measure = app.buttons["Measure"].firstMatch
        XCTAssertTrue(rotateLeft.isHittable)
        XCTAssertTrue(rotateRight.isHittable)
        XCTAssertEqual(rotateLeft.frame.maxX, rotateRight.frame.minX, accuracy: 1)
        XCTAssertEqual(rotateLeft.frame.midY, rotateRight.frame.midY, accuracy: 1)
        XCTAssertEqual(measure.frame.minX - rotateRight.frame.maxX, 6, accuracy: 1)
        rotateLeft.tap()
        rotateRight.tap()
        let map = app.buttons["Board Overview Map"].firstMatch
        let settings = app.buttons["Settings"].firstMatch
        let help = app.buttons["Help"].firstMatch
        for pair in [(title, schematic), (schematic, diagram), (diagram, map), (map, settings), (settings, help)] {
            XCTAssertLessThan(pair.0.frame.midX, pair.1.frame.midX)
            XCTAssertEqual(pair.0.frame.midY, pair.1.frame.midY, accuracy: pair.0 == title ? 10 : 1)
        }

        let mapWasSelected = map.isSelected
        map.tap()
        XCTAssertTrue(mapWasSelected != map.isSelected)
        map.tap()
        let toggles = [measure, app.buttons["Mirror"].firstMatch, map]
        let enabledForScreenshot = toggles.filter { !$0.isSelected }
        enabledForScreenshot.forEach { $0.tap() }
        for toggle in toggles { XCTAssertTrue(toggle.isSelected) }
        let activeTools = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        activeTools.name = "iPad toolbar with Measure, Mirror, and Map active"
        activeTools.lifetime = .keepAlways
        add(activeTools)
        enabledForScreenshot.forEach { $0.tap() }
        let first = app.buttons["Flip board. TOP side shown"].firstMatch
        let second = app.buttons["Flip board. BOTTOM side shown"].firstMatch
        let both = app.buttons["Rotate both sides 180° in place"].firstMatch
        if both.exists {
            both.press(forDuration: 1)
            tap("Return to Single Side", in: app)
        }
        let shown = first.exists ? first : second
        let flipped = first.exists ? second : first
        let originalFrame = shown.frame
        let topScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        topScreenshot.name = "iPad toolbar before flip"
        topScreenshot.lifetime = .keepAlways
        add(topScreenshot)
        shown.tap()
        XCTAssertTrue(flipped.waitForExistence(timeout: 8))
        XCTAssertEqual(flipped.frame, originalFrame)
        let bottomScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        bottomScreenshot.name = "iPad toolbar after flip"
        bottomScreenshot.lifetime = .keepAlways
        add(bottomScreenshot)
        flipped.press(forDuration: 1)
        tap("Show Both Sides", in: app)
        XCTAssertTrue(app.staticTexts["Both Sides"].firstMatch.waitForExistence(timeout: 8))
        tap("Schematic", in: app)
        XCTAssertTrue(app.buttons["Close Schematic"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(title.frame.midX, titleCenter, accuracy: 1)
        XCTAssertTrue(app.buttons["Show Board"].firstMatch.isSelected)
        tap("Show Board", in: app)
        both.press(forDuration: 1)
        tap("Return to Single Side", in: app)
        XCTAssertTrue(flipped.waitForExistence(timeout: 8))
    }

    @MainActor
    func testToolbarAndInfoBarSettingsPersist() throws {
        let app = XCUIApplication()
        app.launch()
        try openPractice(in: app)
        if app.buttons["Close Schematic"].firstMatch.exists { tap("Show Board", in: app) }
        tap("Settings", in: app)
        let labels = app.switches["Show Toolbar Labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 8))
        let originalLabels = labels.value as? String
        labels.tap()
        XCTAssertNotEqual(labels.value as? String, originalLabels)
        let settings = app.tables.firstMatch
        let size = settings.cells.containing(.staticText, identifier: "Text Size").firstMatch
        for _ in 0..<4 where !size.isHittable { settings.swipeUp() }
        size.tap()
        tap("19 pt", in: app)
        XCTAssertTrue(size.staticTexts["19 pt"].exists)
        tap("Done", in: app)
        app.terminate()
        app.launch()
        tap("Settings", in: app)
        XCTAssertTrue(labels.waitForExistence(timeout: 8))
        XCTAssertNotEqual(labels.value as? String, originalLabels)
        labels.tap()
        for _ in 0..<4 where !size.isHittable { settings.swipeUp() }
        XCTAssertTrue(size.staticTexts["19 pt"].exists)
        let reset = settings.staticTexts["Reset Info Bar"]
        if !reset.isHittable { settings.swipeUp() }
        reset.tap()
        XCTAssertTrue(size.staticTexts["11 pt"].exists)
    }

    @MainActor
    private func openPractice(in app: XCUIApplication) throws {
        tap("Library", in: app)
        let practice = app.staticTexts["LED Practice Board"].firstMatch
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        practice.tap()
        let diagnostics = app.buttons["Diagnostics"].firstMatch
        let schematic = app.buttons["Close Schematic"].firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            schematic.exists || (diagnostics.exists && diagnostics.isEnabled)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 25), .completed)
    }

    @MainActor
    private func tap(_ label: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let query = app.buttons[label].firstMatch
        let alternative = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        let control = label == "Help" ? alternative : query
        guard control.waitForExistence(timeout: 15) else {
            XCTFail("Missing control \(label) in \(app.debugDescription)", file: file, line: line)
            return
        }
        control.tap()
    }

    @MainActor
    private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        let scrolling = app.collectionViews.firstMatch
        for _ in 0..<8 where !element.isHittable {
            if scrolling.exists { scrolling.swipeUp() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable)
    }
}
