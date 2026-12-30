@testable import FormatKit
import Foundation
import Testing

/// Puts text on a pretend page the way a PDF would: one glyph at a time.
private struct Sheet {
    var page: LayoutPage
    init(_ index: Int = 0, width: Double = 600, height: Double = 800) { page = LayoutPage(index: index, width: width, height: height) }

    static func width(_ s: String, _ size: Double) -> Double { Double(s.count) * size * 0.5 }

    mutating func text(_ s: String, x: Double, y: Double, size: Double = 10, bold: Bool = false, italic: Bool = false, color: String? = nil, font: String = "Arial", angle: Double = 0, spaces: Bool = true, artifact: Bool = false) {
        var at = 0.0
        let r = angle * .pi / 180
        for c in s {
            if c != " " || spaces {
                page.glyphs.append(LayoutGlyph(String(c), x: x + at * cos(r), y: y + at * sin(r), advance: size * 0.5, ascent: size * 0.75, descent: size * 0.2, angle: angle, style: LayoutStyle(font: font, size: size, bold: bold, italic: italic, color: color), source: LayoutSource(stream: 0, op: page.glyphs.count), artifact: artifact))
            }
            at += size * 0.5
        }
    }
    /// Wraps text into a column and returns the baseline after it.
    @discardableResult mutating func column(_ s: String, x: Double, y: Double, width: Double, size: Double = 10, indent: Double = 0) -> Double {
        var y = y, line = "", first = true
        for w in s.split(separator: " ") {
            let room = width - (first ? indent : 0)
            if !line.isEmpty, Self.width(line + " " + w, size) > room { text(line, x: x + (first ? indent : 0), y: y, size: size); y += size * 1.2; line = ""; first = false }
            line += (line.isEmpty ? "" : " ") + w
        }
        text(line, x: x + (first ? indent : 0), y: y, size: size)
        return y + size * 1.2
    }
    mutating func grid(x: [Double], y: [Double]) {
        for v in x { page.rules.append(LayoutRule(x0: v, y0: y[0], x1: v, y1: y[y.count - 1])) }
        for v in y { page.rules.append(LayoutRule(x0: x[0], y0: v, x1: x[x.count - 1], y1: v)) }
    }
}

private func plain(_ runs: [RichDocument.Run]) -> String { runs.map(\.text).joined() }
/// A short form of the blocks that is easy to compare.
private func outline(_ d: RichDocument) -> [String] {
    d.blocks.map { b in
        switch b {
        case let .heading(level, r): "h\(level) " + plain(r)
        case let .paragraph(r, a): (a == .left || a == .justify ? "p " : "p.\(a.rawValue) ") + plain(r)
        case let .listItem(r, ordered, level): (ordered ? "ol" : "ul") + "\(level) " + plain(r)
        case let .table(rows, header): (header ? "th " : "t ") + rows.map { $0.map(plain).joined(separator: "|") }.joined(separator: "/")
        case let .image(id, _, _): "img " + id
        case .pageBreak: "break"
        }
    }
}
private func outline(_ sheets: Sheet...) -> [String] { outline(LayoutAnalyzer.analyze(sheets.map(\.page)).document()) }
private let words = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda omicron sigma upsilon omega north south east west river mountain "

@Suite struct LayoutTests {
    @Test func joinsLinesIntoParagraphs() {
        var s = Sheet()
        let one = String(repeating: words, count: 2).trimmingCharacters(in: .whitespaces) + "."
        let y = s.column(one, x: 50, y: 100, width: 300)
        s.column("Second " + one, x: 50, y: y + 8, width: 300)
        #expect(outline(s) == ["p " + one, "p Second " + one])
    }

    @Test func indentStartsParagraph() {
        var s = Sheet()
        let one = "The " + String(repeating: words, count: 2) + "ends here at the line."
        var y = s.column(one, x: 50, y: 100, width: 300, indent: 15)
        y = s.column(one, x: 50, y: y, width: 300, indent: 15)
        s.column(one, x: 50, y: y, width: 300, indent: 15)
        #expect(outline(s) == [String](repeating: "p " + one, count: 3))
    }

    @Test func repairsHyphens() {
        var s = Sheet()
        s.text("The program is well-known for its com-", x: 50, y: 100)
        s.text("plete support of the most well-", x: 50, y: 112)
        s.text("known formats and much more text", x: 50, y: 124)
        #expect(outline(s) == ["p The program is well-known for its complete support of the most well-known formats and much more text"])
    }

    @Test func readsColumnsOneAfterTheOther() {
        var s = Sheet()
        s.text("A title across the page", x: 150, y: 60, size: 24)
        let a = "Left " + String(repeating: words, count: 3) + "finished.", b = "Right " + String(repeating: words, count: 3) + "finished."
        s.column(a, x: 50, y: 100, width: 235)
        s.column(b, x: 315, y: 100, width: 235)
        #expect(outline(s) == ["h1 A title across the page", "p " + a, "p " + b])
    }

    @Test func carriesOnInTheNextColumnAndPage() {
        var s = Sheet(), t = Sheet(1)
        s.column("Left " + String(repeating: words, count: 3) + "goes", x: 50, y: 100, width: 235)
        s.column("on here " + String(repeating: words, count: 3) + "and", x: 315, y: 100, width: 235)
        t.column("ends on the next page.", x: 50, y: 100, width: 500)
        let o = outline(s, t)
        #expect(o.count == 1, "\(o)")
        #expect(o[0].contains("goes on here") && o[0].hasSuffix("and ends on the next page."))
    }

    @Test func findsHeadingLevels() {
        var s = Sheet()
        s.text("Big title", x: 50, y: 60, size: 24)
        s.text("Section", x: 50, y: 100, size: 16)
        var y = s.column(words + "end.", x: 50, y: 125, width: 400)
        s.text("Small bold line", x: 50, y: y + 12, bold: true)
        y = s.column(words + "end.", x: 50, y: y + 30, width: 400)
        s.text("Section two", x: 50, y: y + 20, size: 16)
        s.column(words + "end.", x: 50, y: y + 45, width: 400)
        #expect(outline(s) == ["h1 Big title", "h2 Section", "p \(words)end.", "h3 Small bold line", "p \(words)end.", "h2 Section two", "p \(words)end."])
    }

    @Test func readsLists() {
        var s = Sheet()
        s.text("Things to buy:", x: 50, y: 100)
        for (n, t) in ["Bread", "Milk that is fresh", "Eggs"].enumerated() { s.text("•", x: 50, y: 114 + 12 * Double(n)); s.text(t, x: 65, y: 114 + 12 * Double(n)) }
        s.text("–", x: 70, y: 150); s.text("Brown ones", x: 85, y: 150)
        s.text("Steps:", x: 50, y: 180)
        for (n, t) in ["Go", "Pay", "Leave"].enumerated() { s.text("\(n + 1). " + t, x: 50, y: 194 + 12 * Double(n)) }
        #expect(outline(s) == ["p Things to buy:", "ul0 Bread", "ul0 Milk that is fresh", "ul0 Eggs", "ul1 Brown ones", "p Steps:", "ol0 Go", "ol0 Pay", "ol0 Leave"])
    }

    @Test func keepsNumbersThatDontStartAtOne() {
        var s = Sheet()
        s.text("7. Liability", x: 50, y: 100)
        s.text("8. Termination", x: 50, y: 112)
        #expect(outline(s) == ["p 7. Liability", "p 8. Termination"])
    }

    @Test func readsRuledTableWithMergedCells() {
        var s = Sheet()
        s.text("Before the table there is a line.", x: 50, y: 80)
        s.page.rules = [
            LayoutRule(x0: 50, y0: 100, x1: 350, y1: 100), LayoutRule(x0: 50, y0: 120, x1: 350, y1: 120), LayoutRule(x0: 50, y0: 140, x1: 350, y1: 140), LayoutRule(x0: 50, y0: 170, x1: 350, y1: 170),
            LayoutRule(x0: 50, y0: 100, x1: 50, y1: 170), LayoutRule(x0: 350, y0: 100, x1: 350, y1: 170), LayoutRule(x0: 150, y0: 120, x1: 150, y1: 170), LayoutRule(x0: 250, y0: 120, x1: 250, y1: 170)]
        s.text("Sales of the year", x: 60, y: 114, bold: true)
        s.text("Fruit", x: 60, y: 134); s.text("Kilos", x: 160, y: 134); s.text("Price", x: 260, y: 134)
        s.text("Green", x: 60, y: 152); s.text("apples", x: 60, y: 164); s.text("12", x: 160, y: 152); s.text("3.40", x: 260, y: 152)
        let r = LayoutAnalyzer.analyze([s.page])
        #expect(outline(r.document()) == ["p Before the table there is a line.", "th Sales of the year||/Fruit|Kilos|Price/Green apples|12|3.40"])
        let table = r.tables.first?.table
        #expect(table?.rows[0][0].columns == 3)
        #expect(table?.rows[0][1].covered == true)
        #expect(table?.columnCount == 3)
    }

    @Test func readsTableWithoutLines() {
        var s = Sheet()
        s.column(words + words + "end.", x: 50, y: 60, width: 500)
        for (n, row) in [["Name", "Amount", "Price"], ["Green apples", "12", "3.40"], ["Pears", "7", "5.10"], ["Oranges", "105", "22.00"]].enumerated() {
            let y = 140 + 14 * Double(n)
            s.text(row[0], x: 50, y: y)
            s.text(row[1], x: 260 - Sheet.width(row[1], 10), y: y)
            s.text(row[2], x: 400 - Sheet.width(row[2], 10), y: y)
        }
        s.column(words + words + "end.", x: 50, y: 230, width: 500)
        #expect(outline(s) == ["p \(words)\(words)end.", "th Name|Amount|Price/Green apples|12|3.40/Pears|7|5.10/Oranges|105|22.00", "p \(words)\(words)end."])
    }

    @Test func joinsTableAcrossPages() {
        func sheet(_ n: Int, _ rows: [[String]]) -> Sheet {
            var s = Sheet(n)
            s.grid(x: [50, 200, 350], y: (0...rows.count).map { 100 + 20 * Double($0) })
            for (r, row) in rows.enumerated() { for (c, t) in row.enumerated() { s.text(t, x: 60 + 150 * Double(c), y: 114 + 20 * Double(r), bold: r == 0) } }
            return s
        }
        #expect(outline(sheet(0, [["City", "People"], ["Rome", "3"]]), sheet(1, [["City", "People"], ["Oslo", "1"]])) == ["th City|People/Rome|3/Oslo|1"])
    }

    @Test func removesHeadersAndPageNumbers() {
        let sheets = (0..<4).map { n -> Sheet in
            var s = Sheet(n)
            s.text("Yearly report", x: 50, y: 30, size: 8)
            s.column("Page body \(["one", "two", "three", "four"][n]) " + words + "end.", x: 50, y: 100, width: 500)
            s.text("Page \(n + 1) of 4", x: 270, y: 780, size: 8)
            return s
        }
        let r = LayoutAnalyzer.analyze(sheets.map(\.page))
        #expect(r.removedFurniture)
        #expect(r.document().blocks.count == 4)
        #expect(r.pages[1].furniture.map(\.text) == ["Yearly report", "Page 2 of 4"])
        let kept = LayoutAnalyzer.analyze(sheets.map(\.page), options: .init(removeFurniture: false))
        #expect(outline(kept.document()).filter { $0.contains("Yearly report") }.count == 4)
    }

    @Test func keepsStylesAndLinks() {
        var s = Sheet()
        s.text("Some ", x: 50, y: 100); s.text("bold", x: 75, y: 100, bold: true); s.text(" and ", x: 95, y: 100); s.text("site", x: 120, y: 100, color: "#0000FF"); s.text(".", x: 140, y: 100)
        s.page.links = [LayoutLink(rect: LayoutRect(x: 118, y: 90, width: 23, height: 13), url: "https://example.com")]
        let d = LayoutAnalyzer.analyze([s.page]).document(detail: .init(styled: true))
        guard case let .paragraph(r, _)? = d.blocks.first else { Issue.record("no paragraph"); return }
        #expect(plain(r) == "Some bold and site.")
        #expect(r.first { $0.text == "bold" }?.bold == true)
        #expect(r.first { $0.link != nil }.map { [$0.text, $0.link, $0.color] } == ["site", "https://example.com", "#0000FF"])
    }

    @Test func attachesSmallRaisedText() {
        var s = Sheet()
        s.text("Water is H", x: 50, y: 100); s.text("2", x: 100, y: 102, size: 6); s.text("O and more", x: 103.2, y: 100)
        s.text("Note", x: 50, y: 112); s.text("12", x: 70, y: 108, size: 6)
        #expect(outline(s) == ["p Water is H₂O and more Note¹²"])
    }

    @Test func centersAndRightAligns() {
        var s = Sheet()
        s.column(words + words + words + "end.", x: 50, y: 100, width: 500)
        s.text("In the middle", x: 300 - Sheet.width("In the middle", 10) / 2, y: 200)
        s.text("At the right", x: 548 - Sheet.width("At the right", 10), y: 240)
        #expect(outline(s).suffix(2) == ["p.center In the middle", "p.right At the right"])
    }

    @Test func putsArabicInReadingOrder() {
        // On the page the first word is at the right, and each word's letters run from right to left.
        var s = Sheet()
        s.text(String("مرحبا".reversed()), x: 150, y: 100)
        s.text("Word", x: 120, y: 100)
        s.text(String("العالم".reversed()), x: 80, y: 100)
        #expect(outline(s).first?.hasSuffix("مرحبا Word العالم") == true)
    }

    @Test func readsSidewaysText() {
        var s = Sheet()
        s.text("Down the side it goes", x: 100, y: 100, angle: 90)
        s.text("in two lines of text", x: 88, y: 100, angle: 90)
        #expect(outline(s) == ["p Down the side it goes in two lines of text"])
    }

    @Test func dropsRepeatedWatermark() {
        let sheets = (0..<3).map { n -> Sheet in
            var s = Sheet(n)
            s.column("Body \(n) " + words, x: 50, y: 100, width: 500)
            s.text("DRAFT", x: 200, y: 300, size: 60, angle: 45)
            return s
        }
        #expect(!outline(LayoutAnalyzer.analyze(sheets.map(\.page)).document()).contains { $0.contains("DRAFT") })
        #expect(outline(sheets[0]).contains("p DRAFT"))
    }

    @Test func ordersPicturesWithText() {
        var s = Sheet()
        s.text("Above the picture.", x: 50, y: 100)
        s.page.images = [LayoutImage(id: "a", rect: LayoutRect(x: 50, y: 120, width: 200, height: 100)), LayoutImage(id: "gone", rect: LayoutRect(x: 50, y: 230, width: 200, height: 30))]
        s.text("Below the picture.", x: 50, y: 280)
        let d = LayoutAnalyzer.analyze([s.page]).document(images: ["a": Data([1])])
        #expect(outline(d) == ["p Above the picture.", "img a", "p Below the picture."])
        #expect(Array(d.images.keys) == ["a"])
    }

    @Test func reportsPagesWithoutText() {
        var s = Sheet(1)
        s.text("Hello", x: 50, y: 100)
        let r = LayoutAnalyzer.analyze([Sheet(0).page, s.page])
        #expect(r.pagesWithoutText == [0])
    }

    @Test func gridKeepsColumns() {
        var s = Sheet()
        s.text("Name", x: 50, y: 100); s.text("Total", x: 200, y: 100)
        s.text("Ann", x: 50, y: 112); s.text("5", x: 200, y: 112)
        s.text("End", x: 50, y: 148)
        let lines = LayoutText.grid(LayoutAnalyzer.analyze([s.page]).pages[0]).components(separatedBy: "\n")
        #expect(lines.count == 5)
        #expect(lines[0] == "Name" + String(repeating: " ", count: 26) + "Total")
        #expect(lines[1] == "Ann" + String(repeating: " ", count: 27) + "5")
        #expect(lines[4] == "End")
    }

    @Test func xmlIsWellFormed() throws {
        var s = Sheet()
        s.text("Fish & \"chips\" <b>\u{1}", x: 50, y: 100, bold: true)
        s.grid(x: [50, 200, 350], y: [120, 140, 160])
        for (n, t) in ["a", "b", "c", "d"].enumerated() { s.text(t, x: 60 + 150 * Double(n % 2), y: 134 + 20 * Double(n / 2)) }
        let data = LayoutXML.write(LayoutAnalyzer.analyze([s.page]), title: "A < B", pageCount: 1)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("title=\"A &lt; B\""))
        #expect(text.contains(">Fish</word>") && text.contains(">&amp;</word>") && text.contains("&lt;b&gt;"))
        #expect(!text.contains("\u{1}"))
        #expect(text.contains("type=\"table\" columns=\"2\""))
        #expect(text.components(separatedBy: "<word ").count == text.components(separatedBy: "</word>").count)
    }

    @Test func exactPageHidesTextOverPicture() {
        var s = Sheet()
        s.text("Hello <you>", x: 50, y: 100)
        let page = LayoutAnalyzer.analyze([s.page]).pages[0]
        let html = ExactHTML.page(page, picture: Data([1, 2, 3]), mime: "image/png", links: [LayoutLink(rect: LayoutRect(x: 1, y: 2, width: 3, height: 4), url: "https://e.com/?a=1&b=2")])
        #expect(html.contains("data:image/png;base64,AQID"))
        #expect(html.contains(">Hello </text>") && html.contains(">&lt;you&gt;</text>"))
        #expect(html.contains("href=\"https://e.com/?a=1&amp;b=2\""))
        #expect(ExactHTML.head(title: "T", language: "en").contains("fill:transparent"))
    }

    @Test func survivesOddInput() {
        #expect(LayoutAnalyzer.analyze([]).document().blocks.isEmpty)
        var s = Sheet(0, width: 1, height: 1)
        s.text("x", x: -500, y: 9000, size: 0.01)
        s.page.rules = [LayoutRule(x0: 0, y0: 0, x1: 0, y1: 0)]
        _ = LayoutAnalyzer.analyze([s.page])
    }

    @Test func largeTitlesOnEveryPageStay() {
        let sheets = (0..<3).map { n -> LayoutPage in
            var s = Sheet(n)
            s.text("Yearly report", x: 60, y: 30, size: 8)
            s.text("Chapter \(n + 1)", x: 60, y: 90, size: 24)
            s.column("Some words that make up the body of the page and go on for a while so the usual size is clear.", x: 60, y: 200, width: 300)
            return s.page
        }
        let r = LayoutAnalyzer.analyze(sheets)
        #expect(r.pages.map { $0.blocks.first?.text ?? "" } == ["Chapter 1", "Chapter 2", "Chapter 3"])
        #expect(r.pages.allSatisfy { $0.furniture.map(\.text) == ["Yearly report"] })
    }

    @Test func readingOrderKeepsEveryWord() {
        var s = Sheet()
        s.column(String(repeating: "left words here ", count: 30), x: 50, y: 100, width: 220)
        s.column(String(repeating: "right text there ", count: 30), x: 330, y: 100, width: 220)
        let page = LayoutAnalyzer.analyze([s.page]).pages[0]
        #expect(page.readingLines.count == 2 * page.allLines.count)
        #expect(page.readingLines.first?.text.contains("right") == false)
        #expect(page.readingLines.flatMap(\.words).count == page.allLines.flatMap(\.words).count)
    }
}
