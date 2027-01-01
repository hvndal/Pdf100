import CQPDF
import Foundation
import Testing
@testable import QPDFKit

@Suite struct ContentLexerTests {
    func ops(_ s: String) -> [ContentOperator] { ContentLexer.operators(in: Array(s.utf8)).operators }
    @Test func operandsAndStrings() {
        let o = ops("q 1 0 0 -1.5 .25 +7 cm BT /F#31 12 Tf (a\\(b\\)\\101(x)\\\n) Tj <4a4B5> Tj [(A) -120 (B)]TJ /P <</MCID 0/A [1 (z)]>> BDC % note\nET true null")
        #expect(o.map(\.name) == ["q", "cm", "BT", "Tf", "Tj", "Tj", "TJ", "BDC", "ET"])
        #expect(o[1].operands.compactMap(\.number) == [1, 0, 0, -1.5, 0.25, 7])
        #expect(o[3].operands[0] == .name("/F1"))
        #expect(o[4].operands[0] == .string(Array("a(b)A(x)".utf8)))
        #expect(o[5].operands[0] == .string([0x4A, 0x4B, 0x50]))
        #expect(o[7].operands[1] == .dictionary(["/MCID": .number(0), "/A": .array([.number(1), .string([122])])]))
    }
    @Test func inlineImagesWithTrickyData() {
        var bytes = Array("q BI /W 4 /H 2 /BPC 8 /CS /G ID ".utf8)
        bytes += [32, 69, 73, 32, 1, 2, 3, 4]
        bytes += Array("\nEI Q BI /W 1 /H 1 /F /Fl ID ".utf8) + [200, 32, 69, 73, 32, 199, 10] + Array("EI\nq".utf8)
        let (o, damaged) = ContentLexer.operators(in: bytes)
        #expect(o.map(\.name) == ["q", "BI", "Q", "BI", "q"] && !damaged)
        #expect(o[1].inlineImage?.data.count == 8 && o[3].inlineImage?.data.count == 6)
    }
    @Test func brokenInputEndsAndKeepsGoing() {
        #expect(ops("[(a) 1 Tj (b) Tj").map(\.name) == ["Tj", "Tj"])
        #expect(ops(") } 1 w >> S").map(\.name) == ["w", "S"])
        #expect(ops("(never closed").isEmpty)
        #expect(ops("--5 1.2.3 12-3 w")[0].operands.compactMap(\.number) == [-5, 1.2, 12])
    }
    @Test func writesValuesBack() {
        let v = ContentValue.dictionary(["/A B": .array([.number(1.5), .name("/x#")]), "/S": .string([1, 255])])
        let o = ops(v.syntax + " X")
        #expect(o.first?.operands.first == v)
    }
}

/// One page with the given content and resources. F1 is Helvetica, F2 Times.
func onePage(_ content: String, resources: String = "", rotate: Int = 0, box: String = "[0 0 612 792]", setUp: (QPDFDocument, PDFObject) throws -> Void = { _, _ in }) throws -> QPDFDocument {
    let base = QPDFDocument()
    let page = try base.parse("""
        << /Type /Page /MediaBox \(box) /Rotate \(rotate) /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>
        /F2 << /Type /Font /Subtype /Type1 /BaseFont /Times-Roman >> >> \(resources) >> >>
        """)
    page["/Contents"] = base.newStream(Data(content.utf8))
    try setUp(base, page)
    _ = qpdf_add_page(base.q, base.q, base.makeIndirect(page).handle, 0)
    try base.check()
    return try QPDFDocument(data: base.write())
}
func reopened(_ doc: QPDFDocument) throws -> QPDFDocument { try QPDFDocument(data: doc.write()) }
func lineTexts(_ doc: QPDFDocument, page: Int = 0) throws -> [String] { try PageContent(document: doc, page: page).lines().map(\.text) }

@Suite struct PageContentTests {
    @Test func positionsWithSpacingScaleAndRise() throws {
        let doc = try onePage("BT /F1 10 Tf 2 Tc 3 Tw 50 Tz 1 0 0 1 100 200 Tm 4 Ts (A B) Tj [(C) -1000 (D)] TJ ET")
        let g = try PageContent(document: doc, page: 0).glyphs
        #expect(g.compactMap(\.text) == ["A", " ", "B", "C", "D"])
        // A is 6.67 wide; with 2 points of spacing at half width it moves the pen by 4.335.
        #expect(abs(g[1].origin.x - 104.335) < 0.01 && abs(g[0].origin.y - 204) < 0.01)
        #expect(abs(g[2].origin.x - (104.335 + (2.78 + 5) / 2)) < 0.01)
        #expect(abs(g[4].origin.x - (g[3].origin.x + (7.22 + 2 + 10) / 2)) < 0.01)
    }
    @Test func nestedFormsKeepTheirPlace() throws {
        let doc = try onePage("q 2 0 0 2 10 20 cm /X1 Do Q /X1 Do") { d, page in
            let form = d.newStream(Data("BT /F1 10 Tf 5 5 Td (Hi) Tj ET".utf8))
            form["/Subtype"] = d.newName("Form"); form["/BBox"] = d.newArray(numbers: [0, 0, 100, 100]); form["/Matrix"] = d.newArray(numbers: [1, 0, 0, 1, 3, 0])
            page["/Resources"]?["/XObject"] = d.newDictionary(["/X1": d.makeIndirect(form)])
        }
        let g = try PageContent(document: doc, page: 0).glyphs
        #expect(g.count == 4 && g[0].origin == ContentPoint(26, 30) && g[2].origin == ContentPoint(8, 5) && g[0].size == 20)
    }
    @Test func linesJoinWordsAndSplitColumns() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td (First) Tj 30 0 Td (word) Tj 200 0 Td (Column) Tj -230 -20 Td [(Second) -278 (line)] TJ ET")
        #expect(try lineTexts(doc) == ["First word", "Column", "Second line"])
    }
}

@Suite struct FontFamilyTests {
    @Test func namesWithSerifs() {
        for n in ["TimesNewRomanPSMT", "Times-Roman", "Georgia-Bold", "AGaramondPro", "Fraunces-Bold", "BookmanOldStyle", "CenturySchoolbook", "LiberationSerif", "NotoSerifCJKjp-Regular", "MS-Mincho", "SimSun", "STSongti-SC", "Batang", "Rockwell", "CMR10", "Lora-Regular", "Palatino Linotype", "PT Serif"] { #expect(FontFamily.isSerif(n), "\(n)") }
        for n in ["Helvetica-Roman", "ArialMT", "MicrosoftSansSerif", "CenturyGothic", "MS-Gothic", "Futura-Book", "NotoSans", "MerriweatherSans-Bold", "Verdana", "Floralies", "Flamingo", "Calibri", ""] { #expect(!FontFamily.isSerif(n), "\(n)") }
    }
    /// The font's own word counts more than its name.
    @Test func theFontFileKnowsBest() throws {
        func file(_ family: Int, _ shape: [Int]) -> [UInt8] {
            var table = [UInt8](repeating: 0, count: 96)
            table[30] = UInt8(family); table[32] = UInt8(shape[0]); table[33] = UInt8(shape[1])
            return [0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0] + Array("OS/2".utf8) + [0, 0, 0, 0, 0, 0, 0, 28, 0, 0, 0, 96] + table
        }
        for (family, shape, want) in [(1, [0, 0], true), (8, [2, 2], false), (0, [2, 3], true), (0, [2, 11], false), (0, [0, 0], nil), (0, [3, 5], nil)] as [(Int, [Int], Bool?)] {
            #expect(FontProgram(sfnt: file(family, shape))?.isSerif == want, "\(family) \(shape)")
        }
    }
}

@Suite struct TextEditorTests {
    func donor(_ doc: QPDFDocument) -> TextEditor.Donor { { text, style in try StandardFont(doc, style).run(text).map { [$0] } } }
    @Test func replacesAndMovesTheRestOfTheLine() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td (Total: 100 EUR now) Tj 0 -20 Td (Next line) Tj ET")
        let c = try PageContent(document: doc, page: 0), line = c.lines()[0]
        let before = c.glyphs.last { $0.text == "w" }!.end.x
        let e = TextEditor(c, donor: donor(doc))
        try e.replace(line, with: "Total: 12500 EUR now")
        e.apply(); try c.commit()
        let after = try PageContent(document: reopened(doc), page: 0)
        #expect(after.lines().map(\.text) == ["Total: 12500 EUR now", "Next line"])
        #expect(!e.usedSubstitute)
        // Two more digits of 0.556 em each.
        #expect(abs(after.glyphs.last { $0.text == "w" }!.end.x - before - 2 * 0.556 * 12) < 0.05)
        #expect(after.glyphs.first { $0.text == "N" }!.origin == ContentPoint(72, 680))
    }
    @Test func deletingAndAppending() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td [(Se) 20 (cret)] TJ 14 TL (Kept) ' ET")
        let c = try PageContent(document: doc, page: 0), lines = c.lines()
        let e = TextEditor(c, donor: donor(doc))
        try e.replace(lines[0], with: "")
        try e.replace(lines[1], with: "Kept!")
        e.apply(); try c.commit()
        let again = try reopened(doc)
        #expect(try lineTexts(again) == ["Kept!"])
        #expect(!String(decoding: again.page(0).pageContent ?? Data(), as: UTF8.self).contains("cret"))
        #expect(try PageContent(document: again, page: 0).glyphs[0].origin.y == 686)
    }
    @Test func missingLettersUseAnotherFontAndKeepColor() throws {
        // F2 has no encoding for the euro sign in StandardEncoding.
        let doc = try onePage("1 0 0 rg BT /F2 12 Tf 72 700 Td (Price 100 only) Tj ET")
        let c = try PageContent(document: doc, page: 0)
        let e = TextEditor(c, donor: donor(doc))
        try e.replace(c.lines()[0], with: "Price \u{20AC}100 only")
        e.apply(); try c.commit()
        let after = try PageContent(document: reopened(doc), page: 0)
        #expect(e.usedSubstitute && after.lines().map(\.text) == ["Price \u{20AC}100 only"])
        #expect(after.shows.allSatisfy { $0.color == [1, 0, 0] })
        #expect(throws: TextEditor.Failure.self) { try TextEditor(after, donor: donor(doc)).replace(after.lines()[0], with: "\u{65E5}") }
    }
    @Test func onlyThisUseOfASharedFormChanges() throws {
        let doc = try onePage("/X1 Do 1 0 0 1 0 100 cm /X1 Do") { d, page in
            let form = d.newStream(Data("BT /F1 12 Tf 72 100 Td (Shared) Tj ET".utf8))
            form["/Subtype"] = d.newName("Form"); form["/BBox"] = d.newArray(numbers: [0, 0, 600, 700])
            page["/Resources"]?["/XObject"] = d.newDictionary(["/X1": d.makeIndirect(form)])
        }
        let c = try PageContent(document: doc, page: 0)
        let e = TextEditor(c, donor: donor(doc))
        try e.replace(c.lines()[0], with: "Changed")
        e.apply(); try c.commit()
        #expect(Set(try lineTexts(reopened(doc))) == ["Shared", "Changed"])
    }
}

@Suite struct RedactionCoreTests {
    @discardableResult
    func redact(_ doc: QPDFDocument, _ boxes: [ContentRect], decoder: ImageRedaction.Decoder = { _, _ in nil }) throws -> (PageRedactor, PageRedactor.Outcome) {
        let r = PageRedactor(try PageContent(document: doc, page: 0), boxes: boxes)
        let outcome = try r.run(decoder: decoder)
        if outcome == .edited { try r.content.commit() }
        return (r, outcome)
    }
    @Test func lettersGoAndTheRestStays() throws {
        let doc = try onePage("BT /F1 12 Tf 1 Tc 72 700 Td [(My name is ) -20 (John) 15 ( Smith, hello)] TJ 14 TL (Second) ' ET /Span << /ActualText (John) >> BDC EMC")
        let before = try PageContent(document: doc, page: 0)
        let target = before.glyphs[11..<21].reduce(ContentRect.none) { $0.union($1.box) }
        let (r, outcome) = try redact(doc, [target])
        #expect(outcome == .edited && r.removedText == ["John Smith"] && r.glyphCount == 10)
        let out = try reopened(doc), after = try PageContent(document: out, page: 0)
        #expect(after.glyphs.compactMap(\.text).joined() == "My name is , helloSecond")
        #expect(abs(after.glyphs.first { $0.text == "," }!.origin.x - before.glyphs[21].origin.x) < 0.01)
        #expect(after.glyphs.last!.origin == before.glyphs.last!.origin)
        #expect(!String(decoding: try out.write(), as: UTF8.self).contains("John"))
    }
    @Test func picturesLoseOnlyThePixelsUnderTheBox() throws {
        let doc = try onePage("q 100 0 0 100 0 0 cm /I Do Q q 50 0 0 50 300 300 cm /I Do Q") { d, page in
            let image = d.newStream(Data(repeating: 255, count: 100 * 3 * 100))
            for (k, v) in ["/Subtype": "/Image", "/Width": "100", "/Height": "100", "/BitsPerComponent": "8", "/ColorSpace": "/DeviceRGB"] { image[k] = try d.parse(v) }
            let mask = d.newStream(Data(repeating: 255, count: 7 * 50))
            for (k, v) in ["/Subtype": "/Image", "/Width": "50", "/Height": "50", "/BitsPerComponent": "1", "/ColorSpace": "/DeviceGray"] { mask[k] = try d.parse(v) }
            image["/SMask"] = d.makeIndirect(mask)
            page["/Resources"]?["/XObject"] = d.newDictionary(["/I": d.makeIndirect(image)])
        }
        try redact(doc, [ContentRect(left: 10, bottom: 80, right: 30, top: 90)])
        let c = try PageContent(document: reopened(doc), page: 0)
        #expect(c.images.count == 2)
        let a = [UInt8](try #require(c.images[0].object?.streamData())), b = [UInt8](try #require(c.images[1].object?.streamData()))
        // The box is rows 10 to 20 from the top, with one pixel to spare.
        func at(_ d: [UInt8], _ x: Int, _ y: Int) -> UInt8 { d[(y * 100 + x) * 3] }
        #expect(at(a, 15, 15) == 0 && at(a, 9, 9) == 0 && at(a, 30, 20) == 0 && at(a, 8, 15) == 255 && at(a, 32, 15) == 255 && at(a, 15, 22) == 255)
        #expect(b.allSatisfy { $0 == 255 })
        let m = [UInt8](try #require(c.images[0].object?["/SMask"]?.streamData()))
        #expect(m[7 * 7 + 1] == 0 && m[0] == 255 && m[7 * 20] == 255)
        // Cover all of the first one.
        try redact(doc, [ContentRect(left: -1, bottom: -1, right: 101, top: 101)])
        #expect(try PageContent(document: reopened(doc), page: 0).images.count == 1)
    }
    @Test func inlineAndUnreadablePictures() throws {
        let doc = try onePage("q 8 0 0 2 0 0 cm BI /W 8 /H 2 /BPC 1 /CS /G /F /AHx ID FFFF> EI Q")
        try redact(doc, [ContentRect(left: 0, bottom: 1.2, right: 2, top: 3)])
        let c = try PageContent(document: reopened(doc), page: 0)
        #expect([UInt8](c.images[0].object?.streamData() ?? Data()) == [0x1F, 0x1F])
        let jpeg = try onePage("q 80 0 0 20 0 0 cm BI /W 8 /H 2 /BPC 8 /CS /G /F /DCT ID xx EI Q")
        #expect(try redact(jpeg, [ContentRect(left: 0, bottom: 1.2, right: 2, top: 3)]).1 == .needsPicture)
    }
    @Test func drawingsAreCutAtTheBox() throws {
        // A background, a small filled square inside the box, a line through it and a frame that crosses it.
        let doc = try onePage("0.9 g 0 0 612 792 re f 0 g 110 110 10 10 re f 2 w 0 150 m 400 150 l S 50 50 100 200 re f*")
        try redact(doc, [ContentRect(left: 100, bottom: 100, right: 200, top: 200)])
        let c = try PageContent(document: reopened(doc), page: 0)
        let box = ContentRect(left: 100.01, bottom: 100.01, right: 199.99, top: 199.99)
        #expect(c.paths[0].box.width == 612)
        for p in c.paths.dropFirst() { for s in ContentShapes.subpaths(p.elements) { #expect(!ContentShapes.touches(s, box, closing: p.isFilled)) } }
        #expect(c.paths.count == 3 && c.paths[1].box == ContentRect(left: 0, bottom: 150, right: 400, top: 150))
        let area = ContentShapes.subpaths(c.paths[2].elements).reduce(0) { $0 + ContentShapes.area($1.points) }
        #expect(abs(area - (100 * 200 - 50 * 100)) < 0.1)
    }
    @Test func otherPlacesThatQuoteTheText() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td (Invoice for Mary Jones 4471902) Tj ET") { d, page in
            page["/Annots"] = d.newArray()
            page["/Annots"]?.append(d.makeIndirect(try d.parse("<< /Subtype /Link /Rect [0 0 10 10] /A << /S /URI /URI (https://x.test/mary%20jones) >> >>")))
            page["/Annots"]?.append(d.makeIndirect(try d.parse("<< /Subtype /Link /Rect [0 0 10 10] /A << /S /URI /URI (https://x.test/other) >> >>")))
            page["/Annots"]?.append(d.makeIndirect(try d.parse("<< /Subtype /Text /Rect [80 695 100 715] /Contents (hm) >>")))
        }
        doc.setInfo("Title", "Invoice 4471902"); doc.setInfo("Subject", "Invoice")
        doc.root["/Outlines"] = doc.makeIndirect(try doc.parse("<< /First << /Title (Jones, Mary Jones) >> >>"))
        let removed = RemovedText(["Mary Jones 4471902"])
        #expect(DocumentRedaction.annotations(doc, page: 0, boxes: [ContentRect(left: 70, bottom: 698, right: 300, top: 712)]).counts.annotations == 1)
        let n = DocumentRedaction.document(doc, pages: [0], removed: removed)
        #expect(n.links == 1 && n.bookmarks == 1 && n.properties == 1)
        let out = try reopened(doc)
        #expect(out.page(0)["/Annots"]?.count == 1 && out.info("Title") == nil && out.info("Subject") == "Invoice")
        #expect(out.root["/Outlines"]?["/First"]?["/Title"]?.string == "Redacted")
        #expect(!removed.isQuoted(in: "Invoice for the year") && removed.isQuoted(in: "maryjones4471902@x.test"))
    }
}

/// A form with the usual kinds of fields.
func formSample(extra: String = "", rotate: Int = 0) throws -> QPDFDocument {
    let doc = try onePage("BT /F1 12 Tf 72 700 Td (Full name) Tj ET", rotate: rotate)
    let page = doc.page(0)
    func widget(_ s: String) throws -> PDFObject { doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Widget /F 4 \(s) >>")) }
    let group = doc.makeIndirect(try doc.parse("<< /T (address) >>"))
    let city = try widget("/FT /Tx /T (city) /TU (City) /Rect [100 600 300 620] /DA (/Helv 0 Tf 0 0 1 rg) /Q 1 /MK << /BC [0] /BG [1 1 0.9] >>")
    city["/Parent"] = group; group["/Kids"] = doc.newArray([city])
    let comb = try widget("/FT /Tx /T (code) /Rect [100 560 300 580] /Ff 16777216 /MaxLen 5 /DA (/Helv 12 Tf 0 g)")
    let notes = try widget("/FT /Tx /T (notes) /Rect [100 450 300 540] /Ff 4096 /DA (/Helv 0 Tf 0 g)")
    let agree = try widget("/FT /Btn /T (agree) /Rect [100 420 114 434] /MK << /BC [0] >>")
    let choice = doc.makeIndirect(try doc.parse("<< /FT /Btn /T (size) /Ff 49152 >>"))
    let small = try widget("/Rect [100 390 114 404] /AP << /N << /S << >> /Off << >> >> >> /AS /Off"), large = try widget("/Rect [130 390 144 404] /AP << /N << /L << >> /Off << >> >> >> /AS /L")
    choice["/V"] = doc.newName("L"); choice["/Kids"] = doc.newArray([small, large]); small["/Parent"] = choice; large["/Parent"] = choice
    let menu = try widget("/FT /Ch /T (country) /Ff 131072 /Opt [[(de) (Germany)] [(fr) (France)]] /V (fr) /Rect [100 360 300 380] /DA (/Helv 11 Tf 0 g)")
    let list = try widget("/FT /Ch /T (colors) /Ff 2097152 /Opt [(Red) (Green) (Blue)] /Rect [100 290 300 350] /DA (/Helv 11 Tf 0 g)")
    page["/Annots"] = doc.newArray([city, comb, notes, agree, small, large, menu, list])
    let form = try doc.parse("<< /DR << /Font << /Helv << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> >> /NeedAppearances true \(extra) >>")
    form["/Fields"] = doc.newArray([group, comb, notes, agree, choice, menu, list])
    doc.root["/AcroForm"] = form
    return doc
}
func setter(_ doc: QPDFDocument) -> TextSetter { TextSetter(doc) { _, _ in nil } }

@Suite struct PDFFormTests {
    @Test func reads() throws {
        let f = PDFForm(try formSample()).fields
        #expect(f.map(\.name) == ["address.city", "code", "notes", "agree", "size", "country", "colors"])
        #expect(f[0].title == "City" && f[4].kind == .radio(["S", "L"]) && f[4].value == "L" && f[4].widgets.count == 2)
        #expect(f[5].kind == .choice(["Germany", "France"]) && f[5].value == "France" && f[2].kind == .text(multiline: true) && f[3].value == "Off")
    }
    @Test func fillsAndDraws() throws {
        let doc = try formSample(extra: "/XFA (old)"), form = PDFForm(doc), s = setter(doc)
        #expect(form.hasXFA)
        try form.set("address.city", to: "Zürich", setter: s)
        #expect(try form.set("code", to: "1234567", setter: s) == "12345")
        try form.set("notes", to: "A long note that has to be broken into several lines because the box is narrow.\nSecond paragraph", setter: s)
        try form.set("agree", to: "On", setter: s)
        try form.set("size", to: "S", setter: s)
        try form.set("country", to: "Germany", setter: s)
        try form.set("colors", to: "Red\nBlue", setter: s)
        #expect(throws: PDFForm.Problem.notAnOption(field: "size", value: "XL")) { try form.set("size", to: "XL", setter: s) }
        try form.finish(setter: s)
        let out = try reopened(doc), again = PDFForm(out)
        #expect(again.fields.map(\.value) == ["Zürich", "12345", "A long note that has to be broken into several lines because the box is narrow.\nSecond paragraph", "On", "S", "Germany", "Red\nBlue"])
        #expect(!again.hasXFA && again.acroForm?["/NeedAppearances"] == nil)
        #expect(again.fields[5].object["/V"]?.string == "de")
        #expect(again.fields[4].widgets.map { $0.object["/AS"]?.name } == ["/S", "/Off"])
        #expect(again.fields[3].object["/AS"]?.name == again.fields[3].object["/V"]?.name && again.fields[3].object["/AS"]?.name == "/Yes")
        func drawing(_ i: Int) throws -> PageContent { try PageContent(document: out, form: try #require(again.fields[i].widgets[0].object["/AP"]?["/N"])) }
        let city = try drawing(0), line = try #require(city.lines().first)
        // Centered and as tall as the field allows.
        #expect(line.text == "Zürich" && abs(line.box.midX - 100) < 0.5 && line.size > 14 && line.size < 20 && city.shows[0].color == [0, 0, 1])
        let comb = try drawing(1).glyphs
        #expect(comb.count == 5 && abs(comb[2].box.midX - 100) < 0.01 && abs(comb[4].box.midX - 180) < 0.01)
        let notes = try drawing(2)
        #expect(notes.lines().count >= 3 && notes.glyphs.allSatisfy { $0.box.left > 0 && $0.box.right < 200 && $0.box.bottom > 0 })
        #expect(try drawing(6).paths.filter { $0.fill == [0.6, 0.75686, 0.8549] }.count == 2)
    }
    @Test func flattening() throws {
        for turn in [0, 90] {
            let doc = try formSample(rotate: turn), form = PDFForm(doc), s = setter(doc)
            try form.set("address.city", to: "Oslo", setter: s)
            let page = doc.page(0)
            page["/Annots"]?.append(doc.makeIndirect(try doc.parse("<< /Subtype /Link /Rect [0 0 10 10] >>")))
            page["/Annots"]?.append(doc.makeIndirect(try doc.parse("<< /Subtype /Square /F 2 /Rect [0 0 10 10] /C [1 0 0] >>")))
            page["/Annots"]?.append(doc.makeIndirect(try doc.parse("<< /Subtype /Square /F 4 /Rect [10 10 60 60] /C [1 0 0] >>")))
            let f = try Flattener(doc, setter: s)
            try f.flatten(page: 0); f.finish()
            let out = try reopened(doc), c = try PageContent(document: out, page: 0)
            #expect(out.root["/AcroForm"] == nil && out.page(0)["/Annots"]?.count == 1)
            #expect(c.lines().map(\.text).contains("Oslo") && c.lines().map(\.text).contains("France"))
            let city = try #require(c.lines().first { $0.text == "Oslo" })
            #expect(ContentRect(left: 100, bottom: 600, right: 300, top: 620).inset(-3).contains(city.box))
            #expect(f.annotationCount == 1 && c.paths.contains { $0.stroke == [1, 0, 0] && abs($0.box.left - 10.5) < 0.01 })
        }
    }
    @Test func createsFields() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td (Name) Tj ET"), s = setter(doc)
        let r = ContentRect(left: 100, bottom: 695, right: 300, top: 712)
        try PDFForm.add([.init(name: "Name", title: "Name", page: 0, rect: r), .init(name: "Name", title: "", page: 0, rect: r), .init(name: "Ok", title: "Ok", page: 0, rect: ContentRect(left: 10, bottom: 10, right: 20, top: 20), isCheckbox: true)], to: doc, setter: s)
        let out = try reopened(doc), form = PDFForm(out)
        #expect(form.fields.map(\.name) == ["Name", "Name 2", "Ok"] && form.fields[2].kind == .checkbox && form.fields[2].value == "Off")
        let s2 = setter(out)
        try form.set("Ok", to: "On", setter: s2); try form.set("Name", to: "Ada", setter: s2)
        #expect(PDFForm(try reopened(out)).fields.map(\.value) == ["Ada", "", "On"])
    }
}

@Suite struct AnnotationAndOutlineTests {
    @Test func annotationsHaveDrawings() throws {
        let doc = try onePage("BT /F1 12 Tf 72 700 Td (Name) Tj ET"), w = AnnotationWriter(doc, setter: setter(doc))
        let r = ContentRect(left: 72, bottom: 697, right: 110, top: 711)
        try w.add(.highlight([r]), page: 0, rect: r, color: [1, 1, 0], opacity: 0.5, id: "a")
        try w.add(.underline([r]), page: 0, rect: r, color: [1, 0, 0], opacity: 1, id: "b")
        try w.add(.ink([([.init(10, 10), .init(50, 40), .init(90, 10)], 3)]), page: 0, rect: r, color: [0, 0, 1], opacity: 1, id: "c")
        try w.add(.shape(.arrow, from: .init(200, 200), to: .init(300, 250), lineWidth: 2, filled: false), page: 0, rect: r, color: [0, 0, 0], opacity: 1, id: "d")
        try w.add(.note("Look here"), page: 0, rect: r, color: [1, 0.8, 0], opacity: 1, id: "e")
        try w.add(.text("Free\ntext", size: 14, style: .init()), page: 0, rect: ContentRect(left: 300, bottom: 300, right: 400, top: 340), color: [0, 0.5, 0], opacity: 1, angle: 90, id: "f")
        let out = try reopened(doc), list = try #require(out.page(0)["/Annots"]?.array)
        #expect(list.map { $0["/Subtype"]?.name } == ["/Highlight", "/Underline", "/Ink", "/Line", "/Text", "/FreeText"])
        #expect(list.allSatisfy { $0["/AP"]?["/N"]?.isStream == true })
        #expect(list[0]["/QuadPoints"]?.numbers == [72, 711, 110, 711, 72, 697, 110, 697])
        #expect(list[5]["/Contents"]?.string == "Free\ntext" && list[5]["/Rect"]?.numbers == [330, 270, 370, 370])
        let c = try PageContent(document: out, form: try #require(list[5]["/AP"]?["/N"]))
        #expect(c.lines().map(\.text) == ["Free", "text"])
    }
    @Test func outlinesRoundTrip() throws {
        let doc = try sample(pages: 4)
        let items: [Outlines.Item] = [.init(title: "Čapek 日本", page: 0, children: [.init(title: "Inner", page: 1), .init(title: "Next", page: 2)]), .init(title: "End", page: 3)]
        Outlines.write(items, to: doc)
        let out = try reopened(doc)
        #expect(Outlines.read(out) == items && out.root["/Outlines"]?["/Count"]?.int == 4)
        let first = try #require(out.root["/Outlines"]?["/First"])
        #expect(first["/Next"]?["/Prev"]?.objectID == first.objectID && first["/Count"]?.int == 2 && first["/Last"]?["/Title"]?.string == "Next")
        Outlines.write([], to: out)
        #expect(out.root["/Outlines"] == nil)
    }
    @Test func namedDestinations() throws {
        let doc = try sample(pages: 3)
        doc.root["/Names"] = try doc.parse("<< /Dests << /Kids [ << /Names [(b) << /D [1 /Fit] >>] >> ] >> >>")
        doc.root["/Dests"] = doc.newDictionary(["/old": doc.newArray([doc.page(2), doc.newName("Fit")])])
        doc.root["/Outlines"] = try doc.parse("<< /First << /Title (B) /A << /S /GoTo /D (b) >> /Next << /Title (Old) /Dest /old /Next << /Title (Web) /A << /S /URI /URI (http://a.b) >> >> >> >> >>")
        #expect(Outlines.read(doc).map(\.page) == [1, 2, nil])
    }
    @Test func penStrokesVaryAndTaper() {
        let p = (0..<20).map { ContentPoint(Double($0 * $0) / 2, 0) }
        let o = InkPath.outline(p, width: 4)
        func thick(_ x: Double) -> Double { 2 * (o.filter { abs($0.x - x) < 1.5 }.map { abs($0.y) }.max() ?? 0) }
        #expect(thick(40) > thick(150) && thick(0) < 3 && thick(40) < 5.3 && o.count > 100)
        #expect(InkPath.outline([ContentPoint(1, 1)], width: 4).count == 16)
    }
}

@Suite struct FieldFinderTests {
    func found(_ content: String, rotate: Int = 0) throws -> [FieldFinder.Found] {
        let doc = try onePage(content, rotate: rotate)
        return FieldFinder(try PageContent(document: doc, page: 0), geometry: doc.geometry(ofPage: 0)).find()
    }
    @Test func linesUnderscoresAndSquares() throws {
        let f = try found("""
            BT /F1 12 Tf 72 700 Td (Name:) Tj 0 -40 Td (Date: ____/____/____) Tj 20 -40 Td (I agree) Tj 80 0 Td (Underlined) Tj -100 -40 Td (Intro ............ 4) Tj ET
            1 w 110 698 m 300 698 l S 72 618 10 10 re S 170 618 m 235 618 l S 72 500 m 540 500 l S
            """)
        #expect(f.map(\.label) == ["Name", "Date", "I agree"] && f.map(\.kind) == [.text(multiline: false), .text(multiline: false), .checkbox])
        #expect(f[0].box.x0 == 110 && f[0].box.x1 == 300 && abs(f[0].box.y1 - 94) < 0.5 && f[0].box.height >= 14)
    }
    @Test func tables() throws {
        func grid(_ cells: [[String]]) -> String {
            var s = "1 w "
            for (r, row) in cells.enumerated() { for (c, t) in row.enumerated() { let x = 72 + c * 110, y = 600 - r * 22; s += "\(x) \(y) 110 22 re S BT /F1 10 Tf \(x + 4) \(y + 7) Td (\(t)) Tj ET " } }
            return s
        }
        #expect(try found(grid([["Street", "", "City", ""], ["Country", "", "Born", ""]])).map(\.label) == ["Street", "City", "Country", "Born"])
        #expect(try found(grid([["Item", "Price", "Count"], ["Pen", "2", "3"], ["Cup", "4", ""]])).isEmpty)
        let row = (0..<6).map { "\(200 + $0 * 16) 300 16 18 re S" }.joined(separator: " ")
        let f = try found("BT /F1 12 Tf 140 304 Td (Code) Tj ET " + row)
        #expect(f.count == 1 && f.first?.kind == .letters(6) && f.first?.label == "Code")
    }
    @Test func turnedPages() throws {
        // The same line and label on a page shown turned by 90 degrees.
        let f = try found("BT /F1 12 Tf 0 1 -1 0 100 72 Tm (Name:) Tj ET 1 w 102 110 m 102 300 l S", rotate: 90)
        #expect(f.map(\.label) == ["Name"] && abs((f.first?.box.width ?? 0) - 190) < 0.5)
    }
    @Test func scans() {
        // 200 by 100 points at 144 dpi: a box to tick and a slightly tilted line.
        let w = 400, h = 200
        var p = [UInt8](repeating: 245, count: w * h)
        for i in 40...60 { for t in 0..<2 { p[(40 + t) * w + i] = 20; p[(60 + t) * w + i] = 20; p[i * w + 40 + t] = 20; p[i * w + 60 + t] = 20 } }
        for x in 100..<380 { let y = 150 + x / 100; p[y * w + x] = 30; p[(y + 1) * w + x] = 30 }
        let f = FieldFinder(pixels: p, columns: w, rows: h, width: 200, height: 100, texts: [.init("Yes", .init(34, 19, 50, 31)), .init("Name", .init(20, 64, 46, 76))]).find()
        #expect(f.map(\.kind) == [.checkbox, .text(multiline: false)] && f.map(\.label) == ["Yes", "Name"])
    }
}

@Suite struct SignatureSlotTests {
    @Test func appendsWithoutTouchingTheOriginal() throws {
        for streams in [QPDFWriteOptions.ObjectStreams.disable, .generate] {
            var options = QPDFWriteOptions(); options.objectStreams = streams
            var file = try formSample().write(options)
            for round in 1...2 {
                let before = file
                var slot = try SignatureSlot(original: file, document: QPDFDocument(data: file), name: "Zoë", reason: "", date: Date(timeIntervalSince1970: 0), room: 100)
                #expect(slot.signedBytes.count == slot.file.count - 202)
                try slot.insert(DER30(20))
                file = slot.file
                #expect(file.prefix(before.count) == before)
                let doc = try QPDFDocument(data: file)
                #expect(doc.takeWarnings().isEmpty && doc.pageCount == 1 && PDFForm(doc).fields.count == 7 + round)
                let all = StoredSignature.all(in: doc, file: file)
                #expect(all.count == round && all.allSatisfy(\.isWellFormed) && all.last?.end == file.count && all.last?.field == "Signature\(round)")
                #expect(all.last?.contents == DER30(20) && all.last?.name == "Zoë" && all.last?.date == Date(timeIntervalSince1970: 0) && all.first?.end ?? 0 <= file.count)
                #expect(all.last?.signedBytes(of: file) == slot.signedBytes)
                #expect(throws: SignatureSlot.Problem.tooLarge) { try slot.insert(Data(count: 101)) }
            }
        }
    }
    @Test func fingerprintsTellWhetherAPageLooksTheSame() throws {
        let file = try formSample().write()
        let first = try QPDFDocument(data: file), number = first.fingerprint(ofPage: 0)
        var slot = try SignatureSlot(original: file, document: QPDFDocument(data: file), name: "", reason: "", room: 100)
        try slot.insert(DER30(20))
        // Signing and rewriting change numbers and structure, but not the page.
        #expect(try QPDFDocument(data: slot.file).fingerprint(ofPage: 0) == number)
        #expect(try QPDFDocument(data: first.write()).fingerprint(ofPage: 0) == number)
        let drawn = try QPDFDocument(data: file)
        drawn.appendContent(Data("0 0 10 10 re f".utf8), toPage: drawn.page(0))
        #expect(try QPDFDocument(data: drawn.write()).fingerprint(ofPage: 0) != number)
        let noted = try QPDFDocument(data: file)
        noted.page(0)["/Annots"]?.append(try noted.parse("<< /Type /Annot /Subtype /Square /Rect [0 0 9 9] >>"))
        #expect(noted.fingerprint(ofPage: 0) != number)
        let turned = try QPDFDocument(data: file)
        turned.page(0)["/Rotate"] = turned.newInt(90)
        #expect(turned.fingerprint(ofPage: 0) != number)
    }
    /// A sequence of `n` bytes with a long form length, as real signatures have.
    func DER30(_ n: Int) -> Data { Data([0x30, 0x82, 0, UInt8(n)]) + Data(repeating: 7, count: n) }
    @Test func refusesWhatItCannotDo() throws {
        var plain = QPDFWriteOptions(); plain.objectStreams = .disable
        let file = try sample(pages: 1).write(plain).dropLast(24)
        #expect(throws: SignatureSlot.Problem.cantAppend) { try SignatureSlot(original: Data(file), document: QPDFDocument(data: Data(file)), name: "", reason: "", room: 10) }
        var options = QPDFWriteOptions(); options.encryption = .aes256(user: "", owner: "o", permissions: PDFPermissions())
        let locked = try sample(pages: 1).write(options)
        #expect(throws: SignatureSlot.Problem.encrypted) { try SignatureSlot(original: locked, document: QPDFDocument(data: locked), name: "", reason: "", room: 10) }
    }
}

@Suite struct PictureFitTests {
    @Test func putsAPictureAloneOnAPage() throws {
        let d = try sample(pages: 1)
        let mask = d.newStream(Data([255])), image = d.newStream(Data([10, 20, 30, 40, 50, 60]))
        for (k, v) in ["/Width": d.newInt(2), "/Height": d.newInt(1), "/BitsPerComponent": d.newInt(8), "/ColorSpace": d.newName("DeviceRGB"), "/Subtype": d.newName("Image"), "/SMask": mask] { image[k] = v }
        let out = try QPDFDocument(data: ImageRedaction.page(of: image, width: 2, height: 1))
        let c = try PageContent(document: out, page: 0)
        #expect(out.pageCount == 1 && c.images.count == 1 && c.images[0].box == ContentRect(left: 0, bottom: 0, right: 2, top: 1))
        #expect(c.images[0].object?.streamData() == Data([10, 20, 30, 40, 50, 60]) && c.images[0].object?["/SMask"] == nil && image["/SMask"] != nil)
    }
    @Test func looksUprightHoweverTheOldPictureWasStored() {
        for (stored, turn) in [(PDFMatrix(200, 0, 0, 100, 50, 60), 0), (PDFMatrix(200, 0, 0, -100, 50, 160), 0), (PDFMatrix(0, 200, -100, 0, 300, 60), 90), (PDFMatrix(0, 200, 100, 0, 300, 60), 0), (PDFMatrix(-200, 0, 0, -100, 250, 160), 180)] {
            let g = PageGeometry(x: 0, y: 0, width: 400, height: 500, rotation: turn)
            let shown = stored.then(g.toDisplay), m = PictureFit.upright(shown).then(shown)
            #expect(m.a > 0 && m.d > 0 && abs(m.b) < 1e-9 && abs(m.c) < 1e-9)
            #expect(ContentRect(left: 0, bottom: 0, right: 1, top: 1).mapped(m) == ContentRect(left: 0, bottom: 0, right: 1, top: 1).mapped(shown))
            let f = PictureFit.inside(width: m.scaleX, height: m.scaleY, picture: 1).then(m)
            #expect(abs(f.scaleX - f.scaleY) < 1e-9 && abs(f.scaleX - 100) < 1e-9)
        }
    }
}

