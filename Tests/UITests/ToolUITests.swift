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
        app.buttons["choice.strong"].tap()
        XCTAssertTrue(app.buttons["choice.strong"].isSelected)
        shot("layout-form-compress")
        runTool("Compress")
        expectResult(files: 1, detail: "3 pages")
    }
    func testSplit() {
        open("split-ranges", in: "organize", files: [pdf(4)])
        XCTAssertTrue(app.buttons["part.2"].waitForExistence(timeout: 10))
        app.buttons["cut.1"].tap()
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
        app.buttons["Turn right"].tap()
        XCTAssertEqual(element("page.1").value as? String, "Turned 90 degrees")
        shot("layout-page-grid")
        runTool()
        expectResult(files: 1, detail: "3 pages")
    }
    func testEncrypt() {
        open("encrypt", in: "protect", files: [pdf(2)])
        let first = app.secureTextFields["password.Password"], second = app.secureTextFields["password.Type it again"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap(); first.typeText("Correct horse 9")
        second.tap(); second.typeText("Correct horse")
        XCTAssertTrue(app.staticTexts["Passwords don't match yet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["run"].isEnabled)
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
        XCTAssertFalse(app.buttons["run"].isEnabled, "Page 9 doesn't exist")
        app.buttons["All"].tap()
        runTool("Export 3 images")
        expectResult(files: 3, detail: "jpg")
        shot("result-pictures")
    }

    // MARK: Around a job

    func testSaveUndoAndLeave() {
        open("rotate", in: "organize", files: [pdf(1)])
        app.buttons["Turn right"].tap()
        runTool()
        expectResult(files: 1, detail: "1 page")
        app.buttons["save"].tap()
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        shot("result-saved")
        undo.tap()
        app.buttons["close"].tap()
        let leave = app.buttons["Leave without saving"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "After undo the file is unsaved again, so leaving must ask first")
        shot("result-not-saved")
        leave.tap()
        XCTAssertTrue(app.buttons["tool-rotate"].waitForExistence(timeout: 10), "Done goes back to the list of tools")
    }
    func testLeavingUnsavedWorkAsksFirst() {
        open("rotate", in: "organize", files: [pdf(2)])
        app.buttons["Turn right"].tap()
        app.buttons["leave"].tap()
        let stay = app.buttons["Keep working"]
        XCTAssertTrue(stay.waitForExistence(timeout: 5), "Turned pages must not be thrown away without a question")
        shot("tool-leave")
        stay.tap()
        XCTAssertEqual(element("page.1").value as? String, "Turned 90 degrees")
        app.buttons["leave"].tap()
        let leave = app.buttons["leave-now"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5))
        leave.tap()
        XCTAssertTrue(app.buttons["tool-rotate"].waitForExistence(timeout: 10))
    }
    func testStopKeepsTheOptions() {
        open("to-png", in: "export", files: [pdf(400)])
        app.buttons["run"].tap()
        XCTAssertTrue(app.staticTexts["working"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("progress").exists)
        shot("progress")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 5))
        shot("progress-stop")
        app.buttons["stop"].tap()
        XCTAssertTrue(app.buttons["run"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["resultTitle"].exists)
    }
    func testDamagedFileOffersRepair() {
        open("rotate", in: "organize", files: [Data("%PDF-1.4 this is not a real file".utf8)])
        XCTAssertTrue(app.staticTexts["errorTitle"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Repair this file"].exists)
        shot("error")
    }
    func testWatermarkOptions() {
        open("watermark-text", in: "edit", files: [pdf(2)])
        let text = app.textFields["option.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap(); text.typeText(" COPY")
        app.buttons["choice.tiled"].tap()
        XCTAssertTrue(element("preview").exists)
        // The preview redraws a quarter of a second after the last change.
        _ = app.staticTexts["never"].waitForExistence(timeout: 2)
        shot("form-watermark")
    }
    func testOtherLayouts() {
        for (tool, group, files) in [("bookmarks", "edit", 1), ("compare", "organize", 2), ("reorder", "organize", 1), ("inspect", "optimize", 1), ("sign", "edit", 1), ("ocr", "scan", 1)] {
            app.terminate()
            open(tool, in: group, files: (0..<files).map { pdf(3 + $0) })
            _ = app.staticTexts["never"].waitForExistence(timeout: 2)
            shot("layout-\(tool)")
        }
    }

    // MARK: Helpers

    /// Starts the app, picks the tool in its group and pastes the files into the sheet that asks for them.
    private func open(_ tool: String, in group: String, files: [Data], line: UInt = #line) {
        UIPasteboard.general.items = files.map { ["com.adobe.pdf": $0] }
        app.launch()
        let tab = app.buttons["Tools"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Tools tab is missing", line: line)
        tab.tap()
        tapWhenVisible(app.buttons["group-\(group)"], line: line)
        tapWhenVisible(app.buttons["tool-\(tool)"], line: line)
        tapWhenVisible(app.buttons["source-paste"], line: line)
        allowPaste()
        let ready = app.buttons["run"].firstMatch, broken = app.staticTexts["errorTitle"]
        let deadline = Date().addingTimeInterval(20)
        while !ready.exists, !broken.exists, Date() < deadline { _ = ready.waitForExistence(timeout: 1) }
    }
    /// iOS asks before an app reads what another app copied.
    private func allowPaste() {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        if system.waitForExistence(timeout: 3) { system.tap() } else if app.alerts.buttons["Allow Paste"].exists { app.alerts.buttons["Allow Paste"].tap() }
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func reveal(_ e: XCUIElement) { for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp() } }
    private func tapWhenVisible(_ e: XCUIElement, line: UInt) {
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
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, "The button never became ready", line: line)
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
    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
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
