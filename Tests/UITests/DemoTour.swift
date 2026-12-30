import XCTest

/// A calm walk through the real app, filmed for the demo video. It checks little on purpose; the other tests do that.
@MainActor final class DemoTour: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() async throws { continueAfterFailure = true; app = XCUIApplication() }

    func testTour() {
        // First launch
        app.launchArguments = ["-onboarding", "-noads"]
        app.launch()
        hold(2.2)
        tap(app.buttons["Continue"]); hold(1.8)
        tap(app.buttons["Continue"]); hold(1.8)
        tap(app.buttons["I'll do this later"]); hold(1.6)

        // Coming back: a file, what the app suggests, and a tool
        app.launchArguments = ["-uitest", "-noads"]
        app.launch()
        hold(2.4)
        file("Lease agreement"); hold(2)
        tap(find("suggestion-sign")); hold(1.6)
        sign()
        close()

        // Finding a tool with an everyday word
        app.launch()
        hold(1.4)
        tap(find("tab-tools")); hold(1.4)
        app.swipeUp(velocity: .slow); hold(0.6); app.swipeDown(velocity: .slow); hold(0.5)
        tap(find("group-layout")); hold(1.4)
        back()
        tap(find("tab-home")); hold(0.8)
        tap(find("search")); hold(0.7)
        let field = app.textFields["search-field"]
        if field.waitForExistence(timeout: 4) { field.typeText("shrink") }
        hold(1.4)

        // A watermark with a live preview
        app.launch()
        hold(1.2)
        file("Lease agreement"); hold(1)
        pick("watermark", tool: "watermark-text"); hold(1.8)
        tap(app.buttons["choice.tiled"]); hold(1.8)
        tap(find("run"))
        _ = app.staticTexts["resultTitle"].waitForExistence(timeout: 30); hold(2)
        close()

        // Reading a scan takes a moment, which shows a tool at work
        app.launch()
        hold(1)
        file("Lease agreement"); hold(0.8)
        pick("searchable", tool: "ocr"); hold(1.2)
        tap(app.switches["option.skipText"]); hold(0.8)
        tap(find("run"))
        _ = app.staticTexts["resultTitle"].waitForExistence(timeout: 60); hold(2.4)
    }

    /// Searches from the file screen and opens a tool for that file.
    private func pick(_ word: String, tool: String) {
        app.swipeUp(velocity: .slow)
        tap(find("search")); hold(0.4)
        let field = app.textFields["search-field"]
        if field.waitForExistence(timeout: 4) { field.typeText(word) }
        hold(0.8)
        tap(find("tool-\(tool)"))
    }
    private func sign() {
        tap(find("new-signature")); hold(0.8)
        let pad = find("signature-pad")
        guard pad.waitForExistence(timeout: 4) else { return }
        for (a, b) in [((0.18, 0.72), (0.34, 0.24)), ((0.34, 0.28), (0.46, 0.76)), ((0.46, 0.7), (0.62, 0.4)), ((0.6, 0.44), (0.86, 0.55))] {
            point(pad, a).press(forDuration: 0.02, thenDragTo: point(pad, b), withVelocity: .fast, thenHoldForDuration: 0.02)
        }
        hold(0.7)
        tap(find("save-signature")); hold(0.8)
        point(app, (0.5, 0.55)).tap(); hold(1.4)
        tap(find("run"))
        _ = app.staticTexts["resultTitle"].waitForExistence(timeout: 30); hold(2.2)
    }
    private func close() { let done = app.buttons["Done"].firstMatch; if done.waitForExistence(timeout: 2) { done.tap(); hold(1) } }
    private func file(_ name: String) { tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch) }
    private func back() { let b = app.navigationBars.buttons.element(boundBy: 0); if b.waitForExistence(timeout: 3) { b.tap(); hold(0.7) } }
    private func tap(_ e: XCUIElement, line: UInt = #line) { if e.waitForExistence(timeout: 8) { e.tap() } else { XCTFail("Missing: \(e)", line: line) } }
    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func point(_ e: XCUIElement, _ p: (Double, Double)) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: p.0, dy: p.1)) }
    private func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
