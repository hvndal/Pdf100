import XCTest

/// Opens all 100 tools in the real app with realistic files, runs each one and keeps pictures of the options and the result.
/// Slow, so it has a workflow of its own. SHARD is "1/2" or "2/2" there, so two Macs can share the work. ONLY names a few tools, with commas.
@MainActor final class EveryToolTour: XCTestCase {
    private var app: XCUIApplication!
    private static let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Samples").path
    override func setUp() async throws { continueAfterFailure = true; app = XCUIApplication() }

    /// The tools in the order of the catalog, with the files each one gets.
    private static let tools: [(id: String, files: String)] = """
        merge=Lease agreement.pdf|Invoice 2048.pdf|Kitchen quote.pdf;interleave=Fronts.pdf|Backs.pdf;split-ranges=The Quiet City.pdf;split-every=The Quiet City.pdf;split-size=Mixed stack scan.pdf;split-bookmarks=The Quiet City.pdf;split-single=Lease agreement.pdf
        extract=The Quiet City.pdf;delete-pages=The Quiet City.pdf;reorder=The Quiet City.pdf;duplicate-pages=Lease agreement.pdf;reverse=Lease agreement.pdf;rotate=The Quiet City.pdf;insert-pages=Lease agreement.pdf;remove-blank=Draft with blank pages.pdf
        compare=Lease agreement.pdf|Lease agreement, new version.pdf;crop=Kitchen quote.pdf;trim-margins=Kitchen quote.pdf;resize=Lease agreement.pdf;margins=Invoice 2048.pdf;n-up=The Quiet City.pdf;booklet=The Quiet City.pdf;poster=Lemon cake.pdf;scale=Invoice 2048.pdf
        grayscale=Lemon cake.pdf;dark-mode=The Quiet City.pdf;adjust-colors=Old letter scan.pdf;page-numbers=The Quiet City.pdf;bates=Lease agreement.pdf|Invoice 2048.pdf;header-footer=Lease agreement.pdf;to-epub=The Quiet City.pdf;to-markdown=The Quiet City.pdf
        to-text=Lease agreement.pdf;to-rtf=Lease agreement.pdf;to-html=The Quiet City.pdf;to-xml=Invoice 2048.pdf;to-word=Lease agreement.pdf;to-powerpoint=The Quiet City.pdf;to-csv=Kitchen quote.pdf;to-cbz=The Quiet City.pdf;to-png=Lease agreement.pdf;to-jpg=Lease agreement.pdf
        to-webp=Lemon cake.pdf;to-heic=Lemon cake.pdf;to-tiff=Lease agreement.pdf;to-bmp-gif=Lemon cake.pdf;to-archive=Lease agreement.pdf;to-long-image=Lease agreement.pdf;extract-images=Old letter scan.pdf;from-jpg=Lake.jpg|Market.jpg|Bridge.jpg|Garden.jpg;from-png=House.png|Logo.png;from-heic=House.heic
        from-webp=House.webp;from-tiff=House.tiff;from-bmp=House.bmp;from-gif=House.gif;from-svg=Logo.svg;from-epub=Trip plan.epub;from-comic=Comic.cbz;from-markdown=Notes.md;from-html=Web page.html;from-text=Notes.txt;from-rtf=Trip plan.rtf;from-word=Ines Calder CV.docx
        from-excel=Budget.xlsx;from-powerpoint=Talk.pptx;from-office=Trip plan.odt;from-email=Message.eml;from-camera=;ocr=Old letter scan.pdf;ocr-text=Old letter scan.pdf;auto-rotate=Sideways scan.pdf;deskew=Old letter scan.pdf;clean-scan=Old letter scan.pdf
        split-spreads=Book spreads scan.pdf;auto-rename=Invoice 2048.pdf;split-blank=Mixed stack scan.pdf;edit-content=Invoice 2048.pdf;add-content=Invoice 2048.pdf;sign=Lease agreement.pdf;fill-form=Membership form.pdf;detect-fields=Paper form.pdf;flatten=Membership form.pdf
        watermark-text=Kitchen quote.pdf;watermark-image=Kitchen quote.pdf;stamp=Invoice 2048.pdf;annotate=Lease agreement.pdf;remove-annotations=Lease with notes.pdf;bookmarks=The Quiet City.pdf;redact=Contact list.pdf;auto-redact=Contact list.pdf;encrypt=Lease agreement.pdf
        unlock=Locked payslip.pdf;permissions=Lease agreement.pdf;scrub=Draft with blank pages.pdf;metadata=Lease agreement.pdf;certificate=Lease agreement.pdf;compress=Mixed stack scan.pdf;repair=Damaged invoice.pdf;inspect=Lease agreement.pdf
        """.split(whereSeparator: { $0 == ";" || $0 == "\n" }).map { part in
            let two = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(two[0]), two.count > 1 ? String(two[1]) : "")
        }

    func testEveryTool() {
        XCTAssertEqual(Self.tools.count, 100)
        let shard = (ProcessInfo.processInfo.environment["SHARD"] ?? "1/1").split(separator: "/").compactMap { Int($0) }
        let which = shard.first ?? 1, of = shard.last ?? 1
        let only = (ProcessInfo.processInfo.environment["ONLY"] ?? "").split(separator: ",").map(String.init)
        for (n, tool) in Self.tools.enumerated() where n % of == which - 1 && (only.isEmpty || only.contains(tool.id)) { visit(n + 1, tool.id, tool.files) }
    }

    private func visit(_ number: Int, _ id: String, _ files: String) {
        let name = String(format: "%03d ", number) + id
        app.terminate()
        app.launchArguments = ["-uitest", "-noads"]
        app.launchEnvironment = ["SAMPLES": Self.samples, "FILES": files, "OPEN": id, "PASSWORD": "harbor27"]
        app.launch()
        let run = app.buttons.matching(NSPredicate(format: "identifier IN {'run', 'attach'}")).firstMatch, broken = app.staticTexts["errorTitle"]
        guard id != "from-camera" else { hold(3); shot(name + " 1"); say(name, "opened"); return }
        let opened = run.waitForExistence(timeout: 25) || broken.exists
        XCTAssertTrue(opened, "\(name) didn't open")
        hold(1.8); shot(name + " 1")
        guard opened, !broken.exists else { say(name, "didn't open"); return }
        prepare(id)
        guard run.exists, run.identifier == "run", run.isEnabled else { say(name, "waits for input"); return }
        if ["extract", "delete-pages", "reorder", "rotate", "fill-form", "encrypt", "permissions", "metadata", "header-footer"].contains(id) { shot(name + " 1 ready") }
        run.tap()
        let title = app.staticTexts["resultTitle"], deadline = Date().addingTimeInterval(100)
        while !title.exists, !broken.exists, Date() < deadline { hold(0.4) }
        hold(1.4); shot(name + " 2")
        XCTAssertTrue(title.exists, "\(name) didn't finish: \(broken.exists ? broken.label : "still working")")
        guard title.exists else { say(name, "failed", broken.exists ? broken.label : ""); return }
        let rows = app.buttons.matching(identifier: "output")
        say(name, title.label, rows.count > 0 ? rows.firstMatch.label : "")
        guard rows.count > 0, rows.firstMatch.isHittable else { return }
        rows.firstMatch.tap(); hold(3)
        let tapped = Date()
        while app.looksEmpty, Date().timeIntervalSince(tapped) < 60 { hold(2) }
        let seconds = Int(Date().timeIntervalSince(tapped)) + 3
        say(name, app.looksEmpty ? "opened file is still empty" : "opened file shows", "\(seconds) s")
        hold(1.5); shot(name + " 3 open")
    }
    /// Gives a tool what it can't guess.
    private func prepare(_ id: String) {
        func type(_ words: String, into e: XCUIElement) { if e.waitForExistence(timeout: 3) { e.tap(); e.typeText(words) } }
        func press(_ name: String) { let b = app.buttons[name].firstMatch; if b.waitForExistence(timeout: 3) { b.tap() } }
        let page = app.descendants(matching: .any).matching(identifier: "page.2").firstMatch
        switch id {
        case "extract", "delete-pages", "duplicate-pages": if page.waitForExistence(timeout: 5) { page.tap() }
        case "reorder": if page.waitForExistence(timeout: 5) { page.tap() }; press("Rotate")
        case "rotate": if page.waitForExistence(timeout: 5) { page.tap() }; press("Turn right")
        case "encrypt", "permissions":
            let fields = app.secureTextFields
            type("Harbor 27 x", into: fields.element(boundBy: 0)); type("Harbor 27 x", into: fields.element(boundBy: 1))
        // Until a slider moves there is nothing to do.
        case "adjust-colors": let s = app.sliders.firstMatch; if s.waitForExistence(timeout: 3) { s.adjust(toNormalizedSliderPosition: 0.7) }
        case "unlock": type("harbor27", into: app.secureTextFields.firstMatch)
        case "header-footer", "metadata", "fill-form": type("Garden club", into: app.textFields.firstMatch)
        default: break
        }
        hold(0.5)
    }
    private func say(_ parts: String...) { print("TOUR|" + parts.joined(separator: "|").replacingOccurrences(of: "\n", with: " ")) }
    private func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
}

/// Photographs the main screens. Its workflow runs it on a small iPhone, in dark mode and with very large text.
@MainActor final class LooksTour: XCTestCase {
    private var app: XCUIApplication!
    private static let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Samples").path
    override func setUp() async throws { continueAfterFailure = true; app = XCUIApplication() }

    func testLooks() {
        app.launchArguments = ["-onboarding", "-noads"]; app.launch(); hold(2.5); shot("a1 welcome")
        app.buttons["Continue"].tap(); hold(1.5); shot("a2 privacy"); app.buttons["Continue"].tap(); hold(1.5); shot("a3 first file")
        open(nil); shot("b1 home")
        find("tab-tools").tap(); hold(1); shot("b2 tools"); find("group-create").tap(); hold(1); shot("b3 group"); app.swipeUp(); hold(1); shot("b4 group, further down")
        open(nil); find("tab-files").tap(); hold(1); shot("b5 files")
        open(nil); find("search").tap(); hold(1); app.textFields["search-field"].typeText("sign"); hold(1); shot("b6 search")
        open(nil); find("settings").tap(); hold(1); shot("b7 settings")
        open("files", "Lease agreement.pdf"); shot("c1 file")
        for (n, id) in ["watermark-text", "compress", "resize", "n-up", "split-ranges", "rotate", "page-numbers", "encrypt", "auto-redact", "sign", "annotate", "redact", "crop", "bookmarks", "inspect", "to-word"].enumerated() {
            open(id, "Lease agreement.pdf")
            // A slow start is fine, a screen that never comes is not.
            let back = app.buttons["BackButton"].firstMatch, any = app.buttons.firstMatch
            XCTAssertTrue(back.exists || any.waitForExistence(timeout: 15), "\(id) stayed empty"); hold(0.6)
            shot(String(format: "d%02d ", n) + id)
        }
        open("merge", "Lease agreement.pdf|Invoice 2048.pdf|Kitchen quote.pdf"); shot("e1 merge"); app.buttons["run"].firstMatch.tap(); _ = app.staticTexts["resultTitle"].waitForExistence(timeout: 40); hold(1.5); shot("e2 result")
        open("compare", "Lease agreement.pdf|Lease agreement, new version.pdf"); hold(2); shot("e3 compare")
        open("fill-form", "Membership form.pdf"); hold(1); shot("e4 form")
        open("repair", "Damaged invoice.pdf"); shot("e5 repair")
        open("deskew", "Contact list.pdf"); app.buttons["run"].firstMatch.tap(); hold(8); shot("e6 nothing to straighten")
    }
    private func open(_ what: String?, _ files: String = "Lease agreement.pdf|The Quiet City.pdf|Invoice 2048.pdf|Lemon cake.pdf") {
        app.terminate(); app.launchArguments = ["-uitest", "-noads"]
        app.launchEnvironment = ["SAMPLES": Self.samples, "FILES": files]
        if let what { app.launchEnvironment["OPEN"] = what }
        app.launch(); hold(3.2)
    }
    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
}
