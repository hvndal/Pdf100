import Foundation
import Testing
@testable import FormatKit

private typealias R = RichDocument.Run

@Suite struct WriterTests {
    private static let nasty = "Tom & Jerry <b> \"q\" *y* _x_ [z] {brace} \\ ñ 日本 👋🏽"
    private static let document = RichDocument(title: "Ünïcode & <Title>", author: "Zoë", language: "de", blocks: [
        .heading(level: 1, [R("Chapter one")]),
        .paragraph([R("Plain "), R("bold", bold: true), R(" "), R("italic", italic: true), R(" "), R("under", underline: true), R(" "), R("red", size: 20, color: "#CC0000"), R(" "), R("a link", link: "https://example.com/a?b=1&c=2")], .justify),
        .paragraph([R(nasty)], .center),
        .listItem([R("First")], ordered: true, level: 0), .listItem([R("Nested")], ordered: false, level: 1), .listItem([R("Second")], ordered: true, level: 0), .paragraph([R("Between")], .left), .listItem([R("Again")], ordered: true, level: 0),
        .table([[[R("Name")], [R("Amount")]], [[R("A|B")], [R("12.50")]], [[R("short")]]], header: true),
        .pageBreak, .heading(level: 2, [R("Pictures")]), .image(id: "a", width: 300, height: 150), .paragraph([R("End")], .right),
    ], images: ["a": Sample.png(30, 15)])

    @Test func docxHasRealStylesListsTablesAndPictures() throws {
        let zip = try ZipReader(DocxWriter.write(Self.document)), x = try XNode.parse(zip.data("word/document.xml"))
        let styles = x.findAll("pStyle").compactMap { $0["val"] }
        #expect(styles.contains("Heading1") && styles.contains("Heading2"))
        let numbers = x.findAll("numPr")
        #expect(numbers.count == 4 && numbers[1].first("ilvl")?["val"] == "1")
        // The list after the text starts again, so it is another one.
        #expect(numbers[0].first("numId")?["val"] == numbers[2].first("numId")?["val"] && numbers[0].first("numId")?["val"] != numbers[3].first("numId")?["val"])
        #expect(x.find("tblHeader") != nil && x.findAll("tr").count == 3 && x.findAll("tr").allSatisfy { $0.all("tc").count == 2 })
        let extent = try #require(x.find("extent"))
        #expect(extent["cx"] == "3810000" && extent["cy"] == "1905000")
        let links = try XNode.parse(zip.data("word/_rels/document.xml.rels"))
        #expect(links.elements.contains { $0["Target"] == "https://example.com/a?b=1&c=2" && $0["TargetMode"] == "External" })
        let core = try XNode.parse(zip.data("docProps/core.xml"))
        #expect(core.find("title")?.string == "Ünïcode & <Title>" && core.find("creator")?.string == "Zoë")
        #expect(zip.contains("word/numbering.xml") && zip.contains("[Content_Types].xml"))
    }

    /// What one half writes, the other half reads.
    @Test func everythingComesBack() throws {
        let doc = Self.document
        let pages = [try WordReader.read(DocxWriter.write(doc), name: "a.docx"), try RTFReader.read(RTFWriter.write(doc), name: "a.rtf"), try EpubReader.read(EpubWriter.write(doc), name: "a.epub"), try MarkdownReader.read(MarkdownWriter.write(doc), name: "a.md")]
        for (n, page) in pages.enumerated() {
            let text = Sample.text(page), html = Sample.body(page)
            for word in ["Chapter one", "bold", Self.nasty, "First", "Nested", "Second", "Between", "Again", "A|B", "12.50", "Pictures", "End"] { #expect(text.contains(word), "\(word) is missing in \(n)") }
            #expect(html.contains("https://example.com/a?b=1&amp;c=2") && html.contains("<table"), "\(n)")
            #expect(page.resources.values.contains(Sample.png(30, 15)), "picture in \(n)")
            #expect(n == 3 || page.title == doc.title, "title of \(n): \(page.title)")
        }
        #expect(Sample.body(pages[1]).contains("#cc0000") && Sample.body(pages[0]).lowercased().contains("#cc0000"))
        #expect(Sample.body(pages[3]).contains("<strong>bold</strong>") && Sample.body(pages[3]).contains("<ol"))
    }

    @Test func rightToLeftTextIsMarked() throws {
        let doc = RichDocument(title: "חוזה", language: "he", blocks: [
            .heading(level: 1, [R("חוזה שכירות")]), .paragraph([R("המחיר הוא $1,200 ב-Windows 11.", bold: true)], .right),
            .listItem([R("סעיף ראשון")], ordered: true, level: 0), .table([[[R("פריט")], [R("מחיר")]], [[R("שולחן")], [R("450.00")]]], header: true), .paragraph([R("In English")], .left),
        ])
        let x = try XNode.parse(ZipReader(DocxWriter.write(doc)).data("word/document.xml"))
        let paragraphs = x.findAll("p")
        #expect(paragraphs.first { $0.find("t")?.string == "חוזה שכירות" }?.find("bidi") != nil && paragraphs.first { $0.find("t")?.string == "In English" }?.find("bidi") == nil)
        #expect(x.find("bidiVisual") != nil && x.findAll("jc").isEmpty)
        // Word draws the words of a run in one direction only, so Latin ones have their own.
        let runs = x.findAll("r").filter { $0.find("b") != nil && $0.find("rtl") == nil }.compactMap { $0.find("t")?.string }
        #expect(runs == ["Windows 11"])

        let html = String(decoding: try HTMLWriter.write(doc), as: UTF8.self)
        #expect(html.contains("<html lang=\"he\" dir=\"rtl\">") && html.contains("<p dir=\"rtl\">") && html.contains("<ol dir=\"rtl\">") && html.contains("<table dir=\"rtl\">") && html.contains("<p dir=\"ltr\">In English</p>"))
        let rtf = String(decoding: try RTFWriter.write(doc), as: UTF8.self)
        #expect(rtf.contains("\\rtlpar\\qr") && rtf.contains("\\rtlrow") && rtf.contains("\\rtlch"))
        let slide = SlideContent(width: 600, height: 400, boxes: [.init(x: 10, y: 10, width: 200, height: 20, paragraphs: [[R("שלום עולם")], [R("Hello")]])])
        let s = try XNode.parse(ZipReader(PptxWriter.write([slide], title: "x")).data("ppt/slides/slide1.xml"))
        #expect(s.findAll("pPr").map { $0["rtl"] } == ["1"])

        // All of it is still there when it is read again.
        for page in [try WordReader.read(DocxWriter.write(doc), name: "a.docx"), try RTFReader.read(RTFWriter.write(doc), name: "a.rtf"), try EpubReader.read(EpubWriter.write(doc), name: "a.epub")] {
            let text = Entities.plain(page.html)
            for word in ["חוזה שכירות", "$1,200", "Windows 11", "סעיף ראשון", "שולחן", "450.00"] { #expect(text.contains(word)) }
        }
        // Text from left to right is written as before.
        #expect(try !String(decoding: ZipReader(DocxWriter.write(Self.document)).data("word/document.xml"), as: UTF8.self).contains("bidi"))
        #expect(!String(decoding: try HTMLWriter.write(Self.document), as: UTF8.self).contains("dir="))
    }

    @Test func rtfLabelsMatchTheirLevel() throws {
        let doc = RichDocument(blocks: (0..<3).flatMap { l in [RichDocument.Block.listItem([R("x")], ordered: true, level: l), .listItem([R("y")], ordered: true, level: l)] })
        let text = try Sample.text(RTFReader.read(RTFWriter.write(doc), name: "a.rtf"))
        for label in ["1.x", "2.y", "a.x", "b.y", "i.x", "ii.y"] { #expect(text.contains(label), "\(label) in \(text)") }
    }

    @Test func epubIsWellFormed() throws {
        let data = try EpubWriter.write(Self.document), zip = try ZipReader(data)
        #expect(zip.paths.first == "mimetype" && data[8] == 0)
        #expect(try zip.data("mimetype") == Data("application/epub+zip".utf8))
        for p in zip.paths where p.hasSuffix(".xhtml") || p.hasSuffix(".opf") || p.hasSuffix(".ncx") || p.hasSuffix(".xml") { _ = try XNode.parse(zip.data(p)) }
        let opf = try XNode.parse(zip.data(try #require(zip.paths.first { $0.hasSuffix(".opf") })))
        // One chapter for each of the two headings.
        #expect(opf.first("spine")?.all("itemref").count == 2)
        #expect(opf.first("manifest")?.all("item").contains { $0["properties"] == "nav" } == true && opf.find("language")?.string == "de")
        #expect(zip.paths.contains { $0.hasSuffix(".ncx") })
    }

    @Test func pptxHasPictureAndEditableText() throws {
        let slides = [SlideContent(width: 612, height: 459, background: Sample.png(20, 15), boxes: [.init(x: 40, y: 60, width: 300, height: 30, paragraphs: [[R("Title & more", bold: true, size: 24, color: "#112233", font: "Georgia")]])]), SlideContent(width: 612, height: 459, boxes: [.init(x: 0, y: 0, width: 100, height: 20, paragraphs: [[R("Two", link: "https://example.com")]])])]
        let data = try PptxWriter.write(slides, title: "Deck"), zip = try ZipReader(data)
        let size = try #require(try XNode.parse(zip.data("ppt/presentation.xml")).find("sldSz"))
        #expect(size["cx"] == String(612 * 12700) && size["cy"] == String(459 * 12700))
        let one = try XNode.parse(zip.data("ppt/slides/slide1.xml"))
        let box = try #require(one.findAll("sp").first { $0.find("t")?.string == "Title & more" })
        #expect(box.find("off")?["x"] == String(40 * 12700) && box.find("rPr")?["sz"] == "2400" && box.find("rPr")?["b"] == "1")
        #expect(zip.paths.contains { $0.hasPrefix("ppt/media/") })
        let page = try SlidesReader.read(data, name: "a.pptx")
        #expect(page.pageSize?.width == 612 && page.pageSize?.height == 459 && Sample.text(page).contains("Title & more") && Sample.text(page).contains("Two") && page.resources.count == 1)
    }

    @Test func pptxCanBeWrittenPieceByPiece() throws {
        let slides = (1...3).map { SlideContent(width: 100, height: 100 + Double($0), background: Sample.png(4 * $0, 4)) }
        var parts: [(name: String, data: Data)] = [], asked: [Int] = []
        try PptxWriter.write(slides, title: "Deck", picture: { asked.append($0); return slides[$0].background }, add: { parts.append(($0, $1)) })
        let whole = try ZipReader(PptxWriter.write(slides, title: "Deck"))
        #expect(asked == [0, 1, 2] && parts.map(\.name) == whole.paths && parts.first?.name == "[Content_Types].xml")
        // The second picture isn't asked for before the first slide is handed over.
        let media = parts.map(\.name).filter { $0.hasPrefix("ppt/media/") || $0.hasPrefix("ppt/slides/slide") }
        #expect(media == (1...3).flatMap { ["ppt/media/image\($0).png", "ppt/slides/slide\($0).xml"] })
        for p in parts where p.name != "docProps/core.xml" { #expect(try whole.data(p.name) == p.data, "\(p.name)") }
    }

    @Test func csvIsQuotedAndHarmless() throws {
        let d = CSVWriter.write([["a,b", "=1+1", "-5", "@cmd", "say \"hi\"", "l1\nl2"], ["é", "+3.5%", "\t=1"]])
        #expect(d.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        let s = String(decoding: d.dropFirst(3), as: UTF8.self)
        #expect(s.hasPrefix("\"a,b\",'=1+1,-5,'@cmd,\"say \"\"hi\"\"\",\"l1\nl2\"\r\n"))
        #expect(s.contains("é,+3.5%,") && !s.contains(",\t="))
    }

    @Test func htmlAndTextAreEscaped() throws {
        let html = String(decoding: try HTMLWriter.write(Self.document), as: UTF8.self)
        #expect(html.contains("Tom &amp; Jerry &lt;b&gt;") && html.contains("<h1") && html.contains("lang=\"de\"") && html.contains("data:image/png;base64,") && html.contains("<th"))
        let text = String(decoding: try TextWriter.write(Self.document), as: UTF8.self)
        #expect(text.contains(Self.nasty) && text.contains("1. First") && text.contains("2. Second") && !text.contains("<table"))
    }

    @Test func emptyDocumentsWork() throws {
        let empty = RichDocument()
        for d in [try DocxWriter.write(empty), try EpubWriter.write(empty), try PptxWriter.write([SlideContent(width: 100, height: 100)], title: "")] { #expect(try !ZipReader(d).paths.isEmpty) }
        _ = try RTFReader.read(RTFWriter.write(empty), name: "a.rtf")
        // A picture that doesn't exist is left out and nothing else.
        let missing = RichDocument(blocks: [.image(id: "x", width: 10, height: 10), .paragraph([R("ok")], .left)])
        #expect(try Sample.text(WordReader.read(DocxWriter.write(missing), name: "a.docx")).contains("ok"))
    }
}
