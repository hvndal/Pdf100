import Foundation
import Testing
@testable import QPDFKit

@Suite struct ReadingOrderTests {
    /// A page whose letters "a" to "e" show ד ו כ ה ן and "f" and "g" two Arabic shapes. All are printed from left to right, as on every page.
    private func page(_ content: String) throws -> QPDFDocument {
        try onePage(content) { d, page in
            let font = try d.parse("<< /Type /Font /Subtype /TrueType /BaseFont /David /Encoding /WinAnsiEncoding /FirstChar 32 /Widths [\(Array(repeating: "500", count: 91).joined(separator: " "))] >>")
            let map = "1 begincodespacerange <00> <FF> endcodespacerange 7 beginbfchar <61> <05D3> <62> <05D5> <63> <05DB> <64> <05D4> <65> <05DF> <66> <FE91> <67> <FEF2> endbfchar"
            font["/ToUnicode"] = d.makeIndirect(d.newStream(Data(map.utf8)))
            page["/Resources"]?["/Font"]?["/F3"] = d.makeIndirect(font)
        }
    }

    @Test func hebrewReadsFromTheRight() throws {
        let doc = try page("BT /F3 12 Tf 72 700 Td (03-12 :edc aba) Tj 0 -20 Td (ID 7 edc aba OK 12) Tj ET")
        let c = try PageContent(document: doc, page: 0), lines = c.lines()
        #expect(lines.map(\.text) == ["דוד כהן: 03-12", "ID 7 דוד כהן OK 12"])
        #expect(lines[0].startsRight && !lines[1].startsRight)
        // The letters still know where they stand.
        for l in lines { #expect(zip(l.map, l.text.unicodeScalars).allSatisfy { g, u in g < 0 || c.glyphs[g].text?.unicodeScalars.contains(u) == true }) }
        #expect(lines[0].map.first == 13)
    }
    @Test func arabicShapesAreOrdinaryLetters() throws {
        #expect(try lineTexts(page("BT /F3 12 Tf 72 700 Td (gf) Tj ET")) == ["بي"])
        #expect(ReadingOrder.letters("\u{FB01}ne \u{FEFB} \u{FB2A} ＡＢ") == "fine لا שׁ ＡＢ")
    }
    @Test func thereAndBackAgain() {
        for s in ["דוד 12.03.2024 כהן", "client דוד כהן signed", "טלפון 03-1234567 או abc@x.com עד 5", "1,5 ק\"ג", "", "abc", "א b ג"] {
            let u = Array(s.unicodeScalars), right = ReadingOrder.startsRight(u), printed = ReadingOrder.turned(s, fromRight: right)
            #expect(ReadingOrder.turned(printed, fromRight: right) == s, "\(s)")
        }
        // A letter with its own accent stays one shape.
        #expect(ReadingOrder.turned(Array("\u{5D0}\u{5D1}\u{5B8}".unicodeScalars), owners: [0, 1, 1], fromRight: true) == [1, 2, 0])
    }
    /// Times and dates inside such a text stay readable.
    @Test func wordsAsPrinted() {
        let words: [(String, String)] = [("דוד", "ד ו ד"), ("ל-12:30", "1 2 : 3 0 - ל"), ("ב-03.12", "0 3 . 1 2 - ב"), ("(2026)ab", "a b ) 2 0 2 6 ("), ("שָׁב", "ב שָׁ"), ("", "")]
        for (word, want) in words { #expect(ReadingOrder.printed(word).joined(separator: " ") == want, "\(word)") }
    }
    /// The percent and currency signs of a number. They stay with it after Hebrew letters, but change sides after Arabic ones, and so do the parts of a phone number.
    @Test func signsStandWhereTheyArePrinted() {
        let lines = [
            ("הנחה 50% היום", "םויה 50% החנה"), ("המחיר $1,200 או 500 ₪", "₪ 500 וא $1,200 ריחמה"), ("מחיר ₪50, עוד 20%.", ".20% דוע ,₪50 ריחמ"), ("חצי 50%-60% מהם", "םהמ 60%-50% יצח"), ("הנחה %% 5", "5 %% החנה"),
            ("هاتف 054-1234567", "1234567-054 فتاه"), ("خصم 50% فقط", "طقف %50 مصخ"), ("من 12/03/2024 حتى 1,5", "1,5 ىتح 12/03/2024 نم"), ("رقم +972 هنا", "انه 972+ مقر"),
        ]
        for (read, printed) in lines {
            #expect(ReadingOrder.turned(read, fromRight: true) == printed, "\(read)")
            #expect(ReadingOrder.turned(printed, fromRight: true) == read, "\(read)")
        }
        #expect(ReadingOrder.turned("Sale: " + "םויה 50% החנה" + " only", fromRight: false) == "Sale: הנחה 50% היום only")
    }
    @Test func redactingFindsTheNameElsewhere() throws {
        let doc = try page("BT /F3 12 Tf 72 700 Td (edc aba) Tj ET")
        doc.setInfo("Title", "חוזה דוד כהן")
        let result = try LeakTests().redact(doc, ContentRect(left: 60, bottom: 690, right: 400, top: 720))
        #expect(result.outcome == .edited && result.counts.properties == 1)
        #expect(try reopened(doc).info("Title") == nil)
    }
    @Test func pagesThatBecomePicturesStillTellTheirWords() throws {
        let c = try PageContent(document: page("BT /F3 12 Tf 72 700 Td (edc aba) Tj 0 -50 Td (ID) Tj ET"), page: 0)
        #expect(PageRedactor.text(of: c, in: [ContentRect(left: 60, bottom: 690, right: 400, top: 720)]) == ["דוד כהן"])
        #expect(PageRedactor.text(of: c, in: []).isEmpty)
    }
    @Test func editingKeepsTheRightEnd() throws {
        let doc = try page("BT /F3 12 Tf 172 700 Td (12 edc aba) Tj ET")
        let c = try PageContent(document: doc, page: 0), e = TextEditor(c, donor: { _, _ in nil }), right = c.glyphs[9].end.x
        try e.replace(c.lines()[0], with: "דוד כהן 3456")
        e.apply(); try c.commit()
        let after = try PageContent(document: reopened(doc), page: 0), line = after.lines()[0]
        #expect(line.text == "דוד כהן 3456" && !e.usedSubstitute)
        let end = try #require(after.glyphs.map(\.end.x).max()), start = try #require(after.glyphs.filter { $0.text != nil }.map(\.origin.x).min())
        #expect(abs(end - right) < 0.01 && abs(start - 160) < 0.01, "\(start) \(end) \(right)")
    }
    /// Letter by letter from the left, "דוד כהן" would come out backwards and Arabic letters would not join.
    @Test func theSystemSetsSuchText() throws {
        let doc = try page("BT /F3 12 Tf 72 700 Td (edc aba 1) Tj ET"), c = try PageContent(document: doc, page: 0), font = try #require(c.glyphs.first).font
        for (text, asks) in [("דוד כהן", true), ("بي", true), ("12", false)] {
            var asked: [String] = []
            let setter = TextSetter(doc, donor: { t, s in asked.append(t); return try StandardFont(doc, s).run("x").map { [$0] } })
            _ = try setter.line(text, font: font, style: ContentStyle(font))
            #expect(asked == (asks ? [text] : []), "\(text)")
        }
    }
}
