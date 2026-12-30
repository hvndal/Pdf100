import CoreGraphics
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

@Suite struct RedactTests {
    private func box(_ file: InputFile, _ text: String, page: Int = 0) throws -> PageMark.Rect {
        let doc = try PDFSource.structure(file), content = try PageContent(document: doc, page: page, paths: false)
        var index = PageTextIndex()
        index.add(content)
        let found = try #require(SensitiveText(kinds: [], words: [text]).matches(in: index.text).first)
        return doc.geometry(ofPage: page).rect(try #require(index.boxes(found.range).first))
    }
    private func save(_ doc: QPDFDocument) throws -> InputFile {
        let url = try Fixture.folder().appendingPathComponent("Made.pdf")
        try doc.write().write(to: url)
        return InputFile(url: url)
    }
    private func darkness(_ url: URL, _ r: PageMark.Rect, page: Int = 0) throws -> Double {
        let p = try #require(PDFDocument(url: url)?.page(at: page))
        let image = try PageImage.render(p, dpi: 72, gray: true)
        let part = try #require(image.cropping(to: r.cgRect.insetBy(dx: 2, dy: 2).integral))
        let c = try #require(PageImage.bitmap(width: part.width, height: part.height, gray: true))
        c.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        let b = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        var sum = 0
        for y in 0..<part.height { for x in 0..<part.width { sum += Int(b[y * c.bytesPerRow + x]) } }
        return 1 - Double(sum) / Double(255 * part.width * part.height)
    }
    /// True if the words are nowhere in the file, in any stream or string.
    private func isGone(_ words: String, _ url: URL) throws -> Bool {
        let doc = try QPDFDocument(url: url)
        for p in 0..<doc.pageCount {
            let c = try PageContent(document: doc, page: p, paths: false)
            if c.glyphs.compactMap(\.text).joined().replacingOccurrences(of: " ", with: "").contains(words.replacingOccurrences(of: " ", with: "")) { return false }
        }
        return try !Fixture.texts(url).contains { $0.contains(words) }
    }

    @Test func knowsWhereEachWordStands() {
        var index = PageTextIndex()
        func word(_ t: String, _ x: Double, _ y: Double) -> (text: String, box: ContentRect) { (text: t, box: ContentRect(left: x, bottom: y, right: x + 40, top: y + 10)) }
        index.add([[word("Call", 0, 100), word("Ana", 50, 100)], [word("Lópe", 0, 80), word("now", 50, 80)]])
        #expect(index.text == "Call Ana\nLópe now\n")
        // Across a line break, each line gets a box of its own.
        let hit = SensitiveText(kinds: [], words: ["ana lope"]).matches(in: index.text)
        #expect(hit.map(\.text) == ["Ana\nLópe"] || hit.map(\.text) == ["Ana Lópe"])
        #expect(hit.first.map { index.boxes($0.range) } == [word("", 50, 100).box, word("", 0, 80).box])
    }
    @Test func removesTextUnderTheBoxAndNothingElse() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(texts: ["Account of Maria Lopez here\nNext line stays", "Maria Lopez on page two"]))
        doc.setInfo("Subject", "Letter to Maria Lopez")
        Outlines.write([Outlines.Item(title: "Maria Lopez", page: 0)], to: doc)
        let file = try save(doc)
        let r = try box(file, "Maria Lopez")
        let result = try await Fixture.run("redact", [file], payload: .marks([PageMark(page: 0, rect: r, kind: .redact)]))
        let texts = try Fixture.texts(result.files[0])
        #expect(texts[0].contains("Account of") && texts[0].contains("here") && texts[0].contains("Next line stays") && !texts[0].contains("Maria") && !texts[0].contains("Lopez"))
        #expect(texts[1].contains("Maria Lopez"))
        #expect(try darkness(result.files[0], r) > 0.98)
        let out = try QPDFDocument(url: result.files[0])
        #expect(out.info("Subject") == nil && Outlines.read(out).first?.title == "Redacted")
        #expect(result.notes.contains { $0.contains("1 chapter title") })
    }
    @Test func blackensPicturesOnTurnedPages() async throws {
        let canvas = try PDFCanvas()
        let jpeg = try ImageCodec.encode(Fixture.image(), as: .jpg)
        let picture = try #require(EditSupport.picture(jpeg))
        canvas.page(CGSize(width: 400, height: 500)) { c in c.draw(picture, in: CGRect(x: 0, y: 200, width: 400, height: 300)) }
        let doc = try QPDFDocument(data: canvas.finish())
        doc.page(0)["/Rotate"] = doc.newInt(270)
        let file = try save(doc)
        let r = PageMark.Rect(x: 120, y: 150, width: 60, height: 80)
        #expect(try darkness(file.url, r) < 0.95)
        let result = try await Fixture.run("redact", [file], payload: .marks([PageMark(page: 0, rect: r, kind: .redact)]))
        #expect(try darkness(result.files[0], r) > 0.98)
        // The pixels themselves are black, not only covered.
        let out = try QPDFDocument(url: result.files[0])
        let content = try PageContent(document: out, page: 0)
        let image = try #require(content.images.first), object = try #require(image.object)
        let width = try #require(object["/Width"]?.int), height = try #require(object["/Height"]?.int)
        let alone = try PDFSource.document(ImageRedaction.page(of: object, width: width, height: height))
        let bitmap = try PageImage.render(try #require(alone.page(at: 0)), dpi: 72, gray: true)
        let region = try #require(PixelRegion(box: out.geometry(ofPage: 0).box(r), matrix: image.matrix, width: width, height: height))
        let c = try #require(PageImage.bitmap(width: width, height: height, gray: true))
        c.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        let b = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        let y = (region.rows.lowerBound + region.rows.upperBound) / 2, columns = try #require(region.columns(row: y))
        #expect(columns.dropFirst(3).dropLast(3).allSatisfy { b[y * c.bytesPerRow + $0] < 40 })
        #expect(result.notes.isEmpty)
    }
    @Test func clearsFieldsAndNotesUnderTheBox() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(pages: 1)), setter = EditSupport.setter(doc)
        let field = ContentRect(left: 100, bottom: 400, right: 300, top: 420)
        try PDFForm.add([PDFForm.NewField(name: "Phone", title: "Phone", page: 0, rect: field)], to: doc, setter: setter)
        let form = PDFForm(doc)
        try form.set("Phone", to: "555 0199", setter: setter)
        try form.finish(setter: setter)
        let file = try save(doc)
        let r = doc.geometry(ofPage: 0).rect(field)
        let result = try await Fixture.run("redact", [file], payload: .marks([PageMark(page: 0, rect: r, kind: .redact)]))
        let out = try QPDFDocument(url: result.files[0])
        #expect(!PDFForm(out).fields.contains { $0.value.contains("0199") } && out.page(0)["/Annots"] == nil)
        #expect(try Fixture.texts(result.files[0])[0].contains("Page 1"))
    }
    @Test func tellsAboutFilesHangingOnNotes() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(texts: ["Account of Maria Lopez here"]))
        doc.page(0)["/Annots"] = doc.newArray([doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /FileAttachment /Rect [10 10 20 20] /FS << /F (list.txt) >> >>"))])
        let file = try save(doc)
        let result = try await Fixture.run("redact", [file], payload: .marks([PageMark(page: 0, rect: try box(file, "Maria Lopez"), kind: .redact)]))
        #expect(result.notes.contains { $0.contains("attached") })
    }
    @Test func otherPagesDontKeepTheOriginalPicture() async throws {
        let canvas = try PDFCanvas(), picture = try #require(EditSupport.picture(try ImageCodec.encode(Fixture.image(), as: .jpg)))
        canvas.page(CGSize(width: 400, height: 500)) { c in c.draw(picture, in: CGRect(x: 0, y: 200, width: 400, height: 300)) }
        canvas.page(CGSize(width: 400, height: 500)) { c in c.fill(CGRect(x: 0, y: 0, width: 9, height: 9)) }
        let doc = try QPDFDocument(data: canvas.finish()), drawn = try #require(try PageContent(document: doc, page: 0).images.first?.object?.streamData(.raw))
        doc.page(1)["/Resources"] = doc.page(0).inherited("/Resources")
        let result = try await Fixture.run("redact", [try save(doc)], payload: .marks([PageMark(page: 0, rect: PageMark.Rect(x: 120, y: 50, width: 60, height: 80), kind: .redact)]))
        let out = try QPDFDocument(url: result.files[0])
        #expect(out.page(1)["/Resources"]?["/XObject"]?.keys.isEmpty ?? true)
        #expect(try PageContent(document: out, page: 0).images.allSatisfy { $0.object?.streamData(.raw) != drawn })
    }
    @Test func needsAtLeastOneBox() async throws {
        await #expect(throws: ToolError.self) { try await Fixture.run("redact", [try Fixture.pdf()]) }
    }

    @Test func findsAndRemovesPrivateDetails() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(texts: ["Mail jane@example.com or call +49 30 901820\nCard 4111 1111 1111 1111\nSSN 536-90-4399, born 5 May 1980\nWritten by José Muñoz and kept", "Nothing private"]))
        doc.setInfo("Author", "jane@example.com")
        let file = try save(doc)
        let r = try await Fixture.run("auto-redact", [file], ["words": .strings(["jose munoz"])])
        let url = try #require(r.files.first), text = try Fixture.texts(url)[0]
        for gone in ["jane", "901820", "4111", "536-90", "Muñoz"] { #expect(!text.contains(gone), "\(gone)") }
        // Dates are off unless asked for.
        #expect(text.contains("5 May 1980") && text.contains("and kept"))
        #expect(try isGone("jane@example.com", url) && QPDFDocument(url: url).info("Author") == nil)
        let rows = try #require(r.report.first).rows
        #expect(rows.first { $0.label == "Card and account numbers" }?.value == "1" && rows.first { $0.label == "Phone numbers" }?.value == "1" && rows.first { $0.label == "Chosen words" }?.value == "1")
    }
    /// The system's writer can store "山田" and "日" as radicals, which look the same and must not be missed.
    @Test func removesNamesHoweverTheirCharactersAreStored() async throws {
        let file = try Fixture.pdf(texts: ["Name 山田\n2024年3月5日\nStays"])
        let r = try await Fixture.run("auto-redact", [file], ["words": .strings(["山田"]), "dates": .bool(true)])
        let url = try #require(r.files.first), text = try Fixture.words(url)[0], raw = Fixture.scalars(try Fixture.texts(url)[0])
        for gone in ["山", "田", "2024", "月"] { #expect(!text.contains(gone), "\(gone) in \(text), stored as \(raw)") }
        #expect(text.contains("Name") && text.contains("Stays"))
    }
    @Test func findsDetailsThatNoPageShows() async throws {
        let doc = try PDFSource.structure(try Fixture.pdf(texts: ["Nothing private here"]))
        doc.root["/Metadata"] = doc.newStream(Data("<x:xmpmeta><rdf:RDF><rdf:Description><dc:creator><rdf:Seq><rdf:li>jane@example.com</rdf:li></rdf:Seq></dc:creator></rdf:Description></rdf:RDF></x:xmpmeta>".utf8))
        let r = try await Fixture.run("auto-redact", [try save(doc)])
        let out = try QPDFDocument(url: try #require(r.files.first))
        #expect(out.root["/Metadata"] == nil && r.message.contains("1 "))
    }
    @Test func saysSoWhenNothingIsFound() async throws {
        let r = try await Fixture.run("auto-redact", [try Fixture.pdf(texts: ["Nothing private here"])])
        #expect(r.files.isEmpty && r.message.contains("Nothing"))
        let off: [String: OptionValue] = ["emails": .bool(false), "phones": .bool(false), "cards": .bool(false), "ids": .bool(false)]
        await #expect(throws: ToolError.self) { try await Fixture.run("auto-redact", [try Fixture.pdf()], off) }
    }
    @Test(.needsVision) func readsScans() async throws {
        let page = try #require(PDFDocument(url: try Fixture.pdf(texts: ["Please write to\njane@example.com\nabout the garden"]).url)?.page(at: 0))
        let scan = try PageImage.render(page, dpi: 150)
        let canvas = try PDFCanvas()
        canvas.page(CGSize(width: 612, height: 792)) { c in c.draw(scan, in: CGRect(x: 0, y: 0, width: 612, height: 792)) }
        let url = try Fixture.folder().appendingPathComponent("Scan.pdf")
        try canvas.finish().write(to: url)
        let r = try await Fixture.run("auto-redact", [InputFile(url: url)])
        let out = try #require(r.files.first)
        // The address stood on the second line of 18 point text.
        #expect(try darkness(out, PageMark.Rect(x: 80, y: 104, width: 120, height: 10)) > 0.9)
        #expect(try darkness(out, PageMark.Rect(x: 60, y: 60, width: 300, height: 36)) < 0.4)
        #expect(r.notes.contains { $0.contains("pictures") })
    }
}

@Suite struct SensitiveTextTests {
    private func found(_ text: String, _ kind: SensitiveText.Kind) -> [String] { SensitiveText(kinds: [kind]).matches(in: text).map(\.text) }

    @Test func emails() {
        #expect(found("Write to anna.müller+shop@mail.example.co.uk, or bob@x.org.", .email) == ["anna.müller+shop@mail.example.co.uk", "bob@x.org"])
        #expect(found("Ask jane@mail.\nexample.com today", .email) == ["jane@mail.\nexample.com"])
        #expect(found("a @ b, 5@3, @handle and name@localhost", .email).isEmpty)
    }
    @Test func cardsAndAccounts() {
        #expect(found("Card 4111 1111 1111 1111 12/27, Amex 3782-822463-10005.", .card) == ["4111 1111 1111 1111", "3782-822463-10005"])
        #expect(found("4111 1111\n1111 1111", .card).count == 1)
        #expect(found("Order 4111 1111 1111 1112 and 1234567890123456", .card).isEmpty)
        #expect(found("IBAN DE89 3704 0044 0532 0130 00 BIC COBADEFF", .card) == ["DE89 3704 0044 0532 0130 00"])
        #expect(found("Pay GB82WEST12345698765432 now, not GB83WEST12345698765432", .card) == ["GB82WEST12345698765432"])
        #expect(found("Account number: 12345678\nSort code 12-34-56", .card) == ["12345678", "12-34-56"])
    }
    @Test func idNumbers() {
        #expect(found("SSN 536-90-4399, not 000-12-3456 or 666-12-3456", .id) == ["536-90-4399"])
        #expect(found("NI: AB 12 34 56 C", .id) == ["AB 12 34 56 C"])
        #expect(found("DNI 12345678Z, wrong 12345678A.", .id) == ["12345678Z"])
        #expect(found("Passport No: C01X00T47 issued in Bonn", .id) == ["C01X00T47"])
        #expect(found("Aadhaar 2341 2341 2346", .id) == ["2341 2341 2346"])
        #expect(found("P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nThe rest", .id).count == 1)
        #expect(found("The pass is open. Room 1234 has a license plate.", .id).isEmpty)
    }
    @Test func dates() {
        #expect(found("Born 03/14/1985, signed 14.03.2024 and 2024-03-14.", .date) == ["03/14/1985", "14.03.2024", "2024-03-14"])
        #expect(found("On March 3rd, 2021 and 3 de marzo de 2021, or 12. März 2020.", .date) == ["March 3rd, 2021", "3 de marzo de 2021", "12. März 2020"])
        #expect(found("Version 1.2.3, page 12/40, 99/99/2020, ratio 3-4-5 and may be", .date).isEmpty)
    }
    /// U+2F47 for "日" and the like. The positions have to be those in the original text.
    @Test func radicalsCountAsOrdinaryCharacters() {
        let text = "\u{1F600} \u{2F2D}\u{2F65}太郎 2024年3\u{2F49}5\u{2F47}生"
        let m = SensitiveText(kinds: [.date], words: ["山田"]).matches(in: text)
        #expect(m.map(\.text) == ["山田", "2024年3月5日"] && m.map(\.range) == [2..<4, 7..<16], "\(m)")
        #expect(SensitiveText(kinds: [], words: ["\u{2F2D}\u{2F65}"]).matches(in: "山田太郎").count == 1)
        // Japanese fonts draw 黒 and 戸 with the shapes of these radicals, though they stand for 黑 and 戶.
        #expect(SensitiveText(kinds: [], words: ["黒田", "神戸"]).matches(in: "\u{2FCA}\u{2F65}、神\u{2F3E}市").map(\.range) == [0..<2, 3..<5])
        // A line can end inside a name. A space there makes it two words.
        #expect(SensitiveText(kinds: [], words: ["山田"]).matches(in: "氏名 山\n田太郎 山 田").map(\.range) == [3..<6])
        #expect(SensitiveText(kinds: [], words: ["山田 太郎"]).matches(in: "氏名 山田\n太郎").map(\.range) == [3..<8])
    }
    @Test func phones() {
        #expect(found("Call +49 (0)30 901820 or (415) 555-2671 or 020 7946 0958.", .phone) == ["+49 (0)30 901820", "(415) 555-2671", "020 7946 0958"])
        #expect(found("Tel: 555 0199", .phone) == ["555 0199"])
        #expect(found("On 14.03.2024 we paid 1,234,567.89 for 4111 1111 1111 1111", .phone).isEmpty)
    }
    @Test func wordsIgnoreCaseAccentsAndLineBreaks() {
        let s = SensitiveText(kinds: [], words: ["José Muñoz", "confidential", " "])
        #expect(s.matches(in: "JOSE\nMUNOZ wrote a confi-\ndential note. Confidentially, Jose\u{301}  Muñoz agreed.").map(\.text) == ["JOSE\nMUNOZ", "confi-\ndential", "Jose\u{301}  Muñoz"])
        #expect(SensitiveText(kinds: [], words: ["东京"]).matches(in: "我住在东京都").count == 1)
        #expect(SensitiveText(kinds: [], words: ["Straße"]).matches(in: "HAUPT STRASSE 5").map(\.text) == ["STRASSE"])
    }
    @Test func overlapsCountOnce() {
        let all = SensitiveText(kinds: Set(SensitiveText.Kind.allCases), words: ["Bob"])
        let m = all.matches(in: "bob@example.com called 415-555-2671 on 2024-01-02")
        #expect(m.map(\.kind) == [.word, .phone, .date] && m[0].text == "bob@example.com")
    }
}
