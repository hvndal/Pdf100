import UIKit
import XCTest

/// Works on a page the way a person does: opens a tool from the Tools tab, places something, and saves.
@MainActor final class EditorUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-noads"]
    }

    func testSign() {
        open("sign", in: "edit")
        shot("editor-sign-empty")
        tap("new-signature")
        let pad = element("signature-pad")
        XCTAssertTrue(pad.waitForExistence(timeout: 5))
        XCTAssertTrue(holds(app.buttons["save-signature"], "enabled == false"), "There is nothing to save yet")
        for (from, to) in [((0.2, 0.7), (0.4, 0.25)), ((0.4, 0.3), (0.55, 0.75)), ((0.5, 0.6), (0.85, 0.5))] { drag(pad, from, to) }
        shot("editor-signature-pad")
        tap("save-signature")
        XCTAssertTrue(element("saved-signature").waitForExistence(timeout: 5))
        XCTAssertTrue(holds(pad, "exists == false"), "The pad closes")
        // The new signature is in hand, so the next tap places it.
        touch(0.5, 0.6)
        expectMarks(1)
        shot("editor-sign-placed")
        tap("spread")
        tap("spread-now")
        XCTAssertTrue(holds(element("spread-now"), "exists == false"), "The sheet closes")
        shot("editor-sign-more-pages")
        save()
        shot("editor-sign-result")
    }
    func testRedact() {
        open("redact", in: "protect")
        XCTAssertTrue(holds(app.buttons["run"], "enabled == false"))
        drag(canvas, (0.1, 0.3), (0.6, 0.36))
        expectMarks(1)
        shot("editor-redact-box")
        tap("find-text")
        let field = app.textFields["find-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("4821\n")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 matches marked.'")).firstMatch.waitForExistence(timeout: 10))
        expectMarks(2)
        XCTAssertTrue(app.buttons["Redact 3 areas"].waitForExistence(timeout: 5))
        shot("editor-redact-found")
        tap("run")
        XCTAssertTrue(app.staticTexts["Remove 3 areas for good?"].waitForExistence(timeout: 5), "Redacting must ask first")
        shot("editor-redact-confirm")
        tap("redact-now")
        expectResult()
        shot("editor-redact-result")
    }
    func testAnnotate() {
        open("annotate", in: "edit")
        // Over the first line of text, which starts 72 points from the left and 100 from the top.
        drag(canvas, (0.14, 0.135), (0.4, 0.135))
        expectMarks(1)
        tap("tool-choice-pen")
        drag(canvas, (0.2, 0.4), (0.7, 0.5))
        expectMarks(2)
        tap("tool-choice-arrow")
        drag(canvas, (0.2, 0.7), (0.6, 0.6))
        expectMarks(3)
        shot("editor-annotate")
        tap("undo-mark"); expectMarks(2)
        tap("redo-mark"); expectMarks(3)
        tap("leave")
        XCTAssertTrue(app.buttons["Keep working"].waitForExistence(timeout: 5), "Leaving with marks must ask first")
        shot("editor-leave")
        app.buttons["Keep working"].tap()
        XCTAssertTrue(holds(app.buttons["Keep working"], "exists == false"))
        save()
        shot("editor-annotate-result")
    }
    func testCrop() {
        open("crop", in: "layout")
        XCTAssertTrue(holds(app.buttons["run"], "enabled == false"), "The whole page is nothing to crop")
        drag(canvas, (0.98, 0.98), (0.8, 0.75))
        XCTAssertTrue(holds(app.buttons["run"], "enabled == true"))
        shot("editor-crop")
        save()
        shot("editor-crop-result")
    }
    func testAddText() {
        open("add-content", in: "edit")
        tap("add-text")
        touch(0.2, 0.3)
        let text = element("page-text")
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        // Typing before the keyboard is up fails. It never shows if the simulator uses the Mac's own.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        text.typeText("Agreed")
        shot("editor-text-typing")
        // A tap next to the text finishes it.
        touch(0.8, 0.3)
        expectMarks(1)
        shot("editor-text-placed")
        save()
        shot("editor-text-result")
    }

    // MARK: Helpers

    private var canvas: XCUIElement { element("page-canvas") }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func tap(_ id: String, line: UInt = #line) {
        let e = element(id)
        _ = e.waitForExistence(timeout: 10)
        // Long lists only make the rows near the screen.
        for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp() }
        XCTAssertTrue(e.exists, "\(id) is missing", line: line)
        e.tap()
    }
    /// Checks something that may take a moment to become true. Asking a missing element for more than its existence would fail the test at once.
    private func holds(_ e: XCUIElement, _ condition: String, _ seconds: TimeInterval = 5) -> Bool {
        let whole = NSPredicate(format: condition.hasPrefix("exists") ? condition : "exists == true AND \(condition)")
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: whole, object: e)], timeout: seconds) == .completed
    }
    private func point(_ e: XCUIElement, _ p: (Double, Double)) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: p.0, dy: p.1)) }
    private func touch(_ x: Double, _ y: Double) { point(canvas, (x, y)).tap() }
    private func drag(_ e: XCUIElement, _ from: (Double, Double), _ to: (Double, Double)) { point(e, from).press(forDuration: 0.05, thenDragTo: point(e, to)) }
    /// How many marks are on the page that is shown.
    private func expectMarks(_ count: Int, line: UInt = #line) {
        let marks = app.descendants(matching: .any).matching(identifier: "mark")
        let deadline = Date().addingTimeInterval(8)
        while marks.count != count, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(marks.count, count, line: line)
    }
    private func save(line: UInt = #line) {
        let run = app.buttons["run"].firstMatch
        XCTAssertTrue(holds(run, "enabled == true", 10), "There should be something to save", line: line)
        run.tap()
        expectResult(line: line)
    }
    private func expectResult(line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["resultTitle"].waitForExistence(timeout: 40), "No result", line: line)
        XCTAssertTrue(element("output").waitForExistence(timeout: 10), line: line)
    }
    private func shot(_ name: String) {
        // Lets the last animation finish.
        Thread.sleep(forTimeInterval: 0.8)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    /// Opens a tool from the Tools tab with a two page PDF that was copied in another app.
    private func open(_ tool: String, in group: String, line: UInt = #line) {
        UIPasteboard.general.items = [["com.adobe.pdf": pdf()]]
        app.launch()
        let tab = app.buttons["Tools"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Tools tab is missing", line: line)
        // The opening animation covers the tabs for a moment.
        _ = holds(tab, "hittable == true")
        tab.tap()
        tap("group-\(group)", line: line); tap("tool-\(tool)", line: line); tap("source-paste", line: line)
        // iOS asks before an app reads what another app copied, sooner or later.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        let deadline = Date().addingTimeInterval(30)
        while !canvas.waitForExistence(timeout: 1), Date() < deadline { if allow.exists { allow.tap() } }
        XCTAssertTrue(canvas.exists, "The page is missing", line: line)
    }
    private func pdf() -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for n in 1...2 {
                c.beginPage()
                let lines = ["Agreement about account 4821", "Page \(n) of the copy", "Signed by both sides below"]
                for (i, l) in lines.enumerated() { (l as NSString).draw(at: CGPoint(x: 72, y: 100 + Double(i) * 34), withAttributes: [.font: UIFont.systemFont(ofSize: 20)]) }
                UIBezierPath(rect: CGRect(x: 300, y: 640, width: 200, height: 1)).fill()
            }
        }
    }
}
