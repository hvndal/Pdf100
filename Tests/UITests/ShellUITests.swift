import XCTest

/// Walks through every shell screen and keeps a picture of each.
final class ShellUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// Dark mode belongs to the phone, not the app, so it would stay on for every later test.
    override func tearDown() async throws { await MainActor.run { XCUIDevice.shared.appearance = .light } }

    @MainActor private func launch(_ arguments: [String] = ["-uitest"], dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }
    @MainActor private func keep(_ name: String, settle: TimeInterval = 0.8) {
        // Lets the last animation finish, so the picture shows the screen at rest.
        Thread.sleep(forTimeInterval: settle)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    /// Finds something by identifier whatever kind of element it became.
    @MainActor private func find(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @MainActor private func tap(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = find(id, in: app)
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(id) is missing", file: file, line: line)
        // The opening animation or a closing sheet can still cover it.
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: e)], timeout: 5)
        e.tap()
    }
    @MainActor private func expect(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10), "“\(text)” is missing", file: file, line: line)
    }

    @MainActor func testOnboarding() {
        let app = launch(["-onboarding"])
        expect("All your PDF tools in one place", in: app); keep("01 Welcome")
        app.buttons["Continue"].tap()
        expect("Your files stay on your iPhone", in: app); keep("02 Privacy")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Choose a file"].waitForExistence(timeout: 5)); keep("03 First file")
        app.buttons["I'll do this later"].tap()
        expect("What do you need to do?", in: app); keep("04 Home, first time")
    }
    @MainActor func testSkipOnboarding() {
        let app = launch(["-onboarding"])
        tap("skip", in: app)
        XCTAssertTrue(find("tab-home", in: app).waitForExistence(timeout: 10))
    }

    @MainActor func testHomeAndFileScreen() {
        let app = launch()
        expect("Lease agreement.pdf", in: app); keep("05 Home")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Lease agreement.pdf'")).firstMatch.tap()
        XCTAssertTrue(find("suggestion-sign", in: app).waitForExistence(timeout: 10)); keep("06 File screen")
        tap("open-file", in: app)
        XCTAssertTrue(find("tools-for-file", in: app).waitForExistence(timeout: 10)); keep("07 Viewer")
        tap("tools-for-file", in: app)
        XCTAssertTrue(find("suggestion-sign", in: app).waitForExistence(timeout: 10))
    }
    @MainActor func testSearch() {
        let app = launch()
        tap("search", in: app)
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); keep("08 Search, ready")
        field.tap()
        field.typeText("shrink")
        XCTAssertTrue(find("tool-compress", in: app).waitForExistence(timeout: 5)); keep("09 Search, results")
        app.buttons["Clear"].firstMatch.tap()
        field.tap()
        field.typeText("zzzz")
        expect("No tool for", in: app); keep("10 Search, nothing found")
        app.buttons["Browse all tools"].tap()
        XCTAssertTrue(find("group-organize", in: app).waitForExistence(timeout: 5))
    }
    @MainActor func testToolsAndGroup() {
        let app = launch()
        tap("tab-tools", in: app)
        XCTAssertTrue(find("group-organize", in: app).waitForExistence(timeout: 5)); keep("11 Tools")
        tap("group-organize", in: app)
        XCTAssertTrue(find("tool-merge", in: app).waitForExistence(timeout: 5)); keep("12 Group")
        tap("tool-merge", in: app)
        XCTAssertTrue(find("source-files", in: app).waitForExistence(timeout: 5)); keep("13 Add a file")
    }
    @MainActor func testFilesDeleteAndUndo() {
        let app = launch()
        tap("tab-files", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Invoice 0423.pdf'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); keep("14 Files")
        row.swipeLeft(velocity: .slow)
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5)); keep("15 Files, swipe")
        delete.tap()
        let undo = find("undo", in: app)
        // The offer to undo leaves after five seconds.
        XCTAssertTrue(undo.waitForExistence(timeout: 10)); keep("16 Files, undo", settle: 0)
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }
    @MainActor func testEmpty() {
        let app = launch(["-uitest", "-empty"])
        XCTAssertTrue(find("tab-files", in: app).waitForExistence(timeout: 10))
        tap("tab-files", in: app); keep("17 Files, empty")
    }
    @MainActor func testLockedFile() {
        let app = launch(["-uitest", "-locked"])
        expect("Locked statement.pdf", in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Locked statement.pdf'")).firstMatch.tap()
        let field = app.secureTextFields["password"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("wrong")
        app.buttons["Unlock"].tap()
        expect("That password didn't work", in: app); keep("18 Locked file")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "hunter2")
        app.buttons["Unlock"].tap()
        XCTAssertTrue(find("suggestion-unlock", in: app).waitForExistence(timeout: 10)); keep("19 Unlocked file")
    }
    @MainActor func testSettings() {
        let app = launch()
        tap("settings", in: app)
        XCTAssertTrue(find("paper", in: app).waitForExistence(timeout: 5)); keep("20 Settings")
        tap("remove-ads", in: app)
        expect("One payment. Yours for good.", in: app); keep("21 Remove ads")
        tap("close-unlock", in: app)
        tap("privacy", in: app); expect("Ads come from Google", in: app); keep("22 Privacy statement"); goBack(app)
        tap("shortcuts", in: app); expect("Shortcuts app", in: app); keep("23 Siri and Shortcuts"); goBack(app)
        tap("licenses", in: app); expect("qpdf", in: app); keep("24 Licenses")
    }
    @MainActor private func goBack(_ app: XCUIApplication) { app.navigationBars.buttons.element(boundBy: 0).tap() }

    @MainActor func testDark() {
        let app = launch(dark: true)
        expect("Lease agreement.pdf", in: app); keep("25 Home, dark")
        tap("tab-tools", in: app)
        XCTAssertTrue(find("group-organize", in: app).waitForExistence(timeout: 5)); keep("26 Tools, dark")
    }
    @MainActor func testDeepLink() throws {
        let app = launch()
        XCTAssertTrue(find("tab-home", in: app).waitForExistence(timeout: 10))
        app.open(try XCTUnwrap(URL(string: "pdf100://tool/compress")))
        XCTAssertTrue(find("source-files", in: app).waitForExistence(timeout: 10))
    }
}
