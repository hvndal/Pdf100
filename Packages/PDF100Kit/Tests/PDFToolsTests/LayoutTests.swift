import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

@Suite struct LayoutTests {
    typealias H = HandPDF

    /// The transform of a page's first `cm`.
    private func matrix(_ d: QPDFDocument, _ i: Int) -> [Double] {
        let ops = PageOperators(d.page(i).pageContent ?? Data())
        var out: [Double] = []
        ops.each { c in if out.isEmpty, c.name == "cm" { out = ops.numbers(c) ?? [] } }
        return out
    }
    private func close(_ a: [Double]?, _ b: [Double], _ slack: Double = 0.02) -> Bool { guard let a, a.count == b.count else { return false }; return zip(a, b).allSatisfy { abs($0 - $1) < slack } }

    // MARK: Reading page content

    @Test func commandsSurviveStrangeSyntax() {
        let ops = PageOperators(Data("q % a comment ( Q\n[(a\\)b) -120 (c(d))] TJ /N#20x<</A[1 2]/B<41>>>BDC (Q)' BI /W 2 /H 2 /CS/G /BPC 8 ID \u{01}EIx EI Q\nEMC -.5 +2 0 rg".utf8))
        var names: [String] = [], counts: [Int] = []
        ops.each { names.append($0.name); counts.append($0.values.count) }
        #expect(names == ["q", "TJ", "BDC", "'", "BI", "Q", "EMC", "rg"] && counts == [0, 1, 2, 1, 0, 0, 0, 3])
        var last: [Double]?
        ops.each { last = ops.numbers($0) }
        #expect(last == [-0.5, 2, 0])
        #expect(PageOperators(Data("Q Q q q q Q".utf8)).balance == (open: 2, extra: 2))
        PageOperators(Data("(never closed [ << ".utf8)).each { _ in }
        PageOperators(Data("[ [ [ << BI ID".utf8)).each { _ in }
    }

    // MARK: Crop

    @Test func cropFollowsATurnedPageAndOtherSizes() async throws {
        let f = try H.file(H.pages(3, extra: [2: "/Rotate 90", 3: "/MediaBox [0 0 306 396] /TrimBox [0 0 306 396]"]))
        let mark = PageMark(page: 0, rect: .init(x: 61.2, y: 79.2, width: 306, height: 396), kind: .crop)
        let r = try await Fixture.run("crop", [f], payload: .marks([mark]))
        let d = try H.open(r.files[0])
        #expect(close(d.page(0)["/CropBox"]?.numbers, [61.2, 316.8, 367.2, 712.8]))
        // Turned a quarter: 10% from the top left as seen is 10% from the bottom left of the paper.
        #expect(close(d.page(1)["/CropBox"]?.numbers, [61.2, 79.2, 367.2, 475.2]))
        #expect(close(d.page(2)["/CropBox"]?.numbers, [30.6, 158.4, 183.6, 356.4]) && d.page(2)["/TrimBox"] == nil)
        #expect(r.notes.count == 2)
        let one = try H.open(await Fixture.run("crop", [f], ["pages": .string("2")], payload: .marks([mark])).files[0])
        #expect(one.page(0)["/CropBox"] == nil && one.page(1)["/CropBox"] != nil)
        await #expect(throws: ToolError.self) { try await Fixture.run("crop", [f], payload: .marks([PageMark(page: 0, rect: .init(x: 0, y: 0, width: 612, height: 792), kind: .crop)])) }
        await #expect(throws: ToolError.self) { try await Fixture.run("crop", [f]) }
    }
    @Test func trimmingKeepsAllContentAndCanMatchPages() {
        let e = TrimPlan.Edges(left: 100, top: 100, right: 300, bottom: 200), f = TrimPlan.Edges(left: 50, top: 150, right: 200, bottom: 700)
        let a4 = (width: 595.0, height: 842.0)
        #expect(TrimPlan.boxes([e, f, nil], [a4, a4, a4], padding: 10, uniform: false) == [.init(left: 90, top: 90, right: 310, bottom: 210), .init(left: 40, top: 140, right: 210, bottom: 710), nil])
        let all = TrimPlan.Edges(left: 40, top: 90, right: 310, bottom: 710)
        #expect(TrimPlan.boxes([e, f, nil], [a4, a4, a4], padding: 10, uniform: true) == [all, all, all])
        #expect(TrimPlan.boxes([.init(left: 5, top: 5, right: 590, bottom: 840)], [a4], padding: 10, uniform: false) == [nil])
        let dot = TrimPlan.boxes([.init(left: 594, top: 0, right: 595, bottom: 1)], [a4], padding: 0, uniform: false)[0]
        #expect(dot == .init(left: 559, top: 0, right: 595, bottom: 36))
    }

    // MARK: Size

    @Test func resizeMovesLinksBookmarksAndFields() async throws {
        let r = try await Fixture.run("resize", [H.file(H.rich())], ["paper": .string("custom"), "width": .number(612 / 72 * 2.54 / 2), "height": .number(792 / 72 * 2.54 / 2)])
        let d = try H.open(r.files[0])
        #expect(close(d.page(0)["/MediaBox"]?.numbers, [0, 0, 306, 396]) && close(matrix(d, 0), [0.5, 0, 0, 0.5, 0, 0]))
        let links = try #require(d.page(0)["/Annots"]?.array)
        #expect(close(links[0]["/Rect"]?.numbers, [36, 300, 100, 310]))
        #expect(close([links[1]["/A"]?["/D"]?[2].double ?? 0, links[1]["/A"]?["/D"]?[3].double ?? 0], [36, 350]))
        #expect(d.page(1)["/Annots"]?[0]["/DA"]?.string == "/Helv 6 Tf 0 g")
        let named = NameTree.entries(d.root["/Names"]?["/Dests"])
        #expect(named.first?.1[2].double == 325)
        #expect(H.texts(d) == ["Page 1", "Page 2", "Page 3", "Page 4"])
    }
    @Test func paperTurnsWithThePage() async throws {
        let f = try H.file(H.pages(4, extra: [2: "/MediaBox [0 0 792 612]", 3: "/Rotate 90 /CropBox [100 100 500 600]", 4: "/MediaBox [0 0 595.28 841.89]"]))
        let d = try H.open(await Fixture.run("resize", [f]).files[0])
        #expect(close(d.page(0)["/MediaBox"]?.numbers, [0, 0, 595.28, 841.89]) && close(d.page(1)["/MediaBox"]?.numbers, [0, 0, 841.89, 595.28]))
        // Seen as landscape 500 by 400, so A4 landscape as seen, portrait on paper. The old crop box is gone.
        #expect(close(d.page(2)["/CropBox"]?.numbers, [0, 0, 595.28, 841.89]) && close(Array(matrix(d, 2).prefix(1)), [595.28 / 400]))
        #expect(matrix(d, 3).isEmpty)
        let fill = try await Fixture.run("resize", [f], ["fit": .string("fill")])
        #expect(fill.notes.contains { $0.contains("cut off") })
        #expect(try close(Array(matrix(H.open(fill.files[0]), 0).prefix(1)), [841.89 / 792]))
        await #expect(throws: ToolError.self) { try await Fixture.run("resize", [H.file(1)], ["paper": .string("letter")]) }
    }
    @Test func scaleKeepsTheMiddleInPlaceAndMendsLooseStates() async throws {
        let f = try H.file(H.pages(2, content: [1: "Q q 1 0 0 1 5 5 cm BT /F1 24 Tf 72 700 Td (Loose) Tj ET"]))
        let r = try await Fixture.run("scale", [f], ["percent": .number(50), "pages": .string("1")])
        let d = try H.open(r.files[0])
        #expect(close(matrix(d, 0), [0.5, 0, 0, 0.5, 153, 198]) && matrix(d, 1).isEmpty)
        // The wrap has to survive the stray Q: two states are still open when the page's own words are drawn.
        let ops = PageOperators(d.page(0).pageContent ?? Data())
        var depth = 0, least = 9, moved = false
        ops.each { c in if c.name == "q" { depth += 1 } else if c.name == "Q" { depth -= 1 }; if c.name == "cm" { moved = true }; if c.name == "BT" { least = depth } }
        #expect(depth == 0 && moved && least >= 2)
        #expect(try H.open(r.files[0]).page(0)["/MediaBox"] == nil)
        await #expect(throws: ToolError.self) { try await Fixture.run("scale", [f], ["percent": .number(100)]) }
    }
    @Test func patternsMoveWithTheContent() async throws {
        let extra = "/Resources << /Font << /F1 3 0 R >> /Pattern << /P1 << /PatternType 2 /Matrix [2 0 0 2 10 10] /Shading << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 1 1] /Function << /FunctionType 2 /Domain [0 1] /N 1 >> >> >> >> >>"
        let d = try H.open(await Fixture.run("scale", [H.file(H.pages(1, extra: [1: extra]))], ["percent": .number(50)]).files[0])
        #expect(close(d.page(0)["/Resources"]?["/Pattern"]?["/P1"]?["/Matrix"]?.numbers, [1, 0, 0, 1, 158, 203]))
    }
    @Test func marginsAndBleedSetTheRightBoxes() async throws {
        let f = try H.file(H.pages(1, content: [1: "1 0 0 rg 0 700 612 92 re f BT /F1 24 Tf 72 600 Td (Words) Tj ET"]))
        let m = try H.open(await Fixture.run("margins", [f], ["amount": .number(20)]).files[0])
        #expect(m.page(0)["/MediaBox"]?.numbers == [-20, -20, 632, 812])
        let b = try H.open(await Fixture.run("margins", [f], ["mode": .string("bleed"), "amount": .number(9)]).files[0]), p = b.page(0)
        #expect(p["/TrimBox"]?.numbers == [0, 0, 612, 792] && p["/BleedBox"]?.numbers == [-9, -9, 621, 801] && p["/MediaBox"]?.numbers == [-33, -33, 645, 825])
        // The mirrored edge has the shape but not the words.
        let names = p["/Resources"]?["/XObject"]?.keys ?? []
        let mirror = String(decoding: names.first.flatMap { p["/Resources"]?["/XObject"]?[$0]?.streamData(.full) } ?? Data(), as: UTF8.self)
        #expect(names.count == 1 && mirror.contains("re") && !mirror.contains("Tj") && H.texts(b) == ["Words"])
        await #expect(throws: ToolError.self) { try await Fixture.run("margins", [f], ["amount": .number(0)]) }
    }

    // MARK: Sheets

    @Test func nUpKeepsTextLinksAndOrder() async throws {
        let r = try await Fixture.run("n-up", [H.file(H.rich())], ["count": .string("4"), "paper": .string("letter"), "borders": .bool(true)])
        let d = try H.open(r.files[0])
        #expect(d.pageCount == 1 && d.page(0)["/MediaBox"]?.numbers == [0, 0, 612, 792])
        let x = try #require(d.page(0)["/Resources"]?["/XObject"])
        let words = (0..<4).map { H.strings(String(decoding: x["/Page\($0)"]?.streamData(.full) ?? Data(), as: UTF8.self)) }
        #expect(words == ["Page 1", "Page 2", "Page 3", "Page 4"])
        // Page 1's links are in the top left quarter and stay on the sheet. The filled field was drawn into page 2.
        let links = try #require(d.page(0)["/Annots"]?.array)
        #expect(links.count == 2 && links.allSatisfy { a in guard let b = a["/Rect"]?.numbers else { return false }; return b[2] < 306 && b[1] > 396 && H.page(d, of: a["/Dest"] ?? a["/A"]?["/D"]) == 0 })
        #expect(H.outline(d) == "One>1[One B>1],Two>1" && d.root["/AcroForm"] == nil)
        #expect(r.message == "4 pages on 1 sheet." && r.notes.contains { $0.contains("filled in") })
        #expect(r.tips == ["Apps that read PDFs aloud may have trouble with this file."])
    }
    @Test func hiddenNotesStayHiddenOnSheets() async throws {
        func note(_ flags: Int, _ form: Int) -> String { "<< /Type /Annot /Subtype /Stamp /Rect [10 10 60 60] /F \(flags) /AP << /N \(form) 0 R >> >>" }
        let more = ["<< /Type /XObject /Subtype /Form /BBox [0 0 9 9] /Length 7 >> stream\n%hidden\nendstream", "<< /Type /XObject /Subtype /Form /BBox [0 0 9 9] /Length 6 >> stream\n%shown\nendstream"]
        let d = try QPDFDocument(data: H.pages(1, extra: [1: "/Annots [\(note(2, 13)) \(note(4, 14))]"], more: more))
        try PageFlattener.flatten(d)
        let x = d.page(0)["/Resources"]?["/XObject"]
        #expect(x?.keys.map { H.text(x?[$0]?.streamData(.full)) } == ["%shown"] && d.page(0)["/Annots"] == nil)
    }
    /// Values without a picture, and pictures that are right, both have to reach the sheet.
    @Test func filledFieldsShowOnSheets() async throws {
        let look = "BT /F1 12 Tf 2 60 Td (First line) Tj 0 -14 Td (Second line) Tj ET"
        let more = ["<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (Jane Doe) /DA (/F1 12 Tf 0 g) /Rect [72 500 300 520] /F 4 >>",
                    "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 4096 /T (address) /V (First line\\rSecond line) /DA (/F1 12 Tf 0 g) /Rect [72 400 300 480] /F 4 /AP << /N 15 0 R >> >>",
                    "<< /Type /XObject /Subtype /Form /BBox [0 0 228 80] /Resources << /Font << /F1 3 0 R >> >> /Length \(look.utf8.count) >> stream\n\(look)\nendstream"]
        for stale in ["", "/NeedAppearances true"] {
            let form = "/AcroForm << \(stale) /Fields [13 0 R 14 0 R] /DR << /Font << /F1 3 0 R >> >> >>"
            let f = try H.file(H.pages(1, catalog: form, extra: [1: "/Annots [13 0 R 14 0 R]"], more: more))
            let d = try H.open(await Fixture.run("n-up", [f]).files[0])
            let sheet = try #require(d.page(0)["/Resources"]?["/XObject"]?["/Page0"])
            let drawn = try PageContent(document: d, form: sheet).lines().map(\.text)
            #expect(Set(drawn) == ["Page 1", "Jane Doe", "First line", "Second line"], "\(stale) \(drawn)")
        }
    }
    @Test func pagesNamedTwiceAreScaledOnce() async throws {
        let r = try await Fixture.run("scale", [H.file(3)], ["percent": .number(50), "pages": .string("1-3, 2")])
        let d = try H.open(r.files[0])
        #expect(Set((0..<3).map { H.text(d.page($0).pageContent).components(separatedBy: " cm").count }) == [2])
    }
    @Test func gridsFillTheSheet() {
        let a4 = (width: 595.28, height: 841.89)
        let two = SheetPlan.grid(2, page: a4, paper: a4)
        #expect(two.width > two.height && two.cells.count == 2 && two.cells[0].x < two.cells[1].x)
        let slides = SheetPlan.grid(6, page: (width: 720, height: 405), paper: a4)
        #expect(slides.cells.count == 6 && slides.width > slides.height && slides.cells[0].y == slides.cells[1].y && slides.cells[2].y < slides.cells[0].y)
        // A damaged file can claim pages of any size.
        #expect(SheetPlan.grid(2, page: (width: 612, height: 9e18), paper: a4).cells.count == 2)
        let m = SheetPlan.fit(100, 50, in: .init(x: 10, y: 10, width: 200, height: 200))
        #expect(m == PDFMatrix(2, 0, 0, 2, 10, 60))
    }
    @Test func bookletFoldsInTheRightOrder() async throws {
        func show(_ s: [(left: Int?, right: Int?)]) -> [String] { s.map { "\($0.left.map { String($0 + 1) } ?? "-")|\($0.right.map { String($0 + 1) } ?? "-")" } }
        #expect(show(SheetPlan.booklet(8, rightToLeft: false)) == ["8|1", "2|7", "6|3", "4|5"])
        #expect(show(SheetPlan.booklet(5, rightToLeft: false)) == ["-|1", "2|-", "-|3", "4|5"])
        #expect(show(SheetPlan.booklet(4, rightToLeft: true)) == ["1|4", "3|2"])
        let r = try await Fixture.run("booklet", [H.file(5)])
        let d = try H.open(r.files[0])
        #expect(d.pageCount == 4 && close(d.page(0)["/MediaBox"]?.numbers, [0, 0, 841.89, 595.28]) && r.message == "5 pages on 2 sheets of paper.")
        // How to print it is good to know, but nothing to check.
        #expect(r.tips.contains { $0.contains("3 empty pages") } && r.notes.isEmpty)
    }
    @Test func posterTilesMeetExactly() async throws {
        let p = SheetPlan.poster(page: (width: 500, height: 700), columns: 2, rows: 2, paper: (width: 595, height: 842), overlap: 20)
        // The same spot of the page, seen on two neighbours, is one printed width less the overlap apart.
        let a = p.tiles[0].matrix, b = p.tiles[1].matrix, c = p.tiles[2].matrix
        #expect(abs(a.e - b.e - (p.width - 36 - 20)) < 1e-9 && abs(c.f - a.f - (p.height - 36 - 20)) < 1e-9)
        #expect(abs(p.scale - min((2.0 * 559 - 20) / 500, (2.0 * 806 - 20) / 700)) < 1e-9)
        let r = try await Fixture.run("poster", [H.file(2)], ["page": .number(2), "columns": .number(3), "rows": .number(1)])
        #expect(try H.open(r.files[0]).pageCount == 3)
        // The overlap is in millimeters, and the line to cut at is that far from the printed edge.
        let glued = try await Fixture.run("poster", [H.file(1)], ["columns": .number(2), "rows": .number(1), "overlap": .number(10), "paper": .string("a4")])
        let paper = SheetSize.points("a4"), edge = SheetPlan.poster(page: (width: 612, height: 792), columns: 2, rows: 1, paper: paper, overlap: 10 * 72 / 25.4).clip[2]
        #expect(try H.text(H.open(glued.files[0]).page(0).pageContent).contains("\(PDFNumber.text(edge - 10 * 72 / 25.4)) 6 m"))
        #expect(glued.tips.contains { $0.contains("glue it over the white edge of the next sheet") })
        await #expect(throws: ToolError.self) { try await Fixture.run("poster", [H.file(2)], ["page": .number(3)]) }
        await #expect(throws: ToolError.self) { try await Fixture.run("poster", [H.file(2)], ["columns": .number(1), "rows": .number(1)]) }
    }

    // MARK: Color

    @Test func recipesDoWhatTheySay() {
        func run(_ r: ColorRecipe, _ c: [UInt8], keep: [PictureRegions.Box] = []) -> [UInt8] { var p = c + [255]; p.withUnsafeMutableBufferPointer { r.apply($0.baseAddress!, width: 1, height: 1, rowBytes: 4, keep: keep) }; return Array(p[0..<3]) }
        #expect(run(.gray, [255, 0, 0]) == [76, 76, 76] && run(.invert, [10, 20, 30]) == [245, 235, 225])
        #expect(run(.dark, [255, 255, 255]) == [24, 24, 24] && run(.dark, [0, 0, 0]) == [235, 235, 235])
        let red = run(.dark, [120, 0, 0])
        #expect(red[0] > red[1] + 90 && red[1] == red[2]) // dark red turns light red
        #expect(run(.sepia, [255, 255, 255]) == [247, 236, 215] && run(.sepia, [0, 0, 0]) == [58, 44, 32])
        #expect(run(.adjust(brightness: 0, contrast: 0, saturation: -100), [255, 0, 0]) == [76, 76, 76])
        #expect(run(.adjust(brightness: 50, contrast: 0, saturation: 0), [100, 100, 100]) == [164, 164, 164])
        #expect(run(.adjust(brightness: 0, contrast: 100, saturation: 0), [100, 128, 200]) == [44, 128, 255])
        #expect(run(.dark, [9, 9, 9], keep: [.init(left: 0, top: 0, right: 1, bottom: 1)]) == [9, 9, 9])
    }
    @Test func simplePagesTurnGrayWithoutBecomingPictures() throws {
        let more = ["<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /ASCIIHexDecode /Length 13 >> stream\nFF00000000FF>\nendstream",
                    "<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace [/Indexed /DeviceRGB 1 <FF0000FFFFFF>] /Filter /ASCIIHexDecode /Length 5 >> stream\n0001>\nendstream",
                    "<< /Type /XObject /Subtype /Form /BBox [0 0 9 9] /Length 21 >> stream\n0 1 0 rg 0 0 9 9 re f\nendstream"]
        let content = "q 1 0 0 rg 0 0 9 9 re f Q /DeviceRGB cs 0 0 1 sc 0 0 0 1 k 0 0 0 0.25 K /I1 Do /I2 Do /X Do BT /F1 9 Tf (Hi) Tj ET"
        let res = "/Resources << /Font << /F1 3 0 R >> /XObject << /I1 17 0 R /I2 18 0 R /X 19 0 R >> >>"
        let d = try QPDFDocument(data: H.pages(3, extra: [1: res, 2: res, 3: res + " /Annots [<< /Subtype /Square /Rect [0 0 9 9] /C [1 0 0] >>]"], more: more,
                                               content: [1: content, 2: "0.2 0.3 0 0 k 0 0 9 9 re f", 3: "BT ET"]))
        let c = GrayConverter(d) { _ in nil }
        #expect(c.convert(page: 0) && !c.convert(page: 1) && c.convert(page: 2))
        let text = String(decoding: d.page(0).pageContent ?? Data(), as: UTF8.self)
        #expect(text.contains("0.299 g") && text.contains("0.114 g") && text.contains("\n0 g") && text.contains("0.75 G") && !text.contains("rg") && !text.contains("k\n") && text.contains("(Hi) Tj"))
        let x = try #require(d.page(0)["/Resources"]?["/XObject"])
        #expect(x["/I1"]?.streamData(.full) == Data([76, 29]) && x["/I1"]?["/ColorSpace"]?.name == "/DeviceGray")
        #expect(x["/I2"]?["/ColorSpace"]?[3].bytes == Data([76, 255]) && x["/I2"]?.streamData(.full) == Data([0, 1]))
        let inner = H.text(x["/X"]?.streamData(.full))
        #expect(inner.contains("0.587 g"))
        #expect(H.text(d.page(1).pageContent).contains("0.2 0.3 0 0 k"))
        #expect(close(d.page(2)["/Annots"]?[0]["/C"]?.numbers, [0.299], 0.001))
    }
    /// Names may be written with escapes. Such pictures went missing from gray pages.
    @Test func escapedNamesStillFindTheirPicture() throws {
        let image = "<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /ASCIIHexDecode /Length 13 >> stream\nFF00000000FF>\nendstream"
        let d = try QPDFDocument(data: H.pages(1, extra: [1: "/Resources << /XObject << /My#20photo 13 0 R >> >>"], more: [image], content: [1: "q /My#20photo Do Q"]))
        let found = try #require(d.page(0)["/Resources"]?["/XObject"]?["/My photo"])
        #expect(found.isStream)
        #expect(GrayConverter(d) { _ in nil }.convert(page: 0))
        let gray = try #require(d.page(0)["/Resources"]?["/XObject"]?["/My photo"]?.streamData(.full))
        #expect(gray == Data([76, 29]))
    }
    @Test func aPictureOfAPageKeepsOnlyItsWords() throws {
        let d = try QPDFDocument(data: H.pages(1, extra: [1: "/Rotate 90 /Annots [<< /Subtype /Link /Rect [0 0 9 9] /Border [0 0 2] >>]"], content: [1: "1 0 0 rg 0 0 100 100 re f q BT 0 Tr /F1 24 Tf 72 700 Td (Find me) Tj ET"]))
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 1, 1, 1, 0x11, 0, 0xFF, 0xD9])
        #expect(PagePicture.channels(ofJPEG: jpeg) == 1)
        PagePicture.install(jpeg, width: 1, height: 1, isGray: true, on: 0, of: d, PageStripper(d, keep: .text))
        let ops = PageOperators(d.page(0).pageContent ?? Data())
        var names: [String] = [], place: [Double] = []
        ops.each { names.append($0.name); if $0.name == "cm" { place = ops.numbers($0) ?? [] } }
        #expect(names == ["q", "Tr", "q", "BT", "Tf", "Td", "Tj", "ET", "Q", "Q", "q", "cm", "Do", "Q"])
        #expect(place == [0, 792, -612, 0, 612, 0]) // upright on a page turned a quarter
        #expect(d.page(0)["/Annots"]?[0]["/Border"]?.numbers == [0, 0, 0])
    }
    @Test func photosAreFoundWhereTheyAreDrawn() throws {
        let more = ["<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Length 1 >> stream\nA\nendstream",
                    "<< /Type /XObject /Subtype /Form /BBox [0 0 1 1] /Matrix [2 0 0 2 0 0] /Resources << /XObject << /I 13 0 R >> >> /Length 5 >> stream\n/I Do\nendstream"]
        let d = try QPDFDocument(data: H.pages(1, extra: [1: "/Resources << /XObject << /I 13 0 R /F 14 0 R >> >>"], more: more, content: [1: "q 100 0 0 50 20 30 cm /I Do Q q 10 0 0 10 0 0 cm /I Do Q 100 0 0 100 300 300 cm /F Do"]))
        #expect(PhotoFinder(doc: d).boxes(onPage: 0) == [[20, 30, 120, 80], [300, 300, 500, 500]])
    }

    // MARK: Words on pages

    @Test func numbersAndTokens() {
        #expect([1, 4, 9, 14, 1999, 3999].map(StampText.roman) == ["i", "iv", "ix", "xiv", "mcmxcix", "mmmcmxcix"] && StampText.roman(0) == "0" && StampText.roman(4000) == "4000")
        #expect(StampText.number(3, last: 9, format: "pageOf") == "Page 3 of 9" && StampText.number(3, last: 9, format: "n") == "3")
        #expect(StampText.bates(42, prefix: "ABC", digits: 6, suffix: "-X") == "ABC000042-X" && StampText.bates(12345, prefix: "", digits: 3, suffix: "") == "12345")
        #expect(StampText.fill("{file}: {page}/{pages} {x} {", page: 2, pages: 5, date: "D", file: "a{page}") == "a{page}: 2/5 {x} {")
    }
}

#if canImport(PDFKit)
/// Tests that need PDFKit to look at pages.
@Suite struct LayoutViewTests {
    typealias H = HandPDF

    @Test func pageNumbersCountFromTheSecondPage() async throws {
        let r = try await Fixture.run("page-numbers", [Fixture.pdf(pages: 3)], ["format": .string("pageOf"), "start": .number(5), "skipFirst": .bool(true)])
        let t = try Fixture.texts(r.files[0])
        #expect(!t[0].contains("of") && t[1].contains("Page 5 of 6") && t[2].contains("Page 6 of 6") && t[1].contains("Page 2"))
        await #expect(throws: ToolError.self) { try await Fixture.run("page-numbers", [Fixture.pdf(pages: 1)], ["skipFirst": .bool(true)]) }
    }
    @Test func batesNumbersRunOnAcrossFiles() async throws {
        let r = try await Fixture.run("bates", [Fixture.pdf(pages: 2, name: "One"), Fixture.pdf(pages: 1, name: "Two")], ["prefix": .string("AB"), "start": .number(99), "digits": .number(3)])
        #expect(try Fixture.texts(r.files[0])[1].contains("AB100") && Fixture.texts(r.files[1])[0].contains("AB101"))
        // A file with one page has one number, not a range.
        #expect(r.message.contains("AB099 to AB101") && r.report.first?.rows.map(\.value) == ["AB099 to AB100", "AB101"])
        let one = try await Fixture.run("bates", [Fixture.pdf(pages: 1)], ["prefix": .string("A"), "start": .number(7), "digits": .number(3)])
        #expect(one.message == "Numbered 1 page, A007.")
    }
    @Test func headersStayUprightOnTurnedPagesAndLongOnesFit() async throws {
        let f = try H.file(H.pages(2, extra: [2: "/Rotate 90"]), "Report")
        let r = try await Fixture.run("header-footer", [f], ["headerLeft": .string("{file}"), "footerRight": .string("{page}/{pages}"), "header": .string(String(repeating: "long ", count: 80))])
        let d = try #require(PDFDocument(url: r.files[0]))
        for i in 0..<2 {
            let page = try #require(d.page(at: i))
            #expect(page.string?.contains("Report") == true && page.string?.contains("\(i + 1)/2") == true)
            // The top right stays free: the long text was cut before it.
            let image = try PageImage.render(page, dpi: 72, gray: true)
            #expect(abs(CGFloat(image.width) - page.displaySize.width) <= 1)
        }
        await #expect(throws: ToolError.self) { try await Fixture.run("header-footer", [f]) }
    }
    @Test func trimFindsTheContent() async throws {
        let f = try H.file(H.pages(2, extra: [2: "/Rotate 90"], content: [1: "0 g 100 200 300 400 re f", 2: "0 g 100 200 300 400 re f"]))
        let d = try H.open(await Fixture.run("trim-margins", [f], ["padding": .number(10), "uniform": .bool(false)]).files[0])
        for i in 0..<2 { let b = try #require(d.page(i)["/CropBox"]?.numbers); #expect(zip(b, [90, 190, 410, 610]).allSatisfy { abs($0 - $1) < 1.5 }, "\(b)") }
    }
    @Test func darkPagesStaySearchableAndPhotosStayNatural() async throws {
        let more = ["<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /ASCIIHexDecode /Length 7 >> stream\nC86428>\nendstream"]
        let f = try H.file(H.pages(1, extra: [1: "/Resources << /Font << /F1 3 0 R >> /XObject << /I 13 0 R >> >>"], more: more, content: [1: "BT /F1 24 Tf 72 700 Td (Find me) Tj ET q 200 0 0 200 100 100 cm /I Do Q"]))
        let r = try await Fixture.run("dark-mode", [f])
        let d = try #require(PDFDocument(url: r.files[0])), page = try #require(d.page(at: 0))
        #expect(page.string?.contains("Find me") == true && page.displaySize == CGSize(width: 612, height: 792))
        #expect(r.tips == ["The page is a picture now. The text can still be searched and copied."] && r.notes.isEmpty)
        // Without words there is nothing to search.
        let plain = try await Fixture.run("dark-mode", [H.file(H.pages(2, content: [1: "0 g 100 100 300 300 re f", 2: "0 g 200 200 300 300 re f"]))])
        #expect(plain.tips == ["The pages are pictures now."])
        let image = try PageImage.render(page, dpi: 72), c = try #require(PageImage.bitmap(width: image.width, height: image.height))
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        func at(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(p[y * c.bytesPerRow + x * 4 + $0]) } }
        #expect(at(500, 300).allSatisfy { $0 < 45 }) // paper
        #expect(zip(at(200, 592), [200, 100, 40]).allSatisfy { abs($0 - $1) < 14 }, "\(at(200, 592))") // photo
    }
    @Test func pressColorsBecomeAGrayPicture() async throws {
        let f = try H.file(H.pages(2, content: [1: "0.9 0.1 0 0 k 100 100 300 300 re f BT /F1 24 Tf 72 700 Td (Ink) Tj ET", 2: "1 0 0 rg 100 100 300 300 re f"]))
        let r = try await Fixture.run("grayscale", [f])
        let d = try H.open(r.files[0])
        #expect(d.page(0)["/Resources"]?["/XObject"] != nil && d.page(1)["/Resources"]?["/XObject"] == nil && r.tips.contains { $0.hasPrefix("1 page had") && $0.hasSuffix("searched and copied.") } && r.notes.isEmpty)
        #expect(try Fixture.texts(r.files[0])[0].contains("Ink"))
        await #expect(throws: ToolError.self) { try await Fixture.run("adjust-colors", [f]) }
    }
}
#endif
