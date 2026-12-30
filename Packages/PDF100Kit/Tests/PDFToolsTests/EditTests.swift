import CoreGraphics
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

@Suite struct EditTests {
    // MARK: Helpers

    /// Red, green and blue at a point measured from the top left of the upright page.
    private func color(_ url: URL, page: Int = 0, x: Double, y: Double) throws -> [Int] {
        let p = try #require(PDFDocument(url: url)?.page(at: page))
        let image = try PageImage.render(p, dpi: 144)
        let spot = try #require(image.cropping(to: CGRect(x: Int(x * 2), y: Int(y * 2), width: 1, height: 1)))
        let c = try #require(PageImage.bitmap(width: 1, height: 1))
        c.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let b = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        return [Int(b[0]), Int(b[1]), Int(b[2])]
    }
    private func isRed(_ c: [Int]) -> Bool { c[0] > 180 && c[1] < 90 && c[2] < 90 }
    private func structure(_ url: URL) throws -> QPDFDocument { try QPDFDocument(url: url) }
    private func save(_ doc: QPDFDocument, _ name: String = "Made") throws -> InputFile {
        let url = try Fixture.folder().appendingPathComponent("\(name).pdf")
        try doc.write().write(to: url)
        return InputFile(url: url)
    }
    private func setter(_ doc: QPDFDocument) -> TextSetter { EditSupport.setter(doc) }
    /// A form with a text field, a checkbox and a comb field on one page.
    private func form() throws -> InputFile {
        let doc = try PDFSource.structure(try Fixture.pdf(texts: ["Name:\nI agree\nCode:"]))
        try PDFForm.add([
            PDFForm.NewField(name: "Name", title: "Your name", page: 0, rect: ContentRect(left: 150, bottom: 696, right: 400, top: 716)),
            PDFForm.NewField(name: "Agree", title: "", page: 0, rect: ContentRect(left: 150, bottom: 672, right: 164, top: 686), isCheckbox: true),
            PDFForm.NewField(name: "Code", title: "Code", page: 0, rect: ContentRect(left: 150, bottom: 640, right: 270, top: 662), comb: 6),
        ], to: doc, setter: setter(doc))
        return try save(doc, "Form")
    }

    // MARK: 78 Edit content

    @Test func listsTextWhereItStands() throws {
        let file = try Fixture.pdf(texts: ["First line\nSecond line"])
        let items = try EditableContent.items(file, page: 0)
        let texts = items.compactMap { i -> String? in if case let .text(t) = i.kind { return t }; return nil }
        #expect(texts == ["First line", "Second line"])
        let first = try #require(items.first)
        #expect(abs(first.rect.x - 72) < 2 && first.rect.y > 65 && first.rect.y + first.rect.height < 100 && abs(first.fontSize - 18) < 0.5 && !first.isBold)
        #expect(try EditableContent.items(file, page: 9).isEmpty)
    }
    @Test func replacesTextInPlace() async throws {
        let file = try Fixture.pdf(texts: ["Total: 100 euros\nKeep this"])
        let item = try #require(try EditableContent.items(file, page: 0).first)
        // The letters of the new word are not all in the embedded subset of the font.
        let mark = PageMark(page: 0, rect: item.rect, kind: .replaceText(original: "Total: 100 euros", with: "Total: 250 Zloty"))
        let r = try await Fixture.run("edit-content", [file], payload: .marks([mark]))
        let text = try Fixture.texts(r.files[0])[0]
        #expect(text.contains("Total: 250 Zloty") && text.contains("Keep this") && !text.contains("100") && !text.contains("euros"))
        let after = try #require(try EditableContent.items(InputFile(url: r.files[0]), page: 0).first)
        #expect(abs(after.rect.x - item.rect.x) < 1 && abs(after.rect.y - item.rect.y) < 3)
    }
    @Test func deletesTextAndReportsWhatItCantFind() async throws {
        let file = try Fixture.pdf(texts: ["Remove me\nKeep this"])
        let item = try #require(try EditableContent.items(file, page: 0).first)
        let gone = PageMark(page: 0, rect: item.rect, kind: .replaceText(original: "Remove me", with: ""))
        let lost = PageMark(page: 0, rect: PageMark.Rect(x: 400, y: 600, width: 50, height: 10), kind: .replaceText(original: "Not there", with: "x"))
        let r = try await Fixture.run("edit-content", [file], payload: .marks([gone, lost]))
        #expect(try Fixture.texts(r.files[0]) == ["Keep this"])
        #expect(r.notes.contains { $0.contains("Not there") })
        await #expect(throws: ToolError.self) { try await Fixture.run("edit-content", [file], payload: .marks([lost])) }
    }
    @Test func swapsAndRemovesPictures() async throws {
        let canvas = try PDFCanvas()
        canvas.page(CGSize(width: 400, height: 400)) { c in
            c.draw(Fixture.image(), in: CGRect(x: 50, y: 200, width: 200, height: 150))
            TextLine("Caption", font: TextLine.font(18), color: .hex("#000000")).draw(in: c, at: CGPoint(x: 50, y: 150))
        }
        let url = try Fixture.folder().appendingPathComponent("Photo.pdf")
        try canvas.finish().write(to: url)
        let file = InputFile(url: url)
        let picture = try #require(try EditableContent.items(file, page: 0).first { $0.kind == .image })
        #expect(abs(picture.rect.x - 50) < 1 && abs(picture.rect.y - 50) < 1 && abs(picture.rect.width - 200) < 1 && abs(picture.rect.height - 150) < 1)
        let c = try #require(PageImage.bitmap(width: 40, height: 30))
        c.setFillColor(.hex("#FF0000")); c.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let red = try ImageCodec.encode(try #require(c.makeImage()), as: .png)
        let swapped = try await Fixture.run("edit-content", [file], payload: .marks([PageMark(page: 0, rect: picture.rect, kind: .replaceImage(red))]))
        #expect(isRed(try color(swapped.files[0], x: 150, y: 125)))
        #expect(try Fixture.texts(swapped.files[0])[0].contains("Caption"))
        let removed = try await Fixture.run("edit-content", [file], payload: .marks([PageMark(page: 0, rect: picture.rect, kind: .replaceImage(nil))]))
        #expect(try color(removed.files[0], x: 150, y: 125) == [255, 255, 255])
        #expect(try PageContent(document: structure(removed.files[0]), page: 0).images.isEmpty)
    }

    // MARK: 79, 80, 86 Placing things

    @Test func placesTextAndShapesOnTurnedPages() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(pages: 1))
        doc.page(0)["/Rotate"] = doc.newInt(90)
        let file = try save(doc)
        let marks = [
            PageMark(page: 0, rect: PageMark.Rect(x: 100, y: 200, width: 200, height: 30), kind: .text("Hello there\nSecond", size: 20, bold: true, font: "sans")),
            PageMark(page: 0, rect: PageMark.Rect(x: 10, y: 20, width: 40, height: 30), kind: .shape(.rectangle, lineWidth: 1, filled: true), color: "#FF0000"),
            PageMark(page: 0, rect: PageMark.Rect(x: 300, y: 300, width: 100, height: 0.01), kind: .shape(.line, lineWidth: 8, filled: false), color: "#FF0000", rotation: 90),
            PageMark(page: 0, rect: PageMark.Rect(x: 500, y: 100, width: 60, height: 20), kind: .ink([PageMark.Stroke(points: (0...20).map { PageMark.Point(500 + Double($0) * 3, 110) }, width: 6)]), color: "#FF0000"),
        ]
        let r = try await Fixture.run("add-content", [file], payload: .marks(marks))
        let out = r.files[0]
        let text = try Fixture.texts(out)[0]
        #expect(text.contains("Page 1") && text.contains("Hello there") && text.contains("Second"))
        #expect(try isRed(color(out, x: 30, y: 35)) && isRed(color(out, x: 350, y: 270)) && isRed(color(out, x: 350, y: 330)) && isRed(color(out, x: 530, y: 110)))
        #expect(try color(out, x: 320, y: 300) == [255, 255, 255])
        let line = try #require(try EditableContent.items(InputFile(url: out), page: 0).first { $0.kind == .text("Hello there") })
        #expect(abs(line.rect.x - 100) < 2 && abs(line.rect.y - 200) < 6)
    }
    @Test func signsWithAPictureAndStampsWithOpacity() async throws {
        let file = try Fixture.pdf(pages: 2)
        let png = try ImageCodec.encode(Fixture.image(), as: .png)
        let r = try await Fixture.run("sign", [file], payload: .marks([PageMark(page: 1, rect: PageMark.Rect(x: 100, y: 400, width: 200, height: 150), kind: .image(png))]))
        #expect(r.files[0].lastPathComponent == "Sample signed.pdf" && r.message.contains("page 2"))
        let blue = try color(r.files[0], page: 1, x: 200, y: 475)
        #expect(blue[2] > 150 && blue[0] < 90)
        let pale = PageMark(page: 0, rect: PageMark.Rect(x: 100, y: 400, width: 100, height: 100), kind: .shape(.ellipse, lineWidth: 2, filled: true), color: "#FF0000", opacity: 0.5)
        let s = try await Fixture.run("stamp", [file], payload: .marks([pale]))
        let c = try color(s.files[0], x: 150, y: 450)
        #expect(c[0] > 240 && (100...155).contains(c[1]))
        await #expect(throws: ToolError.self) { try await Fixture.run("sign", [file]) }
    }

    // MARK: 81, 82 Forms

    @Test func fillsFormsAndKeepsThemForms() async throws {
        let file = try form()
        let fields = try FormReader.fields(file)
        #expect(fields.map(\.id) == ["Name", "Agree", "Code"] && fields[0].label == "Your name" && fields[1].kind == .checkbox && fields[1].value == "Off")
        #expect(abs(fields[0].rect.y - 76) < 1 && abs(fields[0].rect.width - 250) < 1)
        let r = try await Fixture.run("fill-form", [file], payload: .formValues(["Name": "Zoë 山田", "Agree": "On", "Code": "AB1234567", "Nope": "x"]))
        let after = try FormReader.fields(InputFile(url: r.files[0]))
        #expect(after.map(\.value) == ["Zoë 山田", "On", "AB1234"])
        #expect(r.notes.contains { $0.contains("6 characters") } && r.notes.contains { $0.contains("Nope") })
        // The new values have to be visible in every reader, so they are part of the fields' own pictures.
        let page = try #require(PDFDocument(url: r.files[0])?.page(at: 0))
        #expect(page.annotations.count == 3)
        let flat = try await Fixture.run("flatten", [InputFile(url: r.files[0])])
        // Compared without radicals, see `Fixture.words`. What the page really says is printed if a word is missing.
        let text = try Fixture.words(flat.files[0])[0], raw = Fixture.scalars(try Fixture.texts(flat.files[0])[0])
        for part in ["Zoë", "山田"] { #expect(text.contains(part), "\(part) in \(text), stored as \(raw)") }
        await #expect(throws: ToolError.self) { try await Fixture.run("fill-form", [try Fixture.pdf()], payload: .formValues(["a": "b"])) }
    }
    @Test func findsPlacesToWrite() async throws {
        let canvas = try PDFCanvas()
        canvas.page(CGSize(width: 612, height: 792)) { c in
            TextLine("First name", font: TextLine.font(12), color: .hex("#000000")).draw(in: c, at: CGPoint(x: 72, y: 700))
            c.setLineWidth(1)
            c.beginPath(); c.move(to: CGPoint(x: 150, y: 698)); c.addLine(to: CGPoint(x: 400, y: 698)); c.strokePath()
            c.stroke(CGRect(x: 72, y: 650, width: 12, height: 12))
            TextLine("I agree", font: TextLine.font(12), color: .hex("#000000")).draw(in: c, at: CGPoint(x: 92, y: 652))
        }
        let url = try Fixture.folder().appendingPathComponent("Flat.pdf")
        try canvas.finish().write(to: url)
        let r = try await Fixture.run("detect-fields", [InputFile(url: url)])
        let fields = try FormReader.fields(InputFile(url: r.files[0]))
        #expect(fields.map(\.kind) == [.text(multiline: false), .checkbox] && fields.map(\.label) == ["First name", "I agree"])
        #expect(r.message.contains("1 text field and 1 checkbox"))
        await #expect(throws: ToolError.self) { try await Fixture.run("detect-fields", [try Fixture.pdf(texts: ["Only words here"])]) }
    }

    // MARK: 83, 87, 88 Notes

    @Test func writesRealNotesThenFlattensOrRemovesThem() async throws {
        let file = try Fixture.pdf(texts: ["Mark these words"])
        let line = PageMark.Rect(x: 72, y: 74, width: 140, height: 20)
        let marks = [
            PageMark(page: 0, rect: line, kind: .highlight([line]), color: "#FFE000", opacity: 1),
            PageMark(page: 0, rect: PageMark.Rect(x: 300, y: 80, width: 20, height: 20), kind: .note("Ask Maria"), color: "#FFCC00"),
            PageMark(page: 0, rect: PageMark.Rect(x: 100, y: 300, width: 200, height: 0.01), kind: .shape(.arrow, lineWidth: 4, filled: false), color: "#FF0000"),
            PageMark(page: 0, rect: PageMark.Rect(x: 100, y: 400, width: 200, height: 40), kind: .text("Typed note", size: 14, bold: false, font: "sans")),
        ]
        let r = try await Fixture.run("annotate", [file], payload: .marks(marks))
        let noted = try structure(r.files[0])
        #expect(noted.page(0)["/Annots"]?.array?.compactMap { $0["/Subtype"]?.name } == ["/Highlight", "/Text", "/Line", "/FreeText"])
        #expect(noted.page(0)["/Annots"]?.array?.allSatisfy { $0["/AP"]?["/N"] != nil } == true)
        let page = try #require(PDFDocument(url: r.files[0])?.page(at: 0))
        #expect(page.annotations.contains { $0.contents == "Ask Maria" })
        #expect(isRed(try color(r.files[0], x: 180, y: 300)))
        let yellow = try color(r.files[0], x: 210, y: 78)
        #expect(yellow[0] > 230 && yellow[2] < 120)

        let flat = try await Fixture.run("flatten", [InputFile(url: r.files[0])])
        #expect(try structure(flat.files[0]).page(0)["/Annots"] == nil && isRed(try color(flat.files[0], x: 180, y: 300)))
        #expect(try Fixture.texts(flat.files[0])[0].contains("Typed note"))
        let clean = try await Fixture.run("remove-annotations", [InputFile(url: r.files[0])])
        #expect(try clean.message.hasPrefix("4 notes") && !isRed(color(clean.files[0], x: 180, y: 300)))
        #expect(try Fixture.texts(clean.files[0]) == ["Mark these words"])
        let nothing = try await Fixture.run("remove-annotations", [file])
        #expect(nothing.files.isEmpty && !nothing.message.isEmpty)
    }
    @Test func keepsFormsAndLinksWhenAsked() async throws {
        let doc = try PDFSource.structure(try form())
        doc.page(0)["/Annots"]?.append(doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Link /Rect [0 0 50 50] /A << /S /URI /URI (https://example.com) >> >>")))
        doc.page(0)["/Annots"]?.append(doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Square /Rect [60 0 90 50] /C [1 0 0] >>")))
        let file = try save(doc)
        let kept = try await Fixture.run("remove-annotations", [file])
        #expect(try structure(kept.files[0]).page(0)["/Annots"]?.count == 4 && FormReader.fields(InputFile(url: kept.files[0])).count == 3)
        let bare = try await Fixture.run("remove-annotations", [file], ["keepLinks": .bool(false), "keepForms": .bool(false)])
        let d = try structure(bare.files[0])
        #expect(d.page(0)["/Annots"] == nil && d.root["/AcroForm"] == nil)
    }

    // MARK: 84, 85 Watermarks

    @Test func watermarksOnlyTheChosenPages() async throws {
        let file = try Fixture.pdf(pages: 3)
        for style in ["diagonal", "straight", "tiled"] {
            let r = try await Fixture.run("watermark-text", [file], ["text": .string("SECRET"), "style": .string(style), "pages": .string("1,3"), "size": .number(144)])
            let texts = try Fixture.texts(r.files[0])
            #expect(texts[0].contains("SECRET") && !texts[1].contains("SECRET") && texts[2].contains("SECRET") && texts[0].contains("Page 1"), "\(style)")
            // The words have to stay on the page, however large they were asked for.
            let c = try PageContent(document: structure(r.files[0]), page: 0)
            let box = c.glyphs.filter { $0.text == "S" }.map(\.box)
            #expect(!box.isEmpty)
            if style != "tiled" { #expect(c.glyphs.allSatisfy { $0.box.left > -20 && $0.box.right < 632 && $0.box.bottom > -20 && $0.box.top < 812 }) }
        }
        await #expect(throws: ToolError.self) { try await Fixture.run("watermark-text", [file], ["text": .string("  ")]) }
    }
    @Test func putsALogoInTheCorner() async throws {
        let logo = try Fixture.folder().appendingPathComponent("logo.png")
        let c = try #require(PageImage.bitmap(width: 100, height: 50))
        c.setFillColor(.hex("#FF0000")); c.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        try ImageCodec.encode(try #require(c.makeImage()), as: .png).write(to: logo)
        let r = try await Fixture.run("watermark-image", [try Fixture.pdf(pages: 1)], ["image": .file(logo), "place": .string("bottomRight"), "scale": .number(20), "opacity": .number(100)])
        #expect(try isRed(color(r.files[0], x: 540, y: 750)) && !isRed(color(r.files[0], x: 306, y: 396)))
        await #expect(throws: ToolError.self) { try await Fixture.run("watermark-image", [try Fixture.pdf(pages: 1)]) }
    }
    @Test func tiledPicturesStayOnThePage() {
        let page = CGSize(width: 600, height: 800)
        for (place, share) in [("tiled", 0.2), ("tiled", 1), ("center", 0.4), ("topLeft", 1)] {
            let r = PicturePlaces.rects(place, page: page, picture: CGSize(width: 3, height: 2), share: CGFloat(share))
            #expect(!r.isEmpty && r.allSatisfy { CGRect(origin: .zero, size: page).insetBy(dx: -0.01, dy: -0.01).contains($0) && abs($0.width / $0.height - 1.5) < 0.01 })
        }
    }

    // MARK: 89 Bookmarks

    @Test func bookmarksRoundTrip() async throws {
        let file = try Fixture.pdf(pages: 4)
        let list = [Bookmark(title: "Einführung 日本", page: 0, children: [Bookmark(title: "Part", page: 1), Bookmark(title: "", page: 99)]), Bookmark(title: "End", page: 3)]
        let r = try await Fixture.run("bookmarks", [file], payload: .bookmarks(list))
        let back = try BookmarkReader.read(InputFile(url: r.files[0]))
        #expect(back.map(\.title) == ["Einführung 日本", "End"] && back.map(\.page) == [0, 3])
        #expect(back[0].children.map(\.title) == ["Part", "Page 4"] && back[0].children.map(\.page) == [1, 3] && r.notes.count == 1)
        // An outline finds its entries through its document but doesn't keep it, so the document has to outlive the checks.
        let read = try #require(PDFDocument(url: r.files[0]))
        try withExtendedLifetime(read) {
            let outline = try #require(read.outlineRoot)
            #expect(outline.numberOfChildren == 2)
            #expect(outline.child(at: 0)?.numberOfChildren == 2)
            #expect(outline.child(at: 0)?.label == "Einführung 日本")
        }
        let none = try await Fixture.run("bookmarks", [InputFile(url: r.files[0])], payload: .bookmarks([]))
        #expect(try BookmarkReader.read(InputFile(url: none.files[0])).isEmpty)
    }
}
