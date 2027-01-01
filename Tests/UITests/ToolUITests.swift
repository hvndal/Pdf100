import UIKit
import XCTest

/// Runs tools the way a person does: from the Tools tab, with a file that was copied in another app, to the finished file.
@MainActor final class ToolUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-noads"]
    }

    // MARK: Whole jobs

    func testMerge() {
        open("merge", in: "organize", files: [pdf(3), pdf(2)])
        shot("layout-file-list")
        runTool("Merge 2 files")
        expectResult(files: 1, detail: "5 pages")
        shot("result-merge")
    }
    func testCompress() {
        open("compress", in: "optimize", files: [pdf(3)])
        tap(app.buttons["choice.strong"])
        expect(app.buttons["choice.strong"], "selected == true")
        shot("layout-form-compress")
        runTool("Compress")
        expectResult(files: 1, detail: "3 pages")
    }
    func testSplit() {
        open("split-ranges", in: "organize", files: [pdf(4)])
        XCTAssertTrue(app.buttons["part.2"].waitForExistence(timeout: 10))
        tap(app.buttons["cut.1"])
        shot("layout-parts")
        runTool("Split into 3 files")
        expectResult(files: 3, detail: "2 pages")
        shot("result-several-files")
    }
    func testRotateOnePage() {
        open("rotate", in: "organize", files: [pdf(3)])
        let page = element("page.1")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        page.tap()
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        tap(app.buttons["Turn right"])
        expect(element("page.1"), "value == 'Turned 90 degrees'")
        shot("layout-page-grid")
        runTool()
        expectResult(files: 1, detail: "3 pages")
    }
    /// The number sits in the bar that makes room for the keyboard, so the bar must stay while it is typed.
    func testDuplicateWithTypedNumber() {
        open("duplicate-pages", in: "organize", files: [pdf(2)])
        tap(element("page.1"))
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        let copies = typeNumber("Copies", "3")
        runTool()
        expectResult(files: 1, detail: "\(2 + copies) pages")
    }
    func testSplitWithTypedNumber() {
        open("split-every", in: "organize", files: [pdf(3)])
        let pages = typeNumber("Pages in each file", "1")
        XCTAssertGreaterThan(pages, 2)
        XCTAssertTrue(app.buttons["run"].waitForExistence(timeout: 5), "The main button comes back when the number is done")
    }
    func testEncrypt() {
        open("encrypt", in: "protect", files: [pdf(2)])
        let first = app.secureTextFields["password.Password"], second = app.secureTextFields["password.Type it again"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap(); first.typeText("Correct horse 9")
        second.tap(); second.typeText("Correct horse")
        XCTAssertTrue(app.staticTexts["Passwords don't match yet."].waitForExistence(timeout: 5))
        expect(app.buttons["run"], "enabled == false")
        second.typeText(" 9")
        shot("layout-form-password")
        runTool("Lock file")
        expectResult(files: 1, detail: "Locked")
    }
    func testPageNumbers() {
        open("page-numbers", in: "layout", files: [pdf(3)])
        XCTAssertTrue(element("preview").waitForExistence(timeout: 10))
        shot("layout-form-page-numbers")
        runTool("Add numbers")
        expectResult(files: 1, detail: "3 pages")
    }
    func testPagesToPictures() {
        open("to-jpg", in: "export", files: [pdf(3)])
        let pages = app.textFields["pages"]
        reveal(pages)
        pages.tap(); pages.typeText("9\n")
        expect(app.buttons["run"], "enabled == false", "Page 9 doesn't exist")
        tap(app.buttons["All"])
        runTool("Export 3 images")
        expectResult(files: 3, detail: "jpg")
        shot("result-pictures")
    }

    // MARK: Around a job

    func testSaveUndoAndLeave() {
        open("rotate", in: "organize", files: [pdf(1)])
        tap(app.buttons["Turn right"])
        runTool()
        expectResult(files: 1, detail: "1 page")
        tap(app.buttons["save"])
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        // The offer to undo leaves after five seconds.
        shot("result-saved", settle: 0)
        undo.tap()
        expect(app.buttons["save"], "enabled == true", "After undo the file can be saved again")
        tap(app.buttons["close"])
        let leave = app.buttons["Leave without saving"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "After undo the file is unsaved again, so leaving must ask first")
        XCTAssertTrue(app.staticTexts["This file isn't saved yet"].exists)
        shot("result-not-saved")
        leave.tap()
        XCTAssertTrue(app.buttons["tool-rotate"].waitForExistence(timeout: 10), "Done goes back to the list of tools")
    }
    func testLeavingUnsavedWorkAsksFirst() {
        open("rotate", in: "organize", files: [pdf(2)])
        tap(app.buttons["Turn right"])
        tap(app.buttons["leave"])
        let stay = app.buttons["Keep working"]
        XCTAssertTrue(stay.waitForExistence(timeout: 5), "Turned pages must not be thrown away without a question")
        shot("tool-leave")
        stay.tap()
        expect(stay, "exists == false")
        expect(element("page.1"), "value == 'Turned 90 degrees'")
        tap(app.buttons["leave"])
        let leave = app.buttons["leave-now"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5))
        leave.tap()
        XCTAssertTrue(app.buttons["tool-rotate"].waitForExistence(timeout: 10))
    }
    func testStopKeepsTheOptions() {
        // Enough pages that the job is still running when the test gets to stopping it.
        open("to-png", in: "export", files: [pdf(1000)])
        runTool()
        XCTAssertTrue(app.staticTexts["working"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("progress").waitForExistence(timeout: 5))
        shot("progress")
        tap(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 5))
        shot("progress-stop")
        app.buttons["stop"].tap()
        XCTAssertTrue(app.buttons["run"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["resultTitle"].exists)
    }
    func testDamagedFileOffersRepair() {
        open("rotate", in: "organize", files: [Data("%PDF-1.4 this is not a real file".utf8)])
        XCTAssertTrue(app.staticTexts["errorTitle"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Repair this file"].waitForExistence(timeout: 5))
        shot("error")
    }
    func testWatermarkOptions() {
        open("watermark-text", in: "edit", files: [pdf(2)])
        let text = app.textFields["option.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap(); text.typeText(" COPY")
        tap(app.buttons["choice.tiled"])
        XCTAssertTrue(element("preview").waitForExistence(timeout: 10))
        // The preview redraws a quarter of a second after the last change.
        _ = app.staticTexts["never"].waitForExistence(timeout: 2)
        shot("form-watermark")
    }
    // One test each, because the time a single test may take is limited.
    func testLayoutBookmarks() { layout("bookmarks", in: "edit") }
    func testLayoutCompare() { layout("compare", in: "organize", files: 2) }
    func testLayoutReorder() { layout("reorder", in: "organize") }
    func testLayoutInspect() { layout("inspect", in: "optimize") }
    func testLayoutSign() { layout("sign", in: "edit") }
    func testLayoutRecognizeText() { layout("ocr", in: "scan") }

    // MARK: Helpers

    private func layout(_ tool: String, in group: String, files: Int = 1) {
        open(tool, in: group, files: (0..<files).map { pdf(3 + $0) })
        shot("layout-\(tool)", settle: 2)
    }
    /// Types into a number field and closes the keyboard. Returns what the field says, because the cursor can land on either side of the old number.
    private func typeNumber(_ title: String, _ digits: String, line: UInt = #line) -> Int {
        let field = app.textFields["number.\(title)"], done = app.buttons["number-done"]
        tap(field, line: line)
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Number keyboards need a button that closes them", line: line)
        field.typeText(digits)
        expect(field, "value CONTAINS '\(digits)'", "What is typed must arrive", line: line)
        done.tap()
        expect(done, "exists == false", line: line)
        return Int(field.value as? String ?? "") ?? 0
    }
    /// Starts the app, picks the tool in its group and pastes the files into the sheet that asks for them.
    private func open(_ tool: String, in group: String, files: [Data], line: UInt = #line) {
        UIPasteboard.general.items = files.map { ["com.adobe.pdf": $0] }
        app.launch()
        let tab = app.buttons["Tools"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Tools tab is missing", line: line)
        // The opening animation covers the tabs for a moment.
        _ = holds(tab, "hittable == true", 5)
        tab.tap()
        tap(app.buttons["group-\(group)"], line: line)
        tap(app.buttons["tool-\(tool)"], line: line)
        tap(app.buttons["source-paste"], line: line)
        // iOS asks before an app reads what another app copied, sooner or later.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        // "Attachments and details" has nothing to run until something changes, so its button is another one.
        let ready = app.buttons.matching(NSPredicate(format: "identifier IN {'run', 'attach'}")).firstMatch, broken = app.staticTexts["errorTitle"]
        let deadline = Date().addingTimeInterval(30)
        while !ready.waitForExistence(timeout: 1), !broken.exists, Date() < deadline { if allow.exists { allow.tap() } }
        XCTAssertTrue(ready.exists || broken.exists, "The tool didn't open", line: line)
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func reveal(_ e: XCUIElement) { for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp() } }
    /// Checks something that may take a moment to become true. Asking a missing element for more than its existence would fail the test at once.
    private func holds(_ e: XCUIElement, _ condition: String, _ seconds: TimeInterval = 5) -> Bool {
        let whole = NSPredicate(format: condition.hasPrefix("exists") ? condition : "exists == true AND \(condition)")
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: whole, object: e)], timeout: seconds) == .completed
    }
    private func expect(_ e: XCUIElement, _ condition: String, _ why: String = "", line: UInt = #line) { XCTAssertTrue(holds(e, condition), why.isEmpty ? "\(e): \(condition)" : why, line: line) }
    /// Waits for something, scrolls to it if it is further down, and taps it.
    private func tap(_ e: XCUIElement, line: UInt = #line) {
        _ = e.waitForExistence(timeout: 10)
        reveal(e)
        XCTAssertTrue(e.exists, "\(e) didn't appear", line: line)
        e.tap()
    }
    /// Presses the main button, checking that it says what will happen.
    private func runTool(_ title: String? = nil, line: UInt = #line) {
        let button = app.buttons["run"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), line: line)
        if let title { XCTAssertEqual(button.label, title, line: line) }
        XCTAssertTrue(holds(button, "enabled == true", 10), "The button never became ready", line: line)
        button.tap()
    }
    /// Waits for the result and checks how many files there are and what the first one says about itself.
    private func expectResult(files: Int, detail: String, line: UInt = #line) {
        let title = app.staticTexts["resultTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 90), "No result", line: line)
        if files > 1 { XCTAssertEqual(title.label, "\(files) files ready", line: line) } else { XCTAssertTrue(title.label.hasPrefix("Done"), title.label, line: line) }
        let rows = app.buttons.matching(identifier: "output")
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", detail), object: rows.element(boundBy: files > 1 ? files - 1 : 0))
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 10), .completed, "The file doesn't say “\(detail)”", line: line)
        XCTAssertEqual(rows.count, files, line: line)
    }
    private func shot(_ name: String, settle: TimeInterval = 0.6) {
        Thread.sleep(forTimeInterval: settle)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }
    private func pdf(_ pages: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { c in
            for n in 1...pages {
                c.beginPage()
                ("Chapter \(n)" as NSString).draw(at: CGPoint(x: 60, y: 70), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 32)])
                let words = Array(repeating: "A few lines of plain text to work with.", count: 14).joined(separator: "\n")
                (words as NSString).draw(in: CGRect(x: 60, y: 140, width: 470, height: 600), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
    }
}
