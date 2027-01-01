import Foundation
import Testing
@testable import FormatKit

private let w = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\""
private let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
private func links(_ list: [(String, String, String)]) -> String { "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + list.map { "<Relationship Id=\"\($0.0)\" Type=\"\(office)\($0.1)\" Target=\"\($0.2)\"\($0.2.hasPrefix("http") ? " TargetMode=\"External\"" : "")/>" }.joined() + "</Relationships>" }

@Suite struct OfficeReaderTests {
    // MARK: Word

    private func word(_ body: String, settings: String = "<w:sectPr/>", margins: [String: String] = [:]) throws -> HTMLBundle { try WordReader.read(wordFile(body, settings: settings, margins: margins), name: "Test.docx") }
    /// `margins` are headers and footers by the name they have in `settings`.
    private func wordFile(_ body: String, settings: String = "<w:sectPr/>", margins: [String: String] = [:]) throws -> Data {
        let styles = """
        <w:styles \(w)><w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val="22"/></w:rPr></w:rPrDefault></w:docDefaults>
        <w:style w:type="paragraph" w:styleId="Base"><w:name w:val="Base"/><w:rPr><w:color w:val="00AA00"/><w:i/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Base"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="40"/></w:rPr></w:style></w:styles>
        """
        let numbering = "<w:numbering \(w)><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:start w:val=\"3\"/><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%1)\"/></w:lvl><w:lvl w:ilvl=\"1\"><w:start w:val=\"1\"/><w:numFmt w:val=\"lowerRoman\"/><w:lvlText w:val=\"%1.%2\"/></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"
        return try Sample.zip([
            ("_rels/.rels", links([("a", "officeDocument", "word/document.xml")])),
            ("word/_rels/document.xml.rels", links([("s", "styles", "styles.xml"), ("n", "numbering", "numbering.xml"), ("f", "footnotes", "footnotes.xml"), ("i", "image", "media/x.png"), ("l", "hyperlink", "https://example.com/?a=1&amp;b=2"), ("bad", "hyperlink", "http:javascript")] + margins.keys.map { ($0, "header", "\($0).xml") })),
            ("word/styles.xml", styles), ("word/numbering.xml", numbering),
            ("word/footnotes.xml", "<w:footnotes \(w)><w:footnote w:id=\"2\"><w:p><w:r><w:t>The note</w:t></w:r></w:p></w:footnote></w:footnotes>"),
            ("word/document.xml", "<w:document \(w)><w:body>\(body)\(settings)</w:body></w:document>"),
        ] + margins.map { ("word/\($0.key).xml", "<w:hdr \(w)>\($0.value)</w:hdr>") }, ["word/media/x.png": Sample.png(20, 10)])
    }

    @Test func damagedPartsAreMentioned() throws {
        let file = try wordFile("<w:p><w:r><w:t>Text</w:t></w:r><w:r><w:footnoteReference w:id=\"2\"/></w:r></w:p>")
        #expect(try WordReader.read(file, name: "a.docx").notes.isEmpty)
        let page = try WordReader.read(Sample.damage(file, "word/footnotes.xml"), name: "a.docx")
        #expect(Sample.text(page).contains("Text") && !Sample.text(page).contains("The note") && page.notes.count == 1)
    }

    @Test func wordStylesInherit() throws {
        let html = try Sample.body(word("<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Title</w:t></w:r></w:p><w:p><w:pPr><w:jc w:val=\"center\"/></w:pPr><w:r><w:t xml:space=\"preserve\">a &lt; </w:t></w:r><w:r><w:rPr><w:b/><w:u w:val=\"single\"/></w:rPr><w:t>b</w:t></w:r></w:p>"))
        let heading = try #require(html.range(of: "<h1.*</h1>", options: .regularExpression).map { html[$0].lowercased() })
        // Color and slant come from the style below, weight and size from its own.
        #expect(heading.contains("title") && heading.contains("20pt") && heading.contains("#00aa00") && heading.contains("italic"))
        #expect(html.contains("text-align:center") && html.contains("a &lt; ") && html.contains("underline"))
    }

    @Test func wordNumbersListsLikeWord() throws {
        func item(_ level: Int, _ t: String) -> String { "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr><w:r><w:t>\(t)</w:t></w:r></w:p>" }
        let text = try Sample.text(word(item(0, "one") + item(1, "sub") + item(1, "sub2") + item(0, "two")))
        for n in ["3)", "3.i", "3.ii", "4)"] { #expect(text.contains(n), "\(n) in \(text)") }
    }

    @Test func wordTablesPicturesLinksAndNotes() throws {
        let table = "<w:tbl><w:tblGrid><w:gridCol w:w=\"1000\"/><w:gridCol w:w=\"1000\"/><w:gridCol w:w=\"1000\"/></w:tblGrid><w:tr><w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>wide</w:t></w:r></w:p></w:tc><w:tc><w:tcPr><w:vMerge w:val=\"restart\"/></w:tcPr><w:p><w:r><w:t>tall</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc></w:tr></w:tbl>"
        let picture = "<w:p><w:r><w:drawing><wp:inline><wp:extent cx=\"1270000\" cy=\"635000\"/><a:graphic><a:graphicData><pic:pic><pic:blipFill><a:blip r:embed=\"i\"/></pic:blipFill><pic:spPr/></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
        let page = try word(table + picture + "<w:p><w:hyperlink r:id=\"l\"><w:r><w:t>site</w:t></w:r></w:hyperlink><w:r><w:footnoteReference w:id=\"2\"/></w:r></w:p>"), html = Sample.body(page)
        #expect(html.contains("colspan=\"2\"") && html.contains("rowspan=\"2\""))
        #expect(html.contains("width:100pt") && page.resources.count == 1)
        #expect(html.contains("href=\"https://example.com/?a=1&amp;b=2\""))
        #expect(try #require(html.range(of: "The note")).lowerBound > #require(html.range(of: "site")).lowerBound)
    }

    @Test func wordHidesDeletedTextAndShowsInserted() throws {
        let text = try Sample.text(word("<w:p><w:del><w:r><w:delText>gone</w:delText></w:r></w:del><w:ins><w:r><w:t>new</w:t></w:r></w:ins><w:r><w:rPr><w:vanish/></w:rPr><w:t>secret</w:t></w:r><w:r><w:br w:type=\"page\"/></w:r></w:p>"))
        #expect(text.contains("new") && !text.contains("gone") && !text.contains("secret"))
    }

    @Test func headerAndFooterAreShownOnce() throws {
        func field(_ code: String) -> String { "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> \(code) </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>7</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r>" }
        let header = "<w:p><w:r><w:t>Law Office Weber</w:t></w:r></w:p>", footer = "<w:p><w:r><w:t>IBAN DE12</w:t><w:tab/><w:t xml:space=\"preserve\">Page </w:t></w:r>\(field("PAGE"))<w:r><w:t xml:space=\"preserve\"> of </w:t></w:r>\(field("NUMPAGES"))</w:p>"
        let settings = "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"top\"/><w:footerReference w:type=\"default\" r:id=\"end\"/></w:sectPr>"
        let page = try word("<w:p><w:r><w:t>Invoice 77</w:t></w:r></w:p>", settings: settings, margins: ["top": header, "end": footer])
        let text = Sample.text(page)
        let start = try #require(text.range(of: "Law Office Weber")), middle = try #require(text.range(of: "Invoice 77")), end = try #require(text.range(of: "IBAN DE12"))
        #expect(start.lowerBound < middle.lowerBound && middle.lowerBound < end.lowerBound && !text.contains("Page") && !text.contains("7 of"))
        #expect(page.notes == ["The header and footer are shown once, at the start and at the end. Page numbers were left out."])
        #expect(try word("<w:p><w:r><w:t>a</w:t></w:r></w:p>").notes.isEmpty)
        let mark = "<w:p><w:r><w:pict><v:shape xmlns:v=\"urn:schemas-microsoft-com:vml\" style=\"position:absolute;width:400pt;height:100pt;z-index:-5\"><v:textpath string=\"DRAFT\"/></v:shape></w:pict></w:r></w:p>"
        #expect(try word("<w:p><w:r><w:t>a</w:t></w:r></w:p>", settings: settings, margins: ["top": mark, "end": "<w:p/>"]).notes == ["The watermark was left out."])

        let master = "<office:master-styles><style:master-page style:name=\"Standard\" style:page-layout-name=\"L\"><style:header><text:p>Law Office Weber</text:p></style:header><style:footer><text:p>Page <text:page-number>1</text:page-number></text:p></style:footer></style:master-page></office:master-styles>"
        let odt = try open("text", styles: "", body: "<office:text><text:p>Invoice 77</text:p></office:text>", extra: master)
        #expect(Sample.text(odt).contains("Law Office Weber") && !odt.html.contains("Page") && odt.notes == ["The header is shown once, at the start. Page numbers were left out."])

        let rtf = try RTFReader.read(Data("{\\rtf1\\sectd{\\header\\pard Law Office Weber\\par}{\\footer\\pard IBAN DE12 - Page \\chpgn  of {\\field{\\*\\fldinst NUMPAGES}{\\fldrslt 7}}\\par}\\pard Invoice 77\\par\\sect\\sectd{\\header\\pard Law Office Weber\\par}\\pard Next\\par}".utf8), name: "a.rtf")
        let words = Sample.text(rtf).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(words.hasPrefix("Law Office Weber") && words.contains("IBAN DE12") && !words.contains("Page") && !words.contains("- "), "\(words)")
        #expect(rtf.html.components(separatedBy: "break-before:page").count == 2 && rtf.notes == page.notes)
    }
    @Test func pageNumbersLeaveOtherWordsAlone() {
        var m = PageMargins()
        let n = String(PageMargins.number)
        #expect(m.clean("<b>Page</b> \(n) of \(n)").isEmpty && m.clean("第\(n)页，共\(n)页").isEmpty && m.clean("- \(n) -").isEmpty)
        #expect(m.clean("ACME Corp. | Page \(n)") == "ACME Corp." && m.clean("Bank of Norway \(n)") == "Bank of Norway" && m.clean("\(n) – Invoice 77") == "Invoice 77")
        #expect(m.clean("Page") == "Page" && m.notes == ["Page numbers were left out."])
    }

    @Test func linesDrawnWithTabsStay() throws {
        // A signature line: a left tab stop with a line as its leader
        let line = try word("<w:p><w:pPr><w:tabs><w:tab w:val=\"left\" w:leader=\"underscore\" w:pos=\"4320\"/></w:tabs></w:pPr><w:r><w:t>Signed:</w:t><w:tab/><w:t>Date</w:t></w:r></w:p>").html
        #expect(line.contains("min-width:216pt\"><span style=\"flex:0 1 auto\">Signed:</span><span style=\"flex:1 1 auto;border-bottom:.75pt solid currentColor;\"></span></span>Date"))
        // Underlined tabs, with and without a stop
        for stop in ["", "<w:tabs><w:tab w:val=\"left\" w:pos=\"4320\"/></w:tabs>"] {
            let html = try word("<w:p><w:pPr>\(stop)</w:pPr><w:r><w:t>Name:</w:t></w:r><w:r><w:rPr><w:u w:val=\"single\"/></w:rPr><w:tab/></w:r></w:p>").html
            #expect(html.contains("border-bottom:.75pt solid #000000"), "\(stop)")
        }
        #expect(try !word("<w:p><w:pPr><w:tabs><w:tab w:val=\"left\" w:pos=\"4320\"/></w:tabs></w:pPr><w:r><w:t>a</w:t><w:tab/><w:t>b</w:t></w:r></w:p>").html.contains("border-bottom"))
        let odt = try open("text", styles: "<style:style style:name=\"P1\" style:family=\"paragraph\"><style:paragraph-properties><style:tab-stops><style:tab-stop style:position=\"3in\" style:leader-style=\"solid\" style:leader-text=\"_\"/></style:tab-stops></style:paragraph-properties></style:style><style:style style:name=\"T1\" style:family=\"text\"><style:text-properties style:text-underline-style=\"solid\"/></style:style>", body: "<office:text><text:p text:style-name=\"P1\">Signed:<text:tab/></text:p><text:p>Name:<text:span text:style-name=\"T1\"><text:tab/></text:span></text:p></office:text>").html
        #expect(odt.components(separatedBy: "border-bottom:.75pt solid").count == 3)
        let rtf = try RTFReader.read(Data("{\\rtf1 \\pard\\tlul\\tx4320 Signed:\\tab\\par\\pard Name:{\\ul\\tab}\\par}".utf8), name: "a.rtf").html
        #expect(rtf.components(separatedBy: "border-bottom:.75pt solid").count == 3)
    }

    // MARK: Excel

    private func workbook(_ sheets: [(name: String, state: String, xml: String)], strings: [String] = [], styles: String = "", names: String = "") throws -> Data {
        let s = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        var parts = [("_rels/.rels", links([("a", "officeDocument", "xl/workbook.xml")])),
                     ("xl/workbook.xml", "<workbook \(s)><sheets>" + sheets.enumerated().map { "<sheet name=\"\($0.element.name)\" sheetId=\"\($0.offset + 1)\" r:id=\"s\($0.offset)\"\($0.element.state.isEmpty ? "" : " state=\"\($0.element.state)\"")/>" }.joined() + "</sheets><definedNames>\(names)</definedNames></workbook>"),
                     ("xl/_rels/workbook.xml.rels", links(sheets.indices.map { ("s\($0)", "worksheet", "worksheets/\($0).xml") } + [("t", "sharedStrings", "sharedStrings.xml"), ("y", "styles", "styles.xml")])),
                     ("xl/sharedStrings.xml", "<sst \(s)>" + strings.map { "<si>\($0)</si>" }.joined() + "</sst>"), ("xl/styles.xml", "<styleSheet \(s)>\(styles)</styleSheet>")]
        for (n, x) in sheets.enumerated() { parts.append(("xl/worksheets/\(n).xml", "<worksheet \(s)>\(x.xml)</worksheet>")) }
        return try Sample.zip(parts)
    }

    @Test func excelShowsValuesAsExcelDoes() throws {
        let styles = "<numFmts><numFmt numFmtId=\"200\" formatCode=\"#,##0.00;[Red]-#,##0.00\"/><numFmt numFmtId=\"201\" formatCode=\"yyyy\\-mm\\-dd\"/></numFmts><fonts><font/><font><b/></font></fonts><fills><fill/><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFFFF00\"/></patternFill></fill></fills><borders><border/></borders><cellXfs><xf numFmtId=\"0\"/><xf numFmtId=\"200\"/><xf numFmtId=\"201\"/><xf numFmtId=\"10\"/><xf fontId=\"1\" fillId=\"1\"/></cellXfs>"
        let cells = "<cols><col min=\"1\" max=\"1\" width=\"30\" customWidth=\"1\"/></cols><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\" s=\"4\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\" s=\"1\"><v>-1234.5</v></c><c r=\"B2\" s=\"2\"><v>45292</v></c><c r=\"C2\" s=\"3\"><v>0.256</v></c><c r=\"D2\" t=\"b\"><v>1</v></c><c r=\"E2\" t=\"e\"><v>#DIV/0!</v></c><c r=\"F2\" t=\"str\"><f>A1</f><v>calc</v></c><c r=\"G2\" t=\"inlineStr\"><is><t>inline</t></is></c></row><row r=\"3\" hidden=\"1\"><c r=\"A3\"><v>999</v></c></row></sheetData><mergeCells><mergeCell ref=\"B1:C1\"/></mergeCells>"
        let page = try SheetReader.read(workbook([("First &amp; best", "", cells), ("Hidden", "hidden", "<sheetData><row r=\"1\"><c r=\"A1\"><v>7777</v></c></row></sheetData>"), ("Two", "", "<sheetData><row r=\"1\"><c r=\"A1\"><v>42</v></c></row></sheetData>")], strings: ["<t>Head</t>", "<r><t>Rich </t></r><r><rPr><b/></rPr><t>text</t></r>"], styles: styles), name: "a.xlsx")
        let html = Sample.body(page), text = Sample.text(page)
        // The computer that runs the tests decides on the separators.
        let here = NumberFormat.Region.current
        for t in ["Head", "Rich text", "-1\(here.group)234\(here.decimal)50", "2024-01-01", "25\(here.decimal)60%", "TRUE", "#DIV/0!", "calc", "inline", "42"] { #expect(text.contains(t), "\(t)") }
        #expect(!text.contains("999") && !text.contains("7777") && !text.contains("Hidden"))
        #expect(html.contains("colspan=\"2\"") && html.components(separatedBy: "<h2").count == 3 && html.contains("First &amp; best"))
        #expect(page.html.lowercased().contains("#ffff00") && page.html.contains("break-before:page"))
    }

    @Test func damagedWorkbooksAreRefused() throws {
        let row = "<sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\"><v>5</v></c></row></sheetData>"
        let file = try workbook([("One", "", row), ("Two", "", row)], strings: ["<t>Hello</t>"])
        #expect(try SheetReader.read(file, name: "a.xlsx").notes.isEmpty)
        // A sheet without its words would look complete.
        for part in ["xl/sharedStrings.xml", "xl/worksheets/1.xml"] { #expect(Sample.reason { _ = try SheetReader.read(Sample.damage(file, part), name: "a.xlsx") } == .damaged, "\(part)") }
    }

    @Test func impossibleNumbersDontCrash() throws {
        for v in ["nan", "inf", "-inf", "1e308", "-1e308", "1e19"] {
            let cells = "<sheetFormatPr defaultColWidth=\"\(v)\" baseColWidth=\"\(v)\" defaultRowHeight=\"\(v)\"/><sheetViews><sheetView><pane state=\"frozen\" ySplit=\"\(v)\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"1\" width=\"\(v)\"/></cols><sheetData><row r=\"1\" ht=\"\(v)\"><c r=\"A1\" t=\"d\"><v>\(v)-1-1</v></c><c r=\"B1\" t=\"d\"><v>2024-01-\(v)</v></c><c r=\"C1\" s=\"1\"><v>\(v)</v></c><c r=\"D1\"><v>7</v></c></row></sheetData>"
            // Whether it can be shown at all doesn't matter here.
            _ = try? SheetReader.read(workbook([("A", "", cells)], styles: "<cellXfs><xf numFmtId=\"0\"/><xf numFmtId=\"14\"/></cellXfs>"), name: "a.xlsx")
            #expect(XNode("a", [], [("w", v)]).double("w") == nil, "\(v)")
            // A pie in a frame of an absurd size, with colors that can't be.
            let huge = Double(v) ?? 0
            #expect(RGBA(r: huge, g: .nan, b: 1).hex.count == 7 && RGBA(r: huge, g: .nan, b: 1, a: 0.5).css.hasPrefix("rgba("))
            #expect(try open("presentation", styles: "", body: "<office:presentation><draw:page><draw:custom-shape svg:width=\"5cm\" svg:height=\"5cm\"><text:p>Seen</text:p><draw:enhanced-geometry svg:viewBox=\"0 0 100 100\" draw:enhanced-path=\"U 50 50 40 40 0 \(v) N\"/></draw:custom-shape></draw:page></office:presentation>").html.contains("Seen"), "\(v)")
        }
        #expect(Workbook.serial("2024-01-01", uses1904: false) == 45292)
    }

    @Test func numberFormats() {
        for (value, format, want) in [(1234.5, "#,##0.00", "1,234.50"), (0.5, "# ?/?", "1/2"), (-3, "0;(0)", "(3)"), (45292.75, "d/m/yyyy h:mm AM/PM", "1/1/2024 6:00 PM"), (1.5, "[h]:mm", "36:00"), (12345, "0.00E+00", "1.23E+04"), (0.1, "0%", "10%"), (5, "\"No. \"0", "No. 5"), (1e6, "0.0,,\"M\"", "1.0M")] {
            #expect(NumberFormat.text(value, format, region: .init(Locale(identifier: "en_US"))).trimmingCharacters(in: .whitespaces) == want, "\(value) as \(format)")
        }
    }

    @Test func datesFollowTheRegion() {
        typealias Region = NumberFormat.Region
        let us = Region(Locale(identifier: "en_US")), germany = Region(Locale(identifier: "de_DE")), britain = Region(Locale(identifier: "en_GB"))
        // 3 April 2026
        for (region, date, time, long) in [(us, "4/3/2026", "4/3/2026 6:00", "Friday, April 3, 2026"), (germany, "03.04.2026", "03.04.2026 6:00", "Freitag, 3. April 2026"), (britain, "03/04/2026", "03/04/2026 6:00", "Friday, 3 April 2026")] {
            let codes = NumberFormat.builtIn(region)
            #expect(NumberFormat.text(46115, codes[14] ?? "", region: region) == date)
            #expect(NumberFormat.text(46115.25, codes[22] ?? "", region: region) == time)
            // Systems differ in whether a comma follows the weekday.
            #expect(NumberFormat.text(46115, "[$-F800]dddd\\,\\ mmmm\\ dd\\,\\ yyyy", region: region).filter { $0 != "," } == long.filter { $0 != "," })
        }
        // The format's own language wins over the one of the device.
        #expect(NumberFormat.text(46084, "[$-407]d. mmmm yyyy;@", region: us) == "3. März 2026")
        #expect(NumberFormat.text(46084, "[$-de-DE]dddd", region: us) == "Dienstag" && NumberFormat.text(46084, "[$-409]mmmm", region: germany) == "March")
        #expect(NumberFormat.text(46084, "mmmm", region: germany) == "März")
    }

    @Test func separatorsFollowTheRegion() {
        let germany = NumberFormat.Region(Locale(identifier: "de_DE"))
        for (value, format, want) in [(1234567.5, "#,##0.00\\ [$€-407]", "1.234.567,50 €"), (0.5, "General", "0,5"), (-0.256, "0.0%", "-25,6%"), (12345, "0.00E+00", "1,23E+04"), (0.0001, "mm:ss.0", "00:08,6")] {
            #expect(NumberFormat.text(value, format, region: germany) == want, "\(format)")
        }
    }

    @Test func formulasWithoutResultsAreShown() throws {
        let cells = "<sheetData><row r=\"1\"><c r=\"A1\"><v>5</v></c><c r=\"B1\"><f>SUM(A1:A1)</f><v></v></c><c r=\"C1\"><f>A1*2</f></c><c r=\"D1\" t=\"str\"><f>IF(A1=5,\"\",1)</f><v></v></c></row></sheetData>"
        let page = try SheetReader.read(workbook([("A", "", cells)]), name: "a.xlsx"), text = Sample.text(page)
        #expect(text.contains("5|=SUM(A1:A1)|=A1*2|") && page.notes.count == 1 && page.notes.first?.contains("formulas") == true)
        // A formula can also have an empty text as its result.
        #expect(!text.contains("IF("))
        #expect(try SheetReader.read(workbook([("A", "", "<sheetData><row r=\"1\"><c r=\"B1\"><f>1+1</f><v>2</v></c></row></sheetData>")]), name: "a.xlsx").notes.isEmpty)
    }

    @Test func onlyThePrintAreaIsShown() throws {
        func cell(_ r: String, _ t: String) -> String { "<c r=\"\(r)\" t=\"inlineStr\"><is><t>\(t)</t></is></c>" }
        let cells = "<sheetData><row r=\"1\">\(cell("A1", "Head"))\(cell("F1", "secret"))</row><row r=\"2\">\(cell("A2", "above"))</row><row r=\"4\">\(cell("B4", "in"))\(cell("C4", "side"))</row><row r=\"6\">\(cell("B6", "second"))</row><row r=\"9\">\(cell("B9", "below"))</row></sheetData><mergeCells><mergeCell ref=\"C4:F4\"/></mergeCells>"
        func page(_ area: String, titles: String = "") throws -> (text: String, notes: [String], html: String) {
            let names = "<definedName name=\"_xlnm.Print_Area\" localSheetId=\"0\">\(area)</definedName>" + (titles.isEmpty ? "" : "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"0\">\(titles)</definedName>")
            let p = try SheetReader.read(workbook([("A, b", "", cells)], names: names), name: "a.xlsx")
            return (Sample.text(p), p.notes, Sample.body(p))
        }
        let one = try page("'A, b'!$B$4:$C$5")
        #expect(one.text.contains("in|side|") && !["Head", "secret", "above", "second", "below"].contains { one.text.contains($0) } && one.notes == ["Cells outside the print area were left out."])
        #expect(!one.html.contains("colspan"))
        // Two areas are two pages, and rows that repeat come along.
        let two = try page("'A, b'!$B$4:$C$5,'A, b'!$A$6:$C$6", titles: "'A, b'!$1:$1")
        #expect(two.text.contains("in|") && two.text.contains("second") && !two.text.contains("above") && !two.text.contains("secret") && two.html.components(separatedBy: "<table").count == 3)
        #expect(try page("'A, b'!$A:$C").text.contains("below") && page("'A, b'!$1:$9").notes.isEmpty)
        // What can't be read is not ignored silently.
        let broken = try page("OFFSET(A1,0,0,2,2)")
        #expect(broken.text.contains("secret") && broken.notes.first?.contains("whole sheet") == true)
    }

    @Test func simpleRulesColorCells() throws {
        func cell(_ r: String, _ t: String) -> String { "<c r=\"\(r)\" t=\"inlineStr\"><is><t>\(t)</t></is></c>" }
        func page(_ rule: String) throws -> HTMLBundle {
            let cells = "<sheetData><row r=\"1\">\(cell("A1", "one"))\(cell("B1", "late"))<c r=\"C1\"><v>5</v></c></row><row r=\"2\">\(cell("A2", "two"))\(cell("B2", "ok"))<c r=\"C2\"><v>9</v></c></row></sheetData><conditionalFormatting sqref=\"A1:A2\">\(rule)</conditionalFormatting>"
            return try SheetReader.read(workbook([("A", "", cells)], styles: "<cellXfs><xf/></cellXfs><dxfs><dxf><fill><patternFill><bgColor rgb=\"FFFF0000\"/></patternFill></fill></dxf></dxfs>"), name: "a.xlsx")
        }
        func colored(_ p: HTMLBundle) -> [String] {
            guard let k = p.html.range(of: "td\\.s\\d+\\{[^}]*#ff0000", options: .regularExpression).map({ p.html[$0].dropFirst(3).prefix { $0 != "{" } }) else { return [] }
            return ["one", "two"].filter { p.html.contains("class=\"\(k)\">\($0)<") }
        }
        for (formula, want) in [("$B1=\"Late\"", ["one"]), ("B1&lt;&gt;\"late\"", ["two"]), ("$C1&gt;5", ["two"]), ("$C$1&gt;=5", ["one", "two"]), ("C1&lt;C2", ["one"]), ("D1=\"\"", ["one", "two"]), ("D1=0", ["one", "two"])] {
            let p = try page("<cfRule type=\"expression\" dxfId=\"0\" priority=\"1\"><formula>\(formula)</formula></cfRule>")
            #expect(colored(p) == want && p.notes.isEmpty, "\(formula)")
        }
        #expect(try colored(page("<cfRule type=\"cellIs\" operator=\"equal\" dxfId=\"0\" priority=\"1\"><formula>\"TWO\"</formula></cfRule>")) == ["two"])
        for rule in ["<cfRule type=\"expression\" dxfId=\"0\" priority=\"1\"><formula>AND(B1=\"late\",C1&gt;1)</formula></cfRule>", "<cfRule type=\"iconSet\" priority=\"1\"><iconSet/></cfRule>"] {
            #expect(try page(rule).notes.first?.contains("left out") == true)
        }
    }

    @Test func csvFindsItsSeparator() throws {
        func text(_ s: String) throws -> String { try Sample.text(SheetReader.read(Data(s.utf8), name: "a.csv")) }
        #expect(try text("a;b;c\n1,5;\"x;y\";\"q\"\"q\"\n").contains("1,5|x;y|q\"q|"))
        #expect(try text("a\tb\n1\t<b>\n").contains("1|<b>|"))
        #expect(try text("name,note\nx,\"two\nlines\"\n").contains("twolines") && Sample.body(SheetReader.read(Data("a,\"two\nlines\"".utf8), name: "a.csv")).contains("two<br>lines"))
    }

    @Test func csvWithOneLongRow() throws {
        let long = String(repeating: "x,", count: 3000) + "x\n", short = String(repeating: "a,b\n", count: 2000)
        #expect(Sample.reason { _ = try SheetReader.read(Data((long + short).utf8), name: "a.csv") } == .tooLarge)
        // Empty cells at the end of a row don't count, however many there are.
        let empty = String(repeating: "a,b\n", count: 200_000) + "c" + String(repeating: ",", count: 400_000) + "\n"
        #expect(try CSVPage.parse(empty).last == ["c", ""])
        #expect(try CSVPage.parse("a,,\nb,c,\n") == [["a", ""], ["b", "c"]] && CSVPage.parse("a\n\n") == [["a"]])
    }

    // MARK: PowerPoint

    @Test func missingSlidesAreNamed() throws {
        let p = "xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        func slide(_ t: String) -> String { "<p:sld \(p)><p:cSld><p:spTree><p:sp><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2540000\" cy=\"635000\"/></a:xfrm></p:spPr><p:txBody><a:p><a:r><a:t>\(t)</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>" }
        let file = try Sample.zip([
            ("_rels/.rels", links([("a", "officeDocument", "ppt/presentation.xml")])),
            ("ppt/presentation.xml", "<p:presentation \(p)><p:sldIdLst><p:sldId id=\"256\" r:id=\"one\"/><p:sldId id=\"257\" r:id=\"two\"/></p:sldIdLst></p:presentation>"),
            ("ppt/_rels/presentation.xml.rels", links([("one", "slide", "slides/slide1.xml"), ("two", "slide", "slides/slide2.xml")])),
            ("ppt/slides/slide1.xml", slide("First")), ("ppt/slides/slide2.xml", slide("Second")),
        ])
        #expect(try SlidesReader.read(file, name: "a.pptx").notes.isEmpty)
        let page = try SlidesReader.read(Sample.damage(file, "ppt/slides/slide1.xml"), name: "a.pptx")
        #expect(page.html.contains("Second") && !page.html.contains("First") && page.notes == ["Slide 1 couldn't be read and is missing."])
    }

    @Test func slidesTakePlacesColorsAndSizesFromTheLayout() throws {
        let p = "xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        func tree(_ s: String) -> String { "<p:cSld><p:spTree>\(s)</p:spTree></p:cSld>" }
        let place = "<p:nvSpPr><p:cNvPr id=\"2\" name=\"T\"/><p:cNvSpPr/><p:nvPr><p:ph type=\"title\"/></p:nvPr></p:nvSpPr>"
        let theme = "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:themeElements><a:clrScheme><a:dk1><a:srgbClr val=\"000000\"/></a:dk1><a:lt1><a:srgbClr val=\"FFFFFF\"/></a:lt1><a:accent1><a:srgbClr val=\"12AB34\"/></a:accent1></a:clrScheme><a:fontScheme><a:majorFont><a:latin typeface=\"Georgia\"/></a:majorFont></a:fontScheme></a:themeElements></a:theme>"
        let slide = "<p:sp>\(place)<p:spPr/><p:txBody><a:bodyPr/><a:p><a:r><a:t>Hello slide</a:t></a:r></a:p></p:txBody></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Box\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1270000\" cy=\"1270000\"/></a:xfrm><a:prstGeom prst=\"ellipse\"/><a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill></p:spPr></p:sp>"
        let page = try SlidesReader.read(Sample.zip([
            ("_rels/.rels", links([("a", "officeDocument", "ppt/presentation.xml")])),
            ("ppt/presentation.xml", "<p:presentation \(p)><p:sldIdLst><p:sldId id=\"256\" r:id=\"one\"/><p:sldId id=\"257\" r:id=\"two\"/></p:sldIdLst><p:sldSz cx=\"9144000\" cy=\"5143500\"/></p:presentation>"),
            ("ppt/_rels/presentation.xml.rels", links([("one", "slide", "slides/slide1.xml"), ("two", "slide", "slides/slide2.xml")])),
            ("ppt/slides/slide1.xml", "<p:sld \(p)>\(tree(slide))</p:sld>"), ("ppt/slides/slide2.xml", "<p:sld \(p) show=\"0\">\(tree("<p:sp><p:spPr/><p:txBody><a:p><a:r><a:t>Hidden one</a:t></a:r></a:p></p:txBody></p:sp>"))</p:sld>"),
            ("ppt/slides/_rels/slide1.xml.rels", links([("l", "slideLayout", "../slideLayouts/l.xml")])),
            ("ppt/slideLayouts/l.xml", "<p:sldLayout \(p)>\(tree("<p:sp>\(place)<p:spPr><a:xfrm><a:off x=\"254000\" y=\"127000\"/><a:ext cx=\"2540000\" cy=\"635000\"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:lstStyle><a:lvl1pPr><a:defRPr sz=\"3300\"/></a:lvl1pPr></a:lstStyle></p:txBody></p:sp>"))</p:sldLayout>"),
            ("ppt/slideLayouts/_rels/l.xml.rels", links([("m", "slideMaster", "../slideMasters/m.xml")])),
            ("ppt/slideMasters/m.xml", "<p:sldMaster \(p)>\(tree(""))<p:clrMap bg1=\"lt1\" tx1=\"dk1\" accent1=\"accent1\"/></p:sldMaster>"),
            ("ppt/slideMasters/_rels/m.xml.rels", links([("t", "theme", "../theme/theme1.xml")])), ("ppt/theme/theme1.xml", theme),
        ]), name: "a.pptx")
        let html = page.html.lowercased()
        #expect(page.pageSize?.width == 720 && page.pageSize?.height == 405)
        #expect(html.contains("hello slide") && html.contains("left:20pt") && html.contains("top:10pt") && html.contains("33pt") && html.contains("#12ab34"))
        #expect(!html.contains("hidden one"))
    }

    // MARK: OpenDocument

    private let odf = "xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" xmlns:calcext=\"urn:org:documentfoundation:names:experimental:calc:xmlns:calcext:1.0\""
    private func open(_ kind: String, styles: String, body: String, extra: String = "") throws -> HTMLBundle {
        try ODFReader.read(Sample.zip([("mimetype", "application/vnd.oasis.opendocument.\(kind)"), ("content.xml", "<office:document-content \(odf)><office:automatic-styles>\(styles)</office:automatic-styles><office:body>\(body)</office:body></office:document-content>"), ("styles.xml", "<office:document-styles \(odf)>\(extra)</office:document-styles>")], ["Pictures/a.png": Sample.png(20, 10)]), name: "a.odf")
    }

    @Test func openTextKeepsStylesListsAndPictures() throws {
        let page = try open("text", styles: "<style:style style:name=\"P1\" style:family=\"paragraph\"><style:paragraph-properties fo:text-align=\"center\"/><style:text-properties fo:color=\"#0000ff\"/></style:style><style:style style:name=\"T1\" style:family=\"text\"><style:text-properties fo:font-weight=\"bold\"/></style:style>", body: "<office:text><text:h text:outline-level=\"1\">Head</text:h><text:p text:style-name=\"P1\">blue<text:s text:c=\"3\"/><text:span text:style-name=\"T1\">bold</text:span></text:p><text:list><text:list-item><text:p>item</text:p></text:list-item></text:list><text:p><draw:frame svg:width=\"2in\" svg:height=\"1in\" text:anchor-type=\"as-char\"><draw:image xlink:href=\"Pictures/a.png\"/></draw:frame></text:p><table:table><table:table-row><table:table-cell table:number-columns-spanned=\"2\"><text:p>wide</text:p></table:table-cell><table:covered-table-cell/></table:table-row></table:table></office:text>")
        let html = page.html
        #expect(html.contains("<h1") && html.contains("#0000ff") && html.contains("text-align:center") && html.contains("bold") && html.contains("144pt") && html.contains("colspan=\"2\"") && page.resources.count == 1)
        #expect(Sample.text(page).contains("item"))
    }

    @Test func openSheetsHandleRepeatsAndConditions() throws {
        func number(_ v: Int) -> String { "<table:table-row><table:table-cell office:value-type=\"float\" office:value=\"\(v)\"><text:p>\(v)</text:p></table:table-cell></table:table-row>" }
        let page = try open("spreadsheet", styles: "", body: "<office:spreadsheet><table:table table:name=\"My sheet\"><table:table-row><table:table-cell table:number-columns-repeated=\"3\"><text:p>x</text:p></table:table-cell><table:table-cell table:number-columns-repeated=\"16000\"/></table:table-row>\(number(5))\(number(60))<table:table-row table:number-rows-repeated=\"1000000\"><table:table-cell/></table:table-row><calcext:conditional-formats><calcext:conditional-format calcext:target-range-address=\"'My sheet'.A2:'My sheet'.A3\"><calcext:condition calcext:apply-style-name=\"Hot\" calcext:value=\"&gt;50\"/></calcext:conditional-format></calcext:conditional-formats></table:table></office:spreadsheet>", extra: "<office:styles><style:style style:name=\"Hot\" style:family=\"table-cell\"><style:table-cell-properties fo:background-color=\"#ffc7ce\"/></style:style></office:styles>")
        #expect(Sample.text(page).contains("x|x|x|") && page.html.contains("My sheet") && page.html.count < 20_000)
        #expect(page.html.components(separatedBy: "#ffc7ce").count == 2)
    }

    @Test func openSheetsKeepDirectionAndPrintRange() throws {
        func row(_ cells: [String], _ copies: Int = 1) -> String { "<table:table-row table:number-rows-repeated=\"\(copies)\">" + cells.map { $0.isEmpty ? "<table:table-cell/>" : "<table:table-cell office:value-type=\"string\"><text:p>\($0)</text:p></table:table-cell>" }.joined() + "</table:table-row>" }
        let style = "<style:style style:name=\"ta1\" style:family=\"table\"><style:table-properties table:display=\"true\" style:writing-mode=\"rl-tb\"/></style:style>"
        func page(_ range: String) throws -> HTMLBundle {
            try open("spreadsheet", styles: style, body: "<office:spreadsheet><table:table table:name=\"My. sheet\" table:style-name=\"ta1\" table:print-ranges=\"\(range)\">\(row(["first", "secret"]))\(row(["same", "other"], 4))\(row(["last", "end"]))</table:table></office:spreadsheet>")
        }
        let all = try page("")
        #expect(all.html.contains("direction:rtl") && Sample.text(all).contains("first|secret|") && all.notes.isEmpty)
        let part = try page("$'My. sheet'.$A$3:$'My. sheet'.$A$4"), text = Sample.text(part)
        #expect(text.components(separatedBy: "same|").count == 3 && !["first", "secret", "other", "last"].contains { text.contains($0) } && part.notes == ["Cells outside the print range were left out."])
        let two = try page("'My. sheet'.A1:'My. sheet'.A1 'My. sheet'.B6:'My. sheet'.B6")
        #expect(Sample.text(two).contains("first|") && Sample.text(two).contains("end|") && !Sample.text(two).contains("secret") && two.html.components(separatedBy: "<table").count == 3)
        #expect(try page("'My. sheet'.A1:'My. sheet'.B6").notes.isEmpty)
    }

    @Test func openSlidesHaveTheirPageSize() throws {
        let page = try open("presentation", styles: "", body: "<office:presentation><draw:page draw:master-page-name=\"M\"><draw:frame svg:x=\"1in\" svg:y=\"0.5in\" svg:width=\"4in\" svg:height=\"1in\"><draw:text-box><text:p>On the slide</text:p></draw:text-box></draw:frame></draw:page></office:presentation>", extra: "<office:automatic-styles><style:page-layout style:name=\"L\"><style:page-layout-properties fo:page-width=\"10in\" fo:page-height=\"7.5in\"/></style:page-layout></office:automatic-styles><office:master-styles><style:master-page style:name=\"M\" style:page-layout-name=\"L\"/></office:master-styles>")
        #expect(page.pageSize?.width == 720 && page.pageSize?.height == 540 && page.html.contains("left:72pt") && page.html.contains("top:36pt") && page.html.contains("On the slide"))
    }

    // MARK: Files that can't be opened

    @Test func wrongAndLockedFilesSaySo() throws {
        let readers: [(String, (Data) throws -> Void)] = [("a.docx", { _ = try WordReader.read($0, name: "a.docx") }), ("a.xlsx", { _ = try SheetReader.read($0, name: "a.xlsx") }), ("a.pptx", { _ = try SlidesReader.read($0, name: "a.pptx") }), ("a.odt", { _ = try ODFReader.read($0, name: "a.odt") })]
        for (name, read) in readers {
            for d in [Data(), Data("nothing".utf8), try Sample.zip([("x", "y")]), Data([0x50, 0x4B, 3, 4])] { #expect(Sample.reason { try read(d) } != nil, "\(name) with \(d.count) bytes") }
        }
        let locked = try Sample.zip([("mimetype", "application/vnd.oasis.opendocument.text"), ("content.xml", "x"), ("META-INF/manifest.xml", "<m:manifest xmlns:m=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><m:file-entry m:full-path=\"content.xml\"><m:encryption-data/></m:file-entry></m:manifest>")])
        #expect(Sample.reason { _ = try ODFReader.read(locked, name: "a.odt") } == .protected)
    }
}
