import XCTest

/// Photographs the screens the App Store pictures are built from. Its own workflow runs it on the largest iPhone. `store/art` does the rest.
/// The names are the ones in store/pages/pages.json. Where a screen can be shown in two states, the second one ends in " b".
@MainActor final class StoreShots: XCTestCase {
    private var app: XCUIApplication!
    private static let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Samples").path
    private static let everyday = "Lease agreement.pdf|The Quiet City.pdf|Invoice 2048.pdf|Lemon cake.pdf|Kitchen quote.pdf|Old letter scan.pdf"
    override func setUp() async throws { continueAfterFailure = true; app = XCUIApplication() }

    func testMain() {
        open(nil, Self.everyday); shot("home")
        tap(find("tab-tools")); hold(1); shot("tools")
        tap(find("tab-files")); hold(1.2); shot("files")
        open("sign", "Lease agreement.pdf"); sign()
        open("clean-scan", "Old letter, straightened.pdf"); hold(4); shot("clean"); result("clean")
        open("edit-content", "Invoice 2048.pdf"); hold(1); edit()
        open("redact", "Contact list.pdf"); hold(1); redact()
        open("auto-redact", "Contact list.pdf"); hold(1); result("redact")
        open("merge", "Lease agreement.pdf|Invoice 2048.pdf|Kitchen quote.pdf|Lemon cake.pdf|The Quiet City.pdf"); shot("merge")
        open("compress", "Mixed stack scan.pdf"); hold(5); let strong = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Strong'")).firstMatch; if strong.exists { strong.tap(); hold(0.6) }; shot("compress"); result("compress")
        open("reorder", "The Quiet City.pdf"); hold(2); let page = find("page.2"); if page.exists { page.tap(); hold(0.6) }; shot("pages")
        open("split-ranges", "The Quiet City.pdf"); hold(1.5); shot("split")
        open("from-jpg", "Lake.jpg|Market.jpg|Bridge.jpg|Garden.jpg"); hold(1); shot("photos"); result("photos")
    }
    func testPages() {
        open("fill-form", "Membership form.pdf"); hold(1); fill()
        open("to-word", "The Quiet City.pdf"); result("word")
        open("from-word", "Trip plan.docx"); result("docx")
        open("from-word", "Ines Calder CV.docx"); result("cv")
        open("encrypt", "Contact list.pdf"); hold(0.5); password()
        open("unlock", "Locked payslip.pdf"); hold(0.5); shot("unlock"); let field = app.secureTextFields.firstMatch
        if field.waitForExistence(timeout: 3) { field.tap(); field.typeText("harbor27"); eyes(); closeKeyboard(); shot("unlock b") }
        open("ocr-text", "Old letter scan.pdf"); tapRun(); shot("text")
        open("to-jpg", "The Quiet City.pdf"); tapRun(); shot("jpg")
        open("to-epub", "The Quiet City.pdf"); shot("ebook"); tapRun(); shot("ebook b")
        open("from-excel", "Kitchen budget.xlsx"); let upright = find("choice.portrait"); if upright.waitForExistence(timeout: 5) { upright.tap(); hold(0.5) }; result("excel")
        open("from-powerpoint", "The Quiet City talk.pptx"); result("slides")
        open("from-heic", "Lake.heic|Bridge.heic|Market.heic"); hold(1); shot("heic")
    }
    func testMorePages() {
        open("annotate", "The Quiet City.pdf"); hold(1); highlight()
        open("watermark-text", "Kitchen quote.pdf"); hold(2.5); shot("watermark")
        open("crop", "Kitchen quote.pdf"); hold(1.5); drag((0.9, 0.62), (0.78, 0.53)); hold(0.6); shot("crop")
        open("booklet", "The Quiet City.pdf"); hold(2.5); shot("booklet"); open("n-up", "The Quiet City.pdf"); hold(2.5); let four = app.buttons["4"].firstMatch; if four.exists { four.tap(); hold(2) }; shot("booklet b")
        open("compare", "Lease agreement.pdf|Lease agreement, new version.pdf"); hold(3); shot("compare"); let changes = app.buttons["Changes"].firstMatch; if changes.exists { changes.tap(); hold(1.5); shot("compare b") }
        open("repair", "Damaged invoice.pdf"); result("repair")
        open("from-markdown", "Garden plan.md"); result("markdown")
        open("from-email", "Cottage booking.eml"); result("email")
        open("to-powerpoint", "The Quiet City.pdf"); result("to slides")
    }

    private func sign() {
        tap(find("strip.3")); hold(1.2)
        tap(find("new-signature")); hold(0.9)
        let type = app.buttons["Type"].firstMatch
        if type.waitForExistence(timeout: 3) { type.tap(); hold(0.6) }
        let name = app.textFields["signature-name"].firstMatch
        if name.waitForExistence(timeout: 3) { name.tap(); name.typeText("Maya Ellison") }
        hold(0.8); shot("signature")
        tap(find("save-signature")); hold(1.2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.265)).tap(); hold(1.4); shot("sign small")
        drag((0.497, 0.284), (0.555, 0.292)); hold(1); shot("sign") // pulls the corner until the name fills the line
        tapRun(); openResult(); shot("sign b")
    }
    private func edit() {
        for y in [0.33, 0.325, 0.34, 0.315] { // the big word "Invoice"
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: y)).tap(); hold(1.4)
            if app.keyboards.firstMatch.exists { break }
        }
        shot("edit"); if app.keyboards.firstMatch.exists { app.typeText(" 2048"); hold(1); shot("edit b") }
    }
    private func redact() {
        let text = find("find-text"); if text.exists { text.tap(); hold(0.6) }
        let field = app.textFields["find-field"].firstMatch
        if field.waitForExistence(timeout: 3) { field.tap(); field.typeText("example\n"); hold(1.4); let all = find("mark-all"); if all.exists { all.tap() }; hold(1.6) }
        shot("redact"); let box = find("draw-box"); if box.exists { box.tap(); hold(0.8); shot("redact b") }
    }
    private func fill() {
        let first = find("first-field"); if first.exists { first.tap(); hold(0.8) }
        for words in ["Ines Calder", "27 Harbor Row", "Portland, 97209", "ines.calder@example.org"] {
            guard app.keyboards.firstMatch.waitForExistence(timeout: 3) else { break }
            app.typeText(words); hold(0.4); let next = find("next-field"); if next.exists, next.isEnabled { next.tap(); hold(0.6) }
        }
        shot("form b"); let toggle = find("field-toggle"); if toggle.exists { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); hold(0.6) }
        let done = find("field-done"); if done.exists { done.tap(); hold(1) }; shot("form")
    }
    private func password() {
        for n in 0..<2 { let f = app.secureTextFields.element(boundBy: min(n, max(0, app.secureTextFields.count - 1))); if f.waitForExistence(timeout: 3) { f.tap(); f.typeText("Harbor 27 lanterns") } }
        eyes(); closeKeyboard(); shot("password")
    }
    private func highlight() {
        let next = find("strip.2"); if next.exists { next.tap(); hold(1.2) }
        drag((0.2, 0.452), (0.8, 0.452)); hold(0.8); shot("highlight b"); drag((0.2, 0.478), (0.7, 0.478)); hold(0.8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.58)).tap(); hold(0.8); shot("highlight")
    }
    /// Shows what was typed, because a screenshot leaves hidden passwords blank.
    private func eyes() { for _ in 0..<3 { let b = app.buttons["Show password"].firstMatch; guard b.exists, b.isHittable else { return }; b.tap(); hold(0.4) } }
    private func closeKeyboard() { app.swipeDown(velocity: .slow); hold(1) }

    private func open(_ what: String?, _ files: String) {
        app.terminate(); app.launchArguments = ["-uitest", "-noads"]
        app.launchEnvironment = ["SAMPLES": Self.samples, "FILES": files, "PASSWORD": "harbor27"]
        if let what { app.launchEnvironment["OPEN"] = what }
        app.launch(); hold(3.2)
    }
    private func tapRun() { let b = app.buttons["run"].firstMatch; if b.waitForExistence(timeout: 10), b.isEnabled { b.tap() }; _ = app.staticTexts["resultTitle"].waitForExistence(timeout: 90); hold(2) }
    /// The finished result, then the file itself.
    private func result(_ name: String) { tapRun(); shot(name + " b"); openResult(); shot(name + " c") }
    private func openResult() { let r = app.buttons.matching(identifier: "output").firstMatch; if r.exists { r.tap(); hold(6); var tries = 0; while app.looksEmpty, tries < 12 { hold(3); tries += 1 }; hold(2) } }
    private func drag(_ a: (Double, Double), _ b: (Double, Double)) {
        app.coordinate(withNormalizedOffset: CGVector(dx: a.0, dy: a.1)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: b.0, dy: b.1)), withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    private func tap(_ e: XCUIElement, line: UInt = #line) { if e.waitForExistence(timeout: 8) { e.tap() } else { XCTFail("Missing: \(e)", line: line) } }
    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
}

extension XCUIApplication {
    /// Apple's preview can take long to draw a page. True while the middle of the screen shows nothing dark.
    @MainActor var looksEmpty: Bool {
        guard let picture = screenshot().image.cgImage, let c = CGContext(data: nil, width: 660, height: 1434, bitsPerComponent: 8, bytesPerRow: 660, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
        c.draw(picture, in: CGRect(x: 0, y: 0, width: 660, height: 1434))
        guard let data = c.data else { return false }
        let dots = UnsafeRawBufferPointer(start: data, count: 660 * 1434)[660 * 300 ..< 660 * 1100]
        return dots.lazy.filter { $0 < 140 }.count < 60
    }
}
