import Foundation
import Testing
@testable import QPDFKit

/// Names are bytes. Older programs wrote them in whatever code page the computer used.
@Suite struct NameTests {
    /// Two pages that share a font and a picture whose names are no valid UTF-8.
    private func file() throws -> QPDFDocument {
        var bytes = Data("%PDF-1.4\n".utf8)
        let odd = "/F\u{1}", picture = "/Im#201"
        let text = { (s: String) in "q BT \(odd) 12 Tf 72 700 Td (\(s)) Tj ET Q q 10 0 0 10 300 300 cm \(picture) Do Q" }
        let parts = [
            "<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] /MediaBox [0 0 612 792] /Resources << /Font << \(odd) 5 0 R >> /XObject << \(picture) 6 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /Contents 7 0 R >>", "<< /Type /Page /Parent 2 0 R /Contents 8 0 R >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\nA\nendstream",
            "<< /Length \(text("Hello secret end").utf8.count) >>\nstream\n\(text("Hello secret end"))\nendstream", "<< /Length \(text("Second page").utf8.count) >>\nstream\n\(text("Second page"))\nendstream"]
        for (i, p) in parts.enumerated() { bytes += Data("\(i + 1) 0 obj\n\(p)\nendobj\n".utf8) }
        bytes += Data("trailer << /Root 1 0 R /Size 9 >>\nstartxref\n0\n%%EOF\n".utf8)
        return try QPDFDocument(data: Data(bytes.map { $0 == 1 ? 0xCB : $0 }))
    }
    @Test func bytesSurvive() {
        for b in [Array("/F1".utf8), [0x2F, 0xCB, 0xCE], Array("/Größe 日".utf8), [0x2F, 0xFF, 0x41, 0xC3]] { #expect(PDFName.bytes(PDFName.text(b)) == b) }
        #expect(PDFName.text([0x2F, 0xCB]) != PDFName.text([0x2F, 0xCC]))
        #expect(PDFName.readable(PDFName.text([0x2F, 0x46, 0xFC, 0x72])) == "/Für" && PDFName.readable("/Ja") == "/Ja")
    }
    @Test func redactingKeepsTheFontOfAllPages() throws {
        let doc = try file(), c = try PageContent(document: doc, page: 0), from = c.glyphs[6], to = c.glyphs[11]
        #expect(c.images.count == 1)
        _ = try LeakTests().redact(doc, ContentRect(left: from.box.left + 0.5, bottom: 690, right: to.box.right - 0.5, top: 715))
        let again = try reopened(doc)
        #expect(try lineTexts(again).first?.hasPrefix("Hello") == true && lineTexts(again).joined().contains("secret") == false)
        #expect(try lineTexts(again, page: 1) == ["Second page"])
        for i in 0..<2 {
            let c = try PageContent(document: again, page: i)
            #expect(c.glyphs.allSatisfy { $0.font.baseName == "Helvetica" } && c.images.first?.object != nil, "\(i)")
        }
    }
    @Test func radioAnswersCanBeRead() throws {
        let doc = try file()
        let off = doc.newStream(Data()), looks = doc.newDictionary()
        looks[PDFName.text([0x2F, 0x46, 0xFC, 0x72])] = doc.makeIndirect(off); looks["/Off"] = doc.makeIndirect(off)
        let w = doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Widget /FT /Btn /Ff 32768 /T (Vote) /Rect [10 10 20 20] /AP << >> >>"))
        w["/AP"]?["/N"] = looks
        doc.page(0)["/Annots"] = doc.newArray([w])
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray([w])])
        let field = try #require(PDFForm(reopened(doc)).fields.first)
        #expect(field.kind == .radio(["Für"]), "\(field.kind)")
    }
}
