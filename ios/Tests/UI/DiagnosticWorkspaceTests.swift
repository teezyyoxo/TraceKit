import XCTest

final class DiagnosticWorkspaceTests: XCTestCase {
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
    private func openPractice(in app: XCUIApplication) throws {
        tap("Help", in: app)
        tap("Open Practice Board", in: app)
        let diagnostics = app.buttons["Diagnostics"].firstMatch
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 20))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: diagnostics)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 12), .completed)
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
