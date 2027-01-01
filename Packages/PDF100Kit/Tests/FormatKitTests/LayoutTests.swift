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

    /// Draws a line as it looks on the page. The parts come in reading order, and the ones from right to left are marked.
    private func drawn(_ parts: [(String, rtl: Bool)]) -> String { parts.reversed().map { $0.rtl ? String($0.0.reversed()) : $0.0 }.joined() }

    @Test func keepsNumbersInRightToLeftText() {
        let lines: [[(String, rtl: Bool)]] = [
            [("הסכום הועלה מ-", true), ("4,500", false), (" ל-", true), ("6,250.75", false), (" בחודש.", true)],
            [("הפגישה תתקיים ב-", true), ("10:30", false), (" ותסתיים ב-", true), ("12:00", false), (".", true)],
            [("שער הריבית ירד ל-", true), ("3.5%", false), (" בשנה.", true)],
            [("התשלום חל מ-", true), ("01/05/2026", false), (" ועד ", true), ("30/04/2027", false), (", טלפון ", true), ("054-1234567", false), (".", true)],
            [("דואר: ", true), ("sara@example.com", false), (".", true)],
            [("המחיר הוא ", true), ("$1,200", false), (" או ", true), ("500", false), (" ₪.", true)],
            [("וגם ב-", true), ("Adobe Reader 5.0", false), (", ואז ב-", true), ("Windows 11", false), (".", true)],
            [("ارتفع المبلغ من ", true), ("4,500", false), (" إلى ", true), ("6,250.75", false), (" ريال.", true)],
            [("بتاريخ", true), ("03/04/2026", false), ("م", true)],
        ]
        for l in lines {
            var s = Sheet()
            s.text(drawn(l), x: 100, y: 100)
            #expect(outline(s) == ["p.right " + l.map(\.0).joined()])
        }
    }

    @Test func readsRightToLeftSentencesInParagraphsThatArent() {
        // The full stop ends up on the right there, and the number before it on the left.
        var s = Sheet()
        s.text("12 " + String("הפגישה תתקיים ברחוב הרצל".reversed()) + ".", x: 50, y: 100)
        s.text(")" + String("עד מחר".reversed()) + "( " + String("נא לאשר הגעה".reversed()) + ".", x: 50, y: 130)
        s.text(String("זה הטקסט הראשון".reversed()) + " ," + String("שלום לכולם".reversed()) + ".", x: 50, y: 160)
        let o = outline(s)
        #expect(o.count == 3 && o[0].hasSuffix("הפגישה תתקיים ברחוב הרצל 12.") && o[1].hasSuffix("נא לאשר הגעה (עד מחר).") && o[2].hasSuffix("שלום לכולם, זה הטקסט הראשון."), "\(o)")
    }

    @Test func findsOutWhichBracketWasMeant() {
        // Some files name the bracket that was typed, others the one that is seen.
        for brackets in ["()", ")("] {
            var s = Sheet()
            let (open, close) = (String(brackets.prefix(1)), String(brackets.suffix(1)))
            s.text(drawn([("הצדדים ", true), (open, true), ("להלן", true), (close, true), (" הסכימו", true)]), x: 100, y: 100)
            #expect(outline(s) == ["p.right הצדדים (להלן) הסכימו"])
        }
        var s = Sheet()
        // In a line from left to right the brackets stand as they are typed.
        s.text("The word (" + String("שלום".reversed()) + ") means peace in English.", x: 100, y: 100)
        #expect(outline(s) == ["p The word (שלום) means peace in English."])
    }

    @Test func readsRightToLeftLists() {
        var s = Sheet()
        s.text(String("הסכם שכירות לדירה בעיר".reversed()), x: 390, y: 100)
        for (n, text) in ["סעיף ראשון בהסכם", "סעיף שני בהסכם", "סעיף שלישי בהסכם"].enumerated() {
            let y = 130 + 12 * Double(n)
            s.text("." + String(n + 1), x: 480, y: y)
            s.text(String(text.reversed()), x: 462 - Sheet.width(text, 10), y: y)
        }
        #expect(outline(s) == ["p.right הסכם שכירות לדירה בעיר", "ol0 סעיף ראשון בהסכם", "ol0 סעיף שני בהסכם", "ol0 סעיף שלישי בהסכם"])
    }

    @Test func rightToLeftTablesStartOnTheRight() {
        var s = Sheet()
        s.grid(x: [100, 200, 300, 400], y: [100, 120, 140])
        for (x, text) in [(110.0, "מחיר"), (210, "כמות"), (310, "פריט")] { s.text(String(text.reversed()), x: x, y: 114, bold: true) }
        for (x, text) in [(110.0, "450.00"), (210, "2"), (310, String("שולחן".reversed()))] { s.text(text, x: x, y: 134) }
        #expect(outline(s) == ["th פריט|כמות|מחיר/שולחן|2|450.00"])
        #expect(LayoutAnalyzer.analyze([s.page]).tableCells().first?.rows == [["פריט", "כמות", "מחיר"], ["שולחן", "2", "450.00"]])
    }

    @Test func keepsTableRowsThatLookAlike() {
        // Every row differs from the others only in its numbers, and the last one of each page is the same everywhere.
        let sheets = (0..<4).map { n -> Sheet in
            var s = Sheet(n)
            s.text("Hours of J. Smith", x: 50, y: 30, size: 8)
            s.text("Page \(n + 1) of 4", x: 500, y: 785, size: 8)
            for (x, t) in [(50.0, "Date"), (200, "Name"), (350, "Start"), (450, "Hours")] { s.text(t, x: x, y: 50, bold: true) }
            for r in 0..<50 {
                let y = 64 + Double(r) * 14, last = r == 49
                for (x, t) in [(50.0, last ? "01.01.2026" : "\(10 + r % 20).0\(n + 1).2026"), (200, "J. Smith"), (350, last ? "08:00" : "08:\(10 + r)"), (450, last ? "8.00" : "8.\(10 + r)")] { s.text(t, x: x, y: y) }
            }
            return s
        }
        let result = LayoutAnalyzer.analyze(sheets.map(\.page)), tables = result.tableCells()
        #expect(tables.count == 1 && tables.first?.rows.count == 201)
        #expect(tables.first?.rows.first == ["Date", "Name", "Start", "Hours"])
        #expect(tables.first?.rows.filter { $0.first == "01.01.2026" }.count == 4)
        #expect(result.removedFurniture && !outline(result.document()).joined().contains("Page 2"))
    }

    @Test func numberedTitlesStayAndPageNumbersGo() {
        let sheets = (0..<4).map { n -> Sheet in
            var s = Sheet(n)
            s.text("Week \(n + 1)", x: 50, y: 60)
            s.column("Body \(n) " + words, x: 50, y: 100, width: 500)
            s.text("Training plan \(n + 1)", x: 50, y: 780, size: 8)
            return s
        }
        let text = outline(LayoutAnalyzer.analyze(sheets.map(\.page)).document()).joined(separator: "\n")
        for n in 1...4 { #expect(text.contains("Week \(n)") && !text.contains("plan \(n)")) }
    }

    @Test func keepsShortLinesApart() {
        var s = Sheet()
        for (n, l) in ["ACME Ltd", "Customer Services", "PO Box 99", "Leeds LS1 4DY"].enumerated() { s.text(l, x: 50, y: 80 + 12 * Double(n)) }
        for (n, l) in ["Roses are red,", "Violets are blue,", "Sugar is sweet,", "And so are you."].enumerated() { s.text(l, x: 50, y: 160 + 12 * Double(n)) }
        // A paragraph in a narrow column is not a list of short lines.
        let story = "The river runs past the old mill and on to the sea, where boats wait for the tide and the wind."
        s.column(story, x: 50, y: 240, width: 180)
        #expect(outline(s) == ["p ACME Ltd\nCustomer Services\nPO Box 99\nLeeds LS1 4DY", "p Roses are red,\nViolets are blue,\nSugar is sweet,\nAnd so are you.", "p " + story])
        // On a slide every one of them has its own box, or they would run on.
        let r = LayoutAnalyzer.analyze([s.page])
        #expect(LayoutSlides(r).boxes(r.pages[0]).boxes.count == 9)
    }

    @Test func largeSumStaysInItsTable() {
        var s = Sheet()
        for (n, r) in [["Work", "Hours", "Amount"], ["Sign", "14", "90.00"], ["Menu", "9", "65.00"], ["Photos", "5", "75.00"]].enumerated() {
            for (x, t) in zip([50.0, 250, 400], r) { s.text(t, x: x, y: 100 + 18 * Double(n)) }
        }
        s.text("Total", x: 50, y: 172)
        s.text("230.00", x: 388, y: 175, size: 13, bold: true)
        #expect(LayoutAnalyzer.analyze([s.page]).tableCells().first?.rows.joined().contains("230.00") == true)
    }

    @Test func headingAboveTableIsNotPartOfIt() {
        var s = Sheet()
        s.column(String(repeating: words, count: 2), x: 50, y: 60, width: 500)
        s.text("Condition of the home", x: 50, y: 130, size: 13, bold: true)
        for (n, r) in [["Room", "State"], ["Kitchen", "Good"], ["Bath", "Fair"], ["Hall", "Good"]].enumerated() {
            s.text(r[0], x: 50, y: 150 + 16 * Double(n)); s.text(r[1], x: 250, y: 150 + 16 * Double(n))
        }
        let o = outline(s)
        #expect(o.contains { $0.hasPrefix("h") && $0.hasSuffix("Condition of the home") })
        #expect(o.last?.hasSuffix("Room|State/Kitchen|Good/Bath|Fair/Hall|Good") == true)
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

    @Test func sameFileGivesTheSameResult() {
        // As much text lies on its side as stands upright.
        var s = Sheet()
        s.text("Front page", x: 50, y: 100)
        s.text("Other side", x: 400, y: 300, angle: 90)
        let all = (0..<20).map { _ in LayoutAnalyzer.analyze([s.page]).pages[0].blocks.map(\.text) }
        #expect(Set(all).count == 1 && all[0].first == "Front page", "\(Set(all))")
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

    @Test func gridReadsRightToLeftWordsInOrder() {
        var s = Sheet()
        s.text("Say " + String("שלום עולם".reversed()) + " to the world", x: 50, y: 100)
        s.text(String("מחיר".reversed()), x: 200, y: 130); s.text(String("פריט".reversed()), x: 400, y: 130)
        let lines = LayoutText.grid(LayoutAnalyzer.analyze([s.page]).pages[0]).components(separatedBy: "\n").filter { !$0.isEmpty }
        #expect(lines == ["Say שלום עולם to the world", "פריט מחיר"])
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

    /// Every chapter can have a section with the same name at the top of a page.
    @Test(arguments: [(14.0, false, 21.0), (10.0, true, 18.0), (14.0, false, 45.0)]) func repeatedHeadingsStay(_ size: Double, _ bold: Bool, _ gap: Double) {
        let sheets = (0..<9).map { n -> LayoutPage in
            var s = Sheet(n)
            s.text("Yearly report", x: 50, y: 30, size: 8)
            if n % 2 == 0, n > 0 { s.text("What we measured", x: 50, y: 80, size: size, bold: bold) }
            s.column("Page \(Character(UnicodeScalar(97 + UInt8(n)))) " + words + "end.", x: 50, y: 80 + gap, width: 500)
            s.text("The river", x: 50, y: 780, size: 8); s.text("\(n + 1)", x: 545, y: 780, size: 8)
            return s.page
        }
        let r = LayoutAnalyzer.analyze(sheets)
        #expect(outline(r.document()).filter { $0.hasPrefix("h") } == [String](repeating: "h1 What we measured", count: 4))
        #expect(r.pages.allSatisfy { $0.furniture.map(\.text) == ["Yearly report", "The river \($0.index + 1)"] })
    }

    /// A bold name over a small address is the head of every page, not a heading.
    @Test func boldPageHeadersGo() {
        let sheets = (0..<4).map { n -> LayoutPage in
            var s = Sheet(n)
            s.text("Northlight Studio", x: 50, y: 30, size: 12, bold: true); s.text("27 Harbor Row", x: 50, y: 42, size: 8)
            s.column("Page \(Character(UnicodeScalar(97 + UInt8(n)))) " + words + "end.", x: 50, y: 90, width: 500)
            return s.page
        }
        #expect(LayoutAnalyzer.analyze(sheets).pages.allSatisfy { $0.furniture.map(\.text) == ["Northlight Studio", "27 Harbor Row"] })
    }

    @Test func namesUnderSignatureLinesStayApart() {
        var s = Sheet()
        s.column(words + "end.", x: 50, y: 100, width: 500)
        s.page.rules = [LayoutRule(x0: 50, y0: 235, x1: 250, y1: 235), LayoutRule(x0: 310, y0: 235, x1: 550, y1: 235)]
        s.text("Maya Ellison, tenant", x: 50, y: 252); s.text("For Juniper Property Co.", x: 310, y: 252)
        let r = LayoutAnalyzer.analyze([s.page])
        #expect(outline(r.document()).suffix(2) == ["p Maya Ellison, tenant", "p For Juniper Property Co."])
        // Word and RTF also get the lines to sign on.
        func line(_ length: Int) -> String { "p " + String(repeating: "_", count: length) }
        let signed: [String] = [line(35), "p Maya Ellison, tenant", line(42), "p For Juniper Property Co."]
        let end = Array(outline(r.document(detail: .init(styled: true, pageBreaks: true))).suffix(4))
        #expect(end == signed)
        #expect(LayoutSlides(r).boxes(r.pages[0]).boxes.suffix(2).map { $0.x.rounded() } == [50, 310])
    }

    /// A number stays with its label, and a sentence with a blank stays whole. On a slide each part has its own place.
    @Test(arguments: [("Total", "$45.00"), ("Mill Lane", "57 dB"), ("Signed in", "on this day"), ("Date:", "Monday")]) func partsOfOneLineStayTogether(_ a: String, _ b: String) {
        var s = Sheet()
        s.text(a, x: 50, y: 100); s.text(b, x: 300, y: 100)
        let r = LayoutAnalyzer.analyze([s.page])
        #expect(outline(r.document()) == ["p \(a) \(b)"])
        #expect(LayoutSlides(r).boxes(r.pages[0]).boxes.map { $0.x.rounded() } == [50, 300])
    }

    @Test func unevenTableHeadingsStayWhole() {
        var s = Sheet()
        for (text, x) in [("Month", 50.0), ("Rent", 100), ("Updated", 300)] { s.text(text, x: x, y: 100, bold: true) }
        #expect(outline(s) == ["p Month Rent Updated"])
    }

    @Test func rightToLeftNamesComeInOrder() {
        var h = Sheet()
        h.text("המשכיר", x: 500, y: 100); h.text("השוכר", x: 100, y: 100)
        h.page.glyphs = h.page.glyphs.map { g in var g = g; g.x = (g.x < 400 ? 230 : 1030) - g.x; return g }
        #expect(outline(h).map { String($0.split(separator: " ").last ?? "") } == ["המשכיר", "השוכר"])
    }

    @Test func chaptersStartOnANewPage() {
        var cover = Sheet(), one = Sheet(1), two = Sheet(2)
        cover.text("The river", x: 50, y: 200, size: 40)
        cover.page.images = [LayoutImage(id: "a", rect: LayoutRect(x: 50, y: 400, width: 400, height: 350))]
        one.text("Chapter 1", x: 50, y: 60, size: 8); one.text("Before the trucks", x: 50, y: 95, size: 24)
        one.column(String(repeating: words, count: 30) + "end.", x: 50, y: 130, width: 500)
        two.text("The end.", x: 50, y: 60); two.text("Notes", x: 50, y: 95, size: 12)
        two.column(words + "end.", x: 50, y: 130, width: 500)
        let d = LayoutAnalyzer.analyze([cover.page, one.page, two.page]).document(images: ["a": Data([1])], detail: .init(styled: true, pageBreaks: true))
        #expect(outline(d).filter { $0 == "break" || $0.count < 30 } == ["h1 The river", "img a", "break", "p Chapter 1", "h2 Before the trucks", "p The end.", "h3 Notes"])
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
