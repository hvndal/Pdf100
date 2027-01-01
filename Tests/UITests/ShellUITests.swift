import UIKit
import XCTest

/// Walks through every shell screen and keeps a picture of each.
final class ShellUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ arguments: [String] = ["-uitest"], dark: Bool = false, shares: [String] = [], file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = XCUIApplication()
        // The phone's own switch doesn't always reach the simulator, so the app is asked directly.
        app.launchArguments = arguments + (dark ? ["-dark"] : [])
        app.launchEnvironment["SHARES"] = shares.joined(separator: "|")
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), file: file, line: line)
        if dark {
            // The opening animation has a color of its own.
            var tries = 0
            while !isDark(), tries < 12 { Thread.sleep(forTimeInterval: 1); tries += 1 }
            XCTAssertTrue(isDark(), "The screen should be dark", file: file, line: line)
        }
        return app
    }
    /// True if most of the screen is dark.
    @MainActor private func isDark() -> Bool {
        let side = 16
        guard let screen = XCUIScreen.main.screenshot().image.cgImage,
              let small = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        small.draw(screen, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let bytes = small.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let dark = (0..<side * side).filter { Int(bytes[$0 * 4]) + Int(bytes[$0 * 4 + 1]) + Int(bytes[$0 * 4 + 2]) < 3 * 110 }
        return dark.count > side * side / 2
    }
    /// Goes to the Home Screen and comes back. A file named in SHARES arrives in between, as if it was shared from another app.
    @MainActor private func leaveAndReturn(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        // Gives the app time to notice. It may or may not be suspended by then.
        _ = app.wait(for: .runningBackgroundSuspended, timeout: 3)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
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
        let all = app.descendants(matching: .any).matching(identifier: id)
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 10), "\(id) is missing", file: file, line: line)
        touchable(all).tap()
    }
    /// XCTest also lists what is on tabs nobody can see, so this takes the one a finger can reach.
    /// The opening animation or a closing sheet can still cover it, so it gets a few seconds.
    @MainActor private func touchable(_ all: XCUIElementQuery) -> XCUIElement {
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            if let e = all.allElementsBoundByIndex.first(where: { $0.isHittable }) { return e }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return all.firstMatch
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
        expect("What do you need to do?", in: app)
        XCTAssertTrue(find("add-file", in: app).waitForExistence(timeout: 10), "The first time there are no files, so Home asks for one")
        keep("04 Home, first time")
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
        expect("Sort files", in: app)
        let row = touchable(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Invoice 0423.pdf'"))); keep("14 Files")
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
        tap("tab-files", in: app)
        expect("Nothing here yet", in: app); keep("17 Files, empty")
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
        tap("search", in: app)
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("sign")
        XCTAssertTrue(find("tool-sign", in: app).waitForExistence(timeout: 5)); keep("27 Search, dark")
        tap("cancel-search", in: app)
        tap("tab-files", in: app)
        expect("Invoice 0423.pdf", in: app); keep("28 Files, dark")
        tap("tab-home", in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Lease agreement.pdf'")).firstMatch.tap()
        XCTAssertTrue(find("suggestion-sign", in: app).waitForExistence(timeout: 10)); keep("29 File screen, dark")
        tap("open-file", in: app)
        XCTAssertTrue(find("tools-for-file", in: app).waitForExistence(timeout: 10)); keep("30 Viewer, dark")
        goBack(app); goBack(app)
        tap("settings", in: app)
        XCTAssertTrue(find("paper", in: app).waitForExistence(timeout: 5)); keep("31 Settings, dark")
        tap("remove-ads", in: app)
        expect("One payment. Yours for good.", in: app); keep("32 Remove ads, dark")
    }
    @MainActor func testDarkFirstTime() {
        let app = launch(["-onboarding"], dark: true)
        expect("All your PDF tools in one place", in: app); keep("33 Welcome, dark")
        tap("skip", in: app)
        XCTAssertTrue(find("add-file", in: app).waitForExistence(timeout: 10)); keep("34 Home, first time, dark")
        tap("tab-files", in: app)
        expect("Nothing here yet", in: app); keep("35 Files, empty, dark")
    }
    /// A file that arrives while another one is open takes its place on the screen.
    @MainActor func testSecondSharedFileReplacesTheFirst() {
        let app = launch(shares: ["Lease agreement.pdf", "Invoice 0423.pdf"])
        expect("Lease agreement.pdf", in: app)
        leaveAndReturn(app)
        let file = find("open-file", in: app)
        XCTAssertTrue(file.waitForExistence(timeout: 15))
        XCTAssertTrue(file.label.contains("Lease agreement 2.pdf"), file.label)
        leaveAndReturn(app)
        let now = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'Invoice 0423 2.pdf'"), object: file)
        XCTAssertEqual(XCTWaiter.wait(for: [now], timeout: 15), .completed, file.label); keep("36 Second shared file")
    }
    /// A file that arrives during a search opens on Home, and the tab bar is there again after going back.
    @MainActor func testTabBarIsBackAfterAFileArrivedDuringASearch() {
        let app = launch(shares: ["Invoice 0423.pdf"])
        tap("tab-tools", in: app)
        XCTAssertTrue(find("group-organize", in: app).waitForExistence(timeout: 5))
        tap("search", in: app)
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        leaveAndReturn(app)
        XCTAssertTrue(find("open-file", in: app).waitForExistence(timeout: 15))
        goBack(app)
        XCTAssertTrue(find("tab-tools", in: app).waitForExistence(timeout: 10), "The tab bar is missing")
        tap("tab-files", in: app)
        expect("Invoice 0423 2.pdf", in: app)
    }
    @MainActor func testDeepLink() throws {
        let app = launch()
        XCTAssertTrue(find("tab-home", in: app).waitForExistence(timeout: 10))
        app.open(try XCTUnwrap(URL(string: "pdf100://tool/compress")))
        XCTAssertTrue(find("source-files", in: app).waitForExistence(timeout: 10))
    }
}
