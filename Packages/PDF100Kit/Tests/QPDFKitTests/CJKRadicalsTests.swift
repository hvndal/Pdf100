import Foundation
import Testing
@testable import QPDFKit

@Suite struct CJKRadicalsTests {
    /// A page set in a font that calls its letters by their radicals. "a" to "f" show 山田日本 川.
    private func page(_ content: String, setUp: (QPDFDocument, PDFObject) throws -> Void = { _, _ in }) throws -> QPDFDocument {
        try onePage(content) { d, page in
            let font = try d.parse("<< /Type /Font /Subtype /TrueType /BaseFont /Mincho /Encoding /WinAnsiEncoding /FirstChar 97 /Widths [1000 1000 1000 1000 500 1000] >>")
            let map = "1 begincodespacerange <00> <FF> endcodespacerange 6 beginbfchar <61> <2F2D> <62> <2F65> <63> <2F47> <64> <672C> <65> <0020> <66> <5DDD> endbfchar"
            font["/ToUnicode"] = d.makeIndirect(d.newStream(Data(map.utf8)))
            page["/Resources"]?["/Font"]?["/F3"] = d.makeIndirect(font)
            try setUp(d, page)
        }
    }

    @Test func everyRadicalOfTheKangxiBlock() {
        for v in 0x2F00...0x2FD5 {
            guard let u = Unicode.Scalar(UInt32(v)) else { Issue.record("\(v)"); continue }
            #expect(String(CJKRadicals.fold(u)) == String(u).precomposedStringWithCompatibilityMapping, "\(String(v, radix: 16))")
        }
        #expect(CJKRadicals.fold("⽇⽉⼭⽥") == "日月山田")
    }
    @Test func theSupplement() {
        for (radical, plain) in [("\u{2E81}", "厂"), ("\u{2E85}", "亻"), ("\u{2E9F}", "母"), ("\u{2EA0}", "民"), ("\u{2EC4}", "西"), ("\u{2ED1}", "長"), ("\u{2ED8}", "青"), ("\u{2EE4}", "鬼"), ("\u{2EF2}", "亀"), ("\u{2EF3}", "龟")] {
            #expect(CJKRadicals.fold(radical) == plain, "\(radical)")
        }
        // Neither has an ordinary twin of the same length.
        for s in ["\u{2E80}", "\u{2E9A}", "\u{2E87}", "\u{2ECA}"] { #expect(CJKRadicals.fold(s) == s) }
    }
    @Test func nothingElseChangesAndPlacesStay() {
        let kept = "Zoë ﬁne ＡＢ１ ｱ ㈱ ① \u{1F600} e\u{301} 日本 \u{2FF0}\u{2E7F}\u{2EF4}\u{2FD6}"
        #expect(Array(CJKRadicals.fold(kept).utf16) == Array(kept.utf16))
        #expect(CJKRadicals.fold("黒戸户") == "黒戸户")
        for v in UInt32(0x2E80)...0x2FD5 { if let u = Unicode.Scalar(v) { #expect(String(CJKRadicals.fold(u)).utf16.count == 1) } }
    }
    @Test func findsWordsInTheTextOfAPage() {
        func found(_ w: String, _ t: String) -> [String] { CJKRadicals.ranges(of: w, in: t).map { (t as NSString).substring(with: $0) } }
        #expect(found("山田", "\u{1F600} ⼭⽥ and 山⽥") == ["⼭⽥", "山⽥"])
        #expect(found("⼭⽥", "山田") == ["山田"])
        #expect(found("山田", "氏名 ⼭\n⽥太郎") == ["⼭\n⽥"])
        #expect(found("zoe 山田", "ZOË\n⼭⽥") == ["ZOË\n⼭⽥"])
        #expect(found("山田 太郎", "氏名 ⼭⽥\n太郎 ⼭⽥ 太郎") == ["⼭⽥\n太郎", "⼭⽥ 太郎"])
        // In Japanese fonts these two radicals have the shapes of 戸 and 黒, in others those of 戶 or 户 and 黑.
        #expect(found("神戸 黒田", "神⼾ ⿊⽥") == ["神⼾ ⿊⽥"] && found("用户", "⽤⼾") == ["⽤⼾"] && found("黑", "⿊") == ["⿊"])
        #expect(found("山田", "⼭ ⽥").isEmpty && found(" ", "a b").isEmpty && found("山", "").isEmpty)
    }

    @Test func pagesReadAsOrdinaryCharacters() throws {
        let doc = try page("BT /F3 12 Tf 72 700 Td (abecd) Tj ET")
        let line = try #require(try PageContent(document: doc, page: 0).lines().first)
        #expect(line.text == "山田 日本" && line.map.count == line.text.unicodeScalars.count)
    }
    @Test func replacingUsesTheLettersTheFontHas() throws {
        let doc = try page("BT /F3 12 Tf 72 700 Td (abecd) Tj ET")
        let c = try PageContent(document: doc, page: 0), e = TextEditor(c, donor: { _, _ in nil })
        try e.replace(c.lines()[0], with: "日田 山本")
        e.apply(); try c.commit()
        #expect(!e.usedSubstitute)
        #expect(try lineTexts(reopened(doc)) == ["日田 山本"])
        // Typed or pasted, the radical works as well.
        let font = try #require(c.glyphs.first).font
        #expect(font.code(for: "\u{2F2D}") == font.code(for: "山") && font.code(for: "山")?.value == 0x61)
    }
    @Test func redactingFindsCopiesInEitherSpelling() throws {
        for title in ["山田 日本", "\u{2F2D}\u{2F65} \u{2F47}本"] {
            let doc = try page("BT /F3 12 Tf 72 700 Td (abecd) Tj ET")
            doc.setInfo("Title", title)
            let box = ContentRect(left: 60, bottom: 690, right: 400, top: 720)
            let result = try LeakTests().redact(doc, box)
            #expect(result.outcome == .edited && result.counts.properties == 1, "\(title)")
            #expect(try reopened(doc).info("Title") == nil)
        }
        #expect(RemovedText(["氏名：\u{2F2D}\u{2F65}"]).isQuoted(in: "山田様") && RemovedText([], exact: ["山田"]).isQuoted(in: "\u{2F2D}\u{2F65}様"))
        #expect(RemovedText([], exact: ["黒田"]).isQuoted(in: "\u{2FCA}\u{2F65}様") && RemovedText(["神\u{2F3E}"]).isQuoted(in: "神戸"))
        #expect(!RemovedText(["\u{2F2D}\u{2F65}"]).isQuoted(in: "\u{2F2D}\u{2F47}"))
    }
}
