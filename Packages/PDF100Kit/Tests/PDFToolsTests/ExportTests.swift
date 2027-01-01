import CoreGraphics
import FormatKit
import Foundation
import ImageIO
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

// The first two parts need nothing from Apple's frameworks, so they can also be compiled against the Export folder alone.
// MARK: Shared part

/// Builds small PDFs by hand, so that tests know every instruction in them.
private enum Bare {
    /// One page per content. `extra` can add to the page and its resources.
    static func document(_ contents: [String], width: Double = 600, height: Double = 800, extra: (QPDFDocument, Int, PDFObject, PDFObject) -> Void = { _, _, _, _ in }) -> QPDFDocument {
        let d = QPDFDocument()
        guard let pages = d.root["/Pages"] else { return d }
        let kids = d.newArray()
        for (n, content) in contents.enumerated() {
            let fonts = d.newDictionary()
            for (key, name) in [("/F1", "Helvetica"), ("/F2", "Helvetica-Bold")] {
                fonts[key] = d.newDictionary(["/Type": d.newName("/Font"), "/Subtype": d.newName("/Type1"), "/BaseFont": d.newName("/" + name), "/Encoding": d.newName("/WinAnsiEncoding")])
            }
            let resources = d.newDictionary(["/Font": fonts])
            let page = d.newDictionary(["/Type": d.newName("/Page"), "/Parent": pages, "/MediaBox": d.newArray(numbers: [0, 0, width, height]), "/Resources": resources])
            page["/Contents"] = d.makeIndirect(d.newStream(Data(content.utf8)))
            extra(d, n, page, resources)
            kids.append(d.makeIndirect(page))
        }
        pages["/Kids"] = kids
        pages["/Count"] = d.newInt(contents.count)
        return d
    }
    static func text(_ s: String, x: Double, y: Double, size: Double = 12, font: String = "F1") -> String { "BT /\(font) \(size) Tf \(x) \(y) Td (\(s)) Tj ET\n" }
    static let article = text("Growing tomatoes", x: 72, y: 720, size: 24, font: "F2")
        + text("Tomatoes need sun and water every day, and a pot that is large", x: 72, y: 680) + text("enough for their roots.", x: 72, y: 665)
        + text("1. Fill the pot", x: 72, y: 630) + text("2. Plant the seed", x: 72, y: 615)
    static func words(_ d: QPDFDocument, page: Int = 0, _ options: ExportReader.Options = .init()) throws -> String {
        let r = LayoutAnalyzer.analyze([try ExportReader(d, options: options).read(page).layout], options: .init(removeFurniture: false))
        return r.pages[0].allLines.map(\.text).joined(separator: "\n")
    }
    /// A color profile isn't looked into by the file writer, so any bytes will do here.
    static let profile = Data("profile".utf8)
    static func archive(_ d: QPDFDocument, _ standard: ExportArchive.Standard) throws -> (QPDFDocument, ExportArchive.Report, Data) {
        var a = ExportArchive(document: d, standard: standard, title: "Tomatoes", language: "en", rgbProfile: profile, cmykProfile: profile, redraw: { _ in
            try Bare.document(["1 0 0 rg 0 0 600 800 re f"]).write()
        })
        let report = try a.run()
        let data = try a.write()
        return (try QPDFDocument(data: data), report, data)
    }
}

@Suite struct ExportCoreTests {
    @Test func readsTextAndPlaces() throws {
        let page = try ExportReader(Bare.document([Bare.article])).read(0)
        #expect(page.unknown == 0 && page.glyphs > 100)
        let r = LayoutAnalyzer.analyze([page.layout])
        guard case .heading(1)? = r.pages[0].blocks.first?.kind else { Issue.record("no heading"); return }
        #expect(r.pages[0].blocks.map(\.text) == ["Growing tomatoes", "Tomatoes need sun and water every day, and a pot that is large enough for their roots.", "Fill the pot", "Plant the seed"])
        #expect(abs((r.pages[0].allLines.first?.baseline ?? 0) - 80) < 0.1)
    }

    @Test func radicalsBecomeOrdinaryCharacters() throws {
        let d = Bare.document([Bare.text("abc", x: 72, y: 700)]) { d, _, _, resources in
            guard let font = resources["/Font"]?["/F1"] else { return }
            font["/ToUnicode"] = d.makeIndirect(d.newStream(Data("1 begincodespacerange <00> <FF> endcodespacerange 3 beginbfchar <61> <2F2D> <62> <2F65> <63> <FF21> endbfchar".utf8)))
        }
        // Other look-alikes, such as the wide A, stay as they are.
        #expect(try Bare.words(d) == "山田Ａ")
    }
    @Test func readsTurnedPagesUpright() throws {
        let d = Bare.document([Bare.text("Sideways", x: 72, y: 720)]) { d, _, page, _ in page["/Rotate"] = d.newInt(90) }
        let layout = try ExportReader(d).read(0).layout
        #expect(layout.width == 800 && layout.height == 600 && layout.glyphs.first?.angle == 90)
    }

    @Test func drawingsComeAlongOrAreReported() throws {
        // Hills and a sun, with the name of the place in them.
        let hills = "0.9 g 72 400 460 200 re f 0.5 g 72 400 m 200 560 l 330 400 l h f 0.3 g 250 400 m 400 540 l 532 400 l h f 1 0.8 0 rg 440 520 40 40 re f\n"
        let d = Bare.document([Bare.article + "0 g\n" + hills + "0 g " + Bare.text("Hilltop", x: 90, y: 410)])
        let kept = try ExportReader(d, options: .init(figures: true)).read(0)
        #expect(kept.regions.count == 1 && kept.drawings == 1 && kept.missingDrawings == 0)
        let place = try #require(kept.regions.first?.rect)
        #expect(abs(place.x - 72) < 4 && abs(place.y - 200) < 4 && abs(place.width - 460) < 8 && abs(place.height - 200) < 8)
        // Without pictures the words in it stay, and the drawing is counted as missing.
        let plain = try ExportReader(d).read(0)
        #expect(plain.regions.isEmpty && plain.missingDrawings == 1)
        #expect(try Bare.words(d).contains("Hilltop"))
        // A colored background and a line under a heading are no drawing.
        let box = Bare.document(["0.9 g 60 600 480 150 re f 0.2 g 60 596 480 2 re f 0 g\n" + Bare.article])
        #expect(try ExportReader(box).read(0).drawings == 0)
    }

    @Test func barChartsBecomeOnePicture() throws {
        var chart = "0.2 0.4 0.8 rg\n"
        for (n, h) in [60, 110, 85, 140].enumerated() { chart += "\(120 + 70 * n) 300 40 \(h) re f\n" }
        chart += "0 g\n"
        for (n, l) in ["North", "East", "South", "West"].enumerated() { chart += Bare.text(l, x: 124 + 70 * Double(n), y: 286, size: 9) }
        let page = try ExportReader(Bare.document([Bare.article + chart]), options: .init(figures: true)).read(0)
        #expect(page.regions.count == 1 && page.drawings == 1)
        let place = try #require(page.regions.first?.rect)
        #expect(place.x <= 121 && place.maxX >= 369 && place.y <= 361 && place.maxY >= 499)
    }

    @Test func hidesOnlyTheChosenText() throws {
        // Two instructions without a space between them are allowed, so new ones must not melt into them.
        let d = Bare.document(["BT /F1 12 Tf 72 700 Td(Gone)Tj ET " + Bare.text("Stays", x: 72, y: 600)])
        let page = try ExportReader(d, options: .init(keepStreams: true)).read(0)
        let first = try #require(page.layout.glyphs.first?.source)
        ExportRewriter.hideText([first], page: 0, content: page, in: d)
        #expect(try Bare.words(d) == "Gone\nStays")
        #expect(try Bare.words(d, .init(skipInvisible: true)) == "Stays")
    }

    @Test func hidesTextInsideForms() throws {
        let d = Bare.document(["/Fm Do"]) { d, _, _, resources in
            let form = d.makeIndirect(d.newStream(Data(Bare.text("Inside", x: 10, y: 10).utf8)))
            form["/Type"] = d.newName("/XObject"); form["/Subtype"] = d.newName("/Form"); form["/BBox"] = d.newArray(numbers: [0, 0, 600, 800])
            form["/Resources"] = d.newDictionary(["/Font": resources["/Font"] ?? d.newDictionary()])
            resources["/XObject"] = d.newDictionary(["/Fm": form])
        }
        let page = try ExportReader(d, options: .init(keepStreams: true)).read(0)
        ExportRewriter.hideText(Set(page.layout.glyphs.map(\.source)), page: 0, content: page, in: d)
        #expect(try Bare.words(d) == "Inside")
        #expect(try Bare.words(d, .init(skipInvisible: true)) == "")
    }

    @Test func slidesKeepUnreadableTextInThePicture() throws {
        let d = Bare.document([Bare.article + "BT /F1 12 Tf 0 1 -1 0 500 300 Tm (Turned) Tj ET"])
        let page = try ExportReader(d).read(0)
        let r = LayoutAnalyzer.analyze([page.layout], options: .init(removeFurniture: false))
        let made = LayoutSlides(r).boxes(r.pages[0])
        let texts = made.boxes.map { $0.paragraphs.joined().map(\.text).joined() }
        #expect(texts.contains("Growing tomatoes") && texts.contains("Fill the pot") && !texts.contains("Turned"))
        #expect(made.sources.count == Set(page.layout.glyphs.map(\.source)).count - 1)
        #expect(made.boxes.allSatisfy { $0.paragraphs.joined().allSatisfy { $0.size != nil } })
    }

    @Test func flatteningKeepsLinksAndHiddenNotesHidden() throws {
        let d = Bare.document([Bare.article]) { d, _, page, _ in
            func note(_ flags: Int, _ text: String) -> PDFObject {
                let look = d.makeIndirect(d.newStream(Data(Bare.text(text, x: 0, y: 5).utf8)))
                look["/Type"] = d.newName("/XObject"); look["/Subtype"] = d.newName("/Form"); look["/BBox"] = d.newArray(numbers: [0, 0, 100, 20])
                look["/Resources"] = page["/Resources"]
                return d.makeIndirect(d.newDictionary(["/Type": d.newName("/Annot"), "/Subtype": d.newName("/FreeText"), "/Rect": d.newArray(numbers: [300, 300, 400, 320]), "/F": d.newInt(flags), "/AP": d.newDictionary(["/N": look])]))
            }
            let action = d.newDictionary(["/S": d.newName("/URI"), "/URI": d.newBytes(Data("https://example.com".utf8))])
            let link = d.makeIndirect(d.newDictionary(["/Type": d.newName("/Annot"), "/Subtype": d.newName("/Link"), "/Rect": d.newArray(numbers: [70, 715, 300, 745]), "/A": action]))
            page["/Annots"] = d.newArray([note(4, "Remark"), note(2, "Secret"), link])
        }
        #expect(try ExportPrepare.flatten(d).changed)
        let words = try Bare.words(d)
        #expect(words.contains("Remark") && !words.contains("Secret"))
        #expect(try ExportReader(d).read(0).layout.links.map(\.url) == ["https://example.com"])
    }

    @Test func zipCanBeReadBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let zip = try ExportZip(url)
        try zip.add("Página 1.jpg", Data("one".utf8))
        try zip.add("empty.txt", Data())
        try zip.finish()
        let back = try ZipReader(url: url)
        #expect(back.paths == ["Página 1.jpg", "empty.txt"])
        #expect(try back.data("Página 1.jpg") == Data("one".utf8))
        #expect(ExportZip.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func longPicturesStayWithinLimits() {
        let few = ExportStrip.plan(ratios: [1.4, 1.4], gap: 10, widest: 1240)
        #expect(few.parts.count == 1 && few.width == 1240 && few.parts[0].pieces.map(\.top) == [0, 1746])
        let many = ExportStrip.plan(ratios: Array(repeating: 1.4, count: 200), gap: 0, widest: 1240)
        #expect(many.parts.count > 1 && many.parts.reduce(0) { $0 + $1.pieces.count } == 200)
        #expect(many.parts.allSatisfy { $0.height <= 65_000 && $0.height * many.width <= 40_000_000 })
        let ribbon = ExportStrip.plan(ratios: [900], gap: 0, widest: 1240)
        #expect(ribbon.squeezed && ribbon.parts[0].height <= 65_000)
    }

    /// Checks a finished file: stream ends on their own line and a table of positions that is right.
    private func isClean(_ data: Data) throws -> Bool {
        let text = String(decoding: data, as: UTF8.self)
        guard text.components(separatedBy: "endstream").dropLast().allSatisfy({ $0.hasSuffix("\n") || $0.hasSuffix("\u{FFFD}") }) else { return false }
        return try QPDFDocument(data: data).takeWarnings().isEmpty
    }

    @Test func archiveFollowsPDFA() throws {
        let d = Bare.document([Bare.article, "0 0 1 0 k 10 10 50 50 re f"])
        d.root["/OpenAction"] = d.newDictionary(["/S": d.newName("/JavaScript"), "/JS": d.newString("app.alert(1)")])
        let (out, report, data) = try Bare.archive(d, .archive)
        // The first page uses Helvetica, which isn't in the file.
        #expect(report.redrawn == [0] && report.removedScripts && out.pageCount == 2)
        #expect(out.root["/OpenAction"] == nil && !out.isEncrypted)
        let intent = try #require(out.root["/OutputIntents"]?[0])
        #expect(intent["/S"]?.name == "/GTS_PDFA1" && intent["/DestOutputProfile"]?.streamData() == Bare.profile && intent["/DestOutputProfile"]?["/N"]?.int == 3)
        let xmp = String(decoding: out.root["/Metadata"]?.streamData() ?? Data(), as: UTF8.self)
        #expect(xmp.contains("<pdfaid:part>2</pdfaid:part>") && xmp.contains("<pdfaid:conformance>B</pdfaid:conformance>") && xmp.contains(">Tomatoes<"))
        #expect(out.info("Title") == "Tomatoes" && out.trailer["/ID"]?.count == 2)
        #expect(out.page(1)["/Resources"]?["/ColorSpace"]?.has("/DefaultCMYK") == true)
        #expect(try isClean(data))
    }

    @Test func archiveFollowsPDFX() throws {
        let (out, _, data) = try Bare.archive(Bare.document(["0 1 0 rg 10 10 50 50 re f"]), .print)
        let intent = try #require(out.root["/OutputIntents"]?[0])
        #expect(intent["/S"]?.name == "/GTS_PDFX" && intent["/DestOutputProfile"]?["/N"]?.int == 4)
        #expect(out.page(0)["/TrimBox"]?.numbers == [0, 0, 600, 800] && out.trailer["/Info"]?["/Trapped"]?.name == "/False")
        let xmp = String(decoding: out.root["/Metadata"]?.streamData() ?? Data(), as: UTF8.self)
        #expect(xmp.contains("PDF/X-4") && xmp.contains("<pdf:Trapped>False</pdf:Trapped>"))
        #expect(try isClean(data))
    }

    @Test func archiveTagsForScreenReaders() throws {
        let (out, report, data) = try Bare.archive(Bare.document([Bare.article]), .accessible)
        let root = out.root
        #expect(root["/MarkInfo"]?["/Marked"]?.bool == true && root["/Lang"]?.string == "en" && root["/ViewerPreferences"]?["/DisplayDocTitle"]?.bool == true)
        #expect(out.page(0)["/Tabs"]?.name == "/S" && out.page(0)["/StructParents"]?.int == 0)
        var tags: [String] = []
        func walk(_ e: PDFObject) {
            if let s = e["/S"]?.name { tags.append(s) }
            guard let k = e["/K"] else { return }
            for c in k.array ?? [k] where c.isDictionary { walk(c) }
        }
        walk(try #require(root["/StructTreeRoot"]))
        #expect(tags == ["/Document", "/H1", "/P", "/L", "/LI", "/LBody", "/LI", "/LBody"], "\(tags)")
        #expect(root["/StructTreeRoot"]?.has("/ParentTree") == true && report.tagging?.headings == 1)
        let xmp = String(decoding: root["/Metadata"]?.streamData() ?? Data(), as: UTF8.self)
        #expect(xmp.contains("<pdfuaid:part>1</pdfuaid:part>"))
        #expect(try Bare.words(out).contains("Plant the seed") && report.tagging?.openFonts.isEmpty == false)
        #expect(try isClean(data))
    }
}

// MARK: Tools

/// A page with a heading, text, a list, a link, a ruled table and a photo, the way Apple's own PDF writer makes it.
private enum Rich {
    static func pdf(pages: Int = 1, name: String = "Report") throws -> InputFile {
        let canvas = try PDFCanvas()
        let photo = Fixture.image(width: 300, height: 200)
        for n in 1...pages {
            canvas.page(CGSize(width: 612, height: 792)) { c in
                func put(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 12, bold: Bool = false) {
                    TextLine(s, font: TextLine.font(size, bold: bold), color: .hex("#000000")).draw(in: c, at: CGPoint(x: x, y: y))
                }
                put("Weekly notes", 72, 756, 9)
                put("Garden plan \(n)", 72, 700, 26, bold: true)
                put("The beds near the fence get sun all day long and need water twice", 72, 660)
                put("a day in summer.", 72, 645)
                put("\u{2022} Dig the bed", 72, 615)
                put("\u{2022} Sow the seeds", 72, 600)
                let rows = [["Plant", "Count"], ["Tomato", "12"], ["Basil", "7"]]
                c.setStrokeColor(.hex("#000000")); c.setLineWidth(1)
                for (r, row) in rows.enumerated() {
                    for (k, cell) in row.enumerated() {
                        let box = CGRect(x: 72 + CGFloat(k) * 120, y: 540 - CGFloat(r) * 24, width: 120, height: 24)
                        c.stroke(box)
                        put(cell, box.minX + 6, box.minY + 8, 11)
                    }
                }
                c.draw(photo, in: CGRect(x: 72, y: 250, width: 240, height: 160))
                put("\(n)", 300, 30, 9)
            }
        }
        let url = try Fixture.folder().appendingPathComponent("\(name).pdf")
        try canvas.finish().write(to: url)
        return InputFile(url: url)
    }
    /// A page that is only a picture, like a scan.
    static func scan() throws -> InputFile {
        let canvas = try PDFCanvas()
        canvas.page(CGSize(width: 300, height: 200)) { c in c.draw(Fixture.image(width: 300, height: 200), in: CGRect(x: 0, y: 0, width: 300, height: 200)) }
        let url = try Fixture.folder().appendingPathComponent("Scan.pdf")
        try canvas.finish().write(to: url)
        return InputFile(url: url)
    }
    static func save(_ d: QPDFDocument, _ name: String) throws -> InputFile {
        let url = try Fixture.folder().appendingPathComponent("\(name).pdf")
        try d.write().write(to: url)
        return InputFile(url: url)
    }
    static func size(_ url: URL) throws -> (width: Int, height: Int, count: Int) {
        let s = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(s, 0, nil))
        return (image.width, image.height, CGImageSourceGetCount(s))
    }
    /// Red, green, blue and alpha of one pixel, counted from the top left.
    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let part = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let c = try #require(PageImage.bitmap(width: 1, height: 1, alpha: true))
        c.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        return [p[0], p[1], p[2], p[3]]
    }
    static func image(_ url: URL) throws -> CGImage {
        let s = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(s, 0, nil))
    }
}

@Suite struct ExportToolTests {
    @Test func textFlowsOrKeepsItsLines() async throws {
        let file = try Rich.pdf(pages: 3)
        let flow = try await Fixture.run("to-text", [file])
        let text = try String(contentsOf: flow.files[0], encoding: .utf8)
        #expect(flow.files[0].pathExtension == "txt" && text.contains("twice a day in summer.") && text.contains("Garden plan 3"))
        #expect(!text.contains("Weekly notes") && flow.tips.contains { $0.contains("Headers") } && !flow.notes.contains { $0.contains("Headers") })
        #expect(flow.text?.contains("Basil") == true)
        #expect(flow.notes.contains { $0.contains("Pictures were left out") })
        let keep = try await Fixture.run("to-text", [file], ["layout": .string("keep"), "pages": .string("2")])
        let lines = try String(contentsOf: keep.files[0], encoding: .utf8)
        #expect(lines.contains("Weekly notes") && lines.contains("Garden plan 2") && !lines.contains("Garden plan 1"))
        #expect(lines.split(separator: "\n").contains { $0.contains("Tomato") && $0.contains("12") })
    }

    @Test func scansSayWhatToDo() async throws {
        let scan = try Rich.scan()
        for id in ["to-text", "to-word", "to-epub", "to-markdown", "to-csv", "to-xml"] as [ToolID] {
            await #expect("\(id)") { try await Fixture.run(id, [scan]) } throws: { ($0 as? ToolError)?.fix == "ocr" }
        }
        // One bad file doesn't stop the others.
        let both = try await Fixture.run("to-markdown", [scan, Rich.pdf()])
        #expect(both.files.count == 1 && both.notes.contains { $0.contains("Scan was left out") })
    }

    @Test func markdownKeepsStructure() async throws {
        let r = try await Fixture.run("to-markdown", [Rich.pdf()])
        let text = try String(contentsOf: r.files[0], encoding: .utf8)
        #expect(text.contains("# Garden plan 1") && text.contains("- Dig the bed") && text.contains("Tomato") && text.contains("|"))
    }

    @Test func richTextOpens() async throws {
        let r = try await Fixture.run("to-rtf", [Rich.pdf()])
        let data = try Data(contentsOf: r.files[0])
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        #expect(text.contains("Garden plan 1") && text.contains("Basil"))
    }

    @Test func webPageFlows() async throws {
        let r = try await Fixture.run("to-html", [Rich.pdf()])
        let text = try String(contentsOf: r.files[0], encoding: .utf8)
        #expect(r.files.count == 1 && text.contains("<h1") && text.contains("<table") && text.contains("data:image/") && text.contains("Sow the seeds"))
    }

    @Test func webPageLooksTheSame() async throws {
        let r = try await Fixture.run("to-html", [Rich.pdf(pages: 2)], ["layout": .string("exact")])
        let text = try String(contentsOf: r.files[0], encoding: .utf8)
        #expect(text.components(separatedBy: "<svg class=\"page\"").count == 3 && text.contains("fill:transparent") && text.contains(">Garden"))
        #expect(text.hasSuffix("</html>\n"))
    }

    @Test func xmlIsWellFormed() async throws {
        final class Counter: NSObject, XMLParserDelegate {
            var tags: [String: Int] = [:]
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { tags[name, default: 0] += 1 }
        }
        let r = try await Fixture.run("to-xml", [Rich.pdf(pages: 2)])
        let parser = try #require(XMLParser(contentsOf: r.files[0])), counter = Counter()
        parser.delegate = counter
        #expect(parser.parse() && counter.tags["page"] == 2 && (counter.tags["word"] ?? 0) > 50)
    }

    @Test func wordFileHasTextTablesAndPictures() async throws {
        let r = try await Fixture.run("to-word", [Rich.pdf()])
        let zip = try ZipReader(url: r.files[0])
        let body = String(decoding: try zip.data("word/document.xml"), as: UTF8.self)
        #expect(body.contains("Garden plan 1") && body.contains("<w:tbl>") && body.contains("Heading1"))
        #expect(zip.paths.contains { $0.hasPrefix("word/media/") })
        let plain = try await Fixture.run("to-word", [Rich.pdf()], ["images": .bool(false)])
        let without = try ZipReader(url: plain.files[0]).paths
        #expect(!without.contains { $0.hasPrefix("word/media/") })
        #expect(plain.notes.contains { $0.contains("Pictures were left out") } && !r.notes.contains { $0.contains("were left out") })
    }

    @Test func ebookUsesTitleAndAuthor() async throws {
        let r = try await Fixture.run("to-epub", [Rich.pdf()], ["title": .string("My garden"), "author": .string("Ada")])
        let zip = try ZipReader(url: r.files[0])
        #expect(zip.paths.first == "mimetype")
        let path = try #require(zip.paths.first { $0.hasSuffix(".opf") })
        let package = String(decoding: try zip.data(path), as: UTF8.self)
        #expect(package.contains("My garden") && package.contains("Ada"))
    }

    @Test func slidesHaveBoxesOverAQuietPicture() async throws {
        let r = try await Fixture.run("to-powerpoint", [Rich.pdf(pages: 2)])
        let zip = try ZipReader(url: r.files[0])
        let slide = String(decoding: try zip.data("ppt/slides/slide2.xml"), as: UTF8.self)
        #expect(slide.contains("Garden plan 2") && slide.contains("Tomato"))
        #expect(r.tips.contains { $0.hasPrefix("Fonts") } && !r.notes.contains { $0.hasPrefix("Fonts") })
        let path = try #require(zip.paths.first { $0.hasPrefix("ppt/media/") })
        let url = try Fixture.folder().appendingPathComponent("picture.jpg")
        try zip.data(path).write(to: url)
        let picture = try Rich.image(url)
        // Where the heading was, the picture is empty now, and the photo is still there.
        let scale = CGFloat(picture.width) / 612
        var dark = 0
        for x in stride(from: 72, to: 220, by: 2) { for y in stride(from: 72, to: 92, by: 2) where try Rich.pixel(picture, Int(CGFloat(x) * scale), Int(CGFloat(y) * scale))[0] < 128 { dark += 1 } }
        #expect(dark == 0)
        #expect(try Rich.pixel(picture, Int(192 * scale), Int(462 * scale))[2] > 150)
        let exact = try await Fixture.run("to-powerpoint", [Rich.pdf()], ["mode": .string("exact")])
        let flat = String(decoding: try ZipReader(url: exact.files[0]).data("ppt/slides/slide1.xml"), as: UTF8.self)
        #expect(!flat.contains("Garden plan"))
    }

    @Test func tablesBecomeSpreadsheets() async throws {
        let file = try Rich.pdf(pages: 2)
        let r = try await Fixture.run("to-csv", [file])
        #expect(r.files.count == 2 && r.report.first?.rows.count == 2)
        #expect(r.tips.contains { $0.contains("Headers") } && r.notes.isEmpty, "\(r.notes)")
        let first = try String(contentsOf: r.files[0], encoding: .utf8)
        #expect(first.contains("Tomato,12"))
        let one = try await Fixture.run("to-csv", [file], ["separate": .bool(false)])
        let all = try String(contentsOf: one.files[0], encoding: .utf8)
        #expect(one.files.count == 1 && all.contains("Table 2, page 2"))
        await #expect { try await Fixture.run("to-csv", [Fixture.pdf(pages: 1)]) } throws: { ($0 as? ToolError)?.title == "No tables found" }
    }

    @Test func comicHasNumberedPages() async throws {
        let r = try await Fixture.run("to-cbz", [Fixture.pdf(pages: 3)], ["dpi": .string("96")])
        #expect(r.files[0].pathExtension == "cbz")
        #expect(try ZipReader(url: r.files[0]).paths == ["001.jpg", "002.jpg", "003.jpg", "ComicInfo.xml"])
    }

    @Test func pagesBecomePictures() async throws {
        let file = try Fixture.pdf(pages: 3)
        for (id, ext) in [("to-png", "png"), ("to-jpg", "jpg"), ("to-webp", "webp"), ("to-heic", "heic")] as [(ToolID, String)] {
            let r = try await Fixture.run(id, [file], ["dpi": .string("96"), "pages": .string("1, 3")])
            #expect(r.files.map(\.lastPathComponent) == ["Sample page 1.\(ext)", "Sample page 3.\(ext)"])
            let size = try Rich.size(r.files[0])
            #expect(size.width == 816 && size.height == 1056, "\(id)")
            // Nothing is saved before the person picks a place for it.
            #expect(r.message.hasPrefix("Made 2 ") && r.message.hasSuffix(" pictures."), "\(id)")
        }
    }

    @Test func pngCanBeClearAndZipped() async throws {
        let file = try Fixture.pdf(pages: 2)
        let clear = try await Fixture.run("to-png", [file], ["dpi": .string("96"), "transparent": .bool(true), "pages": .string("1")])
        #expect(try Rich.pixel(Rich.image(clear.files[0]), 5, 5)[3] == 0)
        let white = try await Fixture.run("to-png", [file], ["dpi": .string("96"), "zip": .bool(true)])
        let packed = try ZipReader(url: white.files[0]).paths
        #expect(white.files.count == 1 && packed == ["Sample page 1.png", "Sample page 2.png"])
    }

    @Test func tiffAndGifHoldAllPages() async throws {
        let file = try Fixture.pdf(pages: 3)
        let tiff = try await Fixture.run("to-tiff", [file], ["dpi": .string("96")])
        let sheets = try Rich.size(tiff.files[0]).count
        #expect(tiff.files.count == 1 && sheets == 3 && tiff.message == "Put 3 pages into one TIFF file.")
        let single = try await Fixture.run("to-tiff", [file], ["dpi": .string("96"), "multipage": .bool(false)])
        #expect(single.files.count == 3)
        let moving = try await Fixture.run("to-bmp-gif", [file], ["format": .string("animated"), "seconds": .number(2)])
        let frames = try Rich.size(moving.files[0]).count
        #expect(moving.files.count == 1 && frames == 3)
        #expect(moving.tips.contains { $0.contains("256 colors") } && moving.notes.isEmpty && tiff.tips.isEmpty)
        let source = try #require(CGImageSourceCreateWithURL(moving.files[0] as CFURL, nil))
        let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let gif = all?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0
        #expect(abs(delay - 2) < 0.05)
        let bmp = try await Fixture.run("to-bmp-gif", [file], ["format": .string("bmp")])
        #expect(bmp.files.count == 3 && bmp.files[0].pathExtension == "bmp")
        // Nothing but the results stays in the folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: moving.files[0].deletingLastPathComponent().path)
        #expect(left.count == 1)
    }

    @Test func longPictureStacksPages() async throws {
        let r = try await Fixture.run("to-long-image", [Fixture.pdf(pages: 3)], ["gap": .number(20)])
        let size = try Rich.size(r.files[0])
        #expect(r.files.count == 1 && size.width == 1275 && size.height == 3 * 1650 + 40)
    }

    @Test func imagesComeOutAsTheyWentIn() async throws {
        let jpeg = try ImageCodec.encode(Fixture.image(), as: .jpg)
        var shared: PDFObject?
        let d = Bare.document(["q 200 0 0 150 50 500 cm /A Do Q q 100 0 0 75 50 300 cm /B Do Q q 10 0 0 10 5 5 cm /C Do Q", "q 200 0 0 150 50 500 cm /A Do Q"]) { d, n, _, resources in
            func image(_ data: Data, _ w: Int, _ h: Int, _ space: String, _ filter: String?) -> PDFObject {
                let i = d.makeIndirect(d.newStream(data, filter: filter))
                i["/Type"] = d.newName("/XObject"); i["/Subtype"] = d.newName("/Image"); i["/Width"] = d.newInt(w); i["/Height"] = d.newInt(h)
                i["/BitsPerComponent"] = d.newInt(8); i["/ColorSpace"] = d.newName(space)
                return i
            }
            if n == 1 { resources["/XObject"] = shared; return }
            // Red pixels whose left half is see-through.
            let red = image(Data((0..<3600).flatMap { _ in [255, 0, 0] as [UInt8] }), 60, 60, "/DeviceRGB", nil)
            red["/SMask"] = image(Data((0..<3600).map { $0 % 60 < 30 ? 0 : 255 }), 60, 60, "/DeviceGray", nil)
            let dot = image(Data(repeating: 0, count: 100), 10, 10, "/DeviceGray", nil)
            // The second page shows the first picture again, which counts once.
            shared = d.makeIndirect(d.newDictionary(["/A": image(jpeg, 400, 300, "/DeviceRGB", "/DCTDecode"), "/B": red, "/C": dot]))
            resources["/XObject"] = shared
        }
        let file = try Rich.save(d, "Album")
        let r = try await Fixture.run("extract-images", [file])
        #expect(r.files.map(\.pathExtension) == ["jpg", "png"] && r.message.hasPrefix("Found 2 pictures.") && r.message.contains("Skipped 1"))
        #expect(try Data(contentsOf: r.files[0]) == jpeg)
        let picture = try Rich.image(r.files[1])
        #expect(picture.width == 60 && picture.height == 60)
        #expect(try Rich.pixel(picture, 5, 30)[3] == 0)
        let solid = try Rich.pixel(picture, 50, 30)
        #expect(solid[0] > 200 && solid[1] < 60 && solid[3] == 255)
        let every = try await Fixture.run("extract-images", [file], ["skipSmall": .bool(false)])
        #expect(every.files.count == 3)
        await #expect { try await Fixture.run("extract-images", [Fixture.pdf(pages: 1)]) } throws: { ($0 as? ToolError)?.title == "No pictures found" }
    }

    @Test func archiveKeepsPagesReadable() async throws {
        let file = try Rich.pdf(pages: 2)
        for (id, mark) in [("pdfa", "pdfaid:part"), ("pdfx", "PDF/X-4"), ("pdfua", "pdfuaid:part")] {
            let r = try await Fixture.run("to-archive", [file], ["standard": .string(id)])
            let out = try QPDFDocument(url: r.files[0])
            let xmp = String(decoding: out.root["/Metadata"]?.streamData() ?? Data(), as: UTF8.self)
            #expect(out.pageCount == 2 && xmp.contains(mark))
            let profile = out.root["/OutputIntents"]?[0]["/DestOutputProfile"]?.streamData()?.count ?? 0
            if id != "pdfua" { #expect(profile > 400) }
            #expect(try Fixture.texts(r.files[0])[1].contains("Garden plan 2"))
            #expect(r.notes.contains { $0.contains("not a certified check") })
        }
    }

    @Test func archiveRedrawsPagesWithoutTheirFonts() async throws {
        let file = try Rich.save(Bare.document([Bare.article]), "Tomatoes")
        let r = try await Fixture.run("to-archive", [file])
        #expect(r.notes.contains { $0.contains("Page 1 used fonts") })
        // The words are still there, now in a font that is part of the file.
        #expect(try Fixture.texts(r.files[0])[0].contains("Plant the seed"))
        let page = try ExportReader(QPDFDocument(url: r.files[0])).read(0)
        #expect(!page.fonts.isEmpty && page.fonts.allSatisfy { $0.font.embedded && !$0.visible })
    }
}
