import Foundation
import Testing
@testable import QPDFKit

/// Fields before they become part of the page.
@Suite struct FormPictureTests {
    /// One text field whose picture says `drawn`, or that has none.
    private func text(_ value: String, drawn: String?, flags: Int = 0, stale: Bool) throws -> QPDFDocument {
        let doc = try onePage("")
        let w = doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Widget /F 4 /FT /Tx /T (a) /Ff \(flags) /Rect [100 400 300 480] /DA (/Helv 12 Tf 0 g) >>"))
        w["/V"] = doc.newString(value)
        if let drawn {
            let look = doc.newStream(Data(drawn.utf8))
            look["/Type"] = doc.newName("XObject"); look["/Subtype"] = doc.newName("Form"); look["/BBox"] = doc.newArray(numbers: [0, 0, 200, 80])
            look["/Resources"] = try doc.parse("<< /Font << /Helv << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> >>")
            w["/AP"] = doc.newDictionary(["/N": doc.makeIndirect(look)])
        }
        doc.page(0)["/Annots"] = doc.newArray([w])
        let form = try doc.parse("<< /NeedAppearances \(stale) >>")
        form["/Fields"] = doc.newArray([w])
        doc.root["/AcroForm"] = form
        return doc
    }
    /// The lines on the page once the form is gone.
    private func flat(_ doc: QPDFDocument) throws -> (lines: [String], missing: String) {
        let s = setter(doc)
        try PDFForm(doc).completePictures(setter: s)
        #expect(doc.root["/AcroForm"]?["/NeedAppearances"] == nil)
        try doc.flattenAnnotations()
        return (try PageContent(document: reopened(doc), page: 0).lines().map(\.text), s.missing)
    }

    @Test func rightPicturesStayAndOldOnesDoNot() throws {
        let look = "/Tx BMC BT /Helv 12 Tf 2 60 Td (First line) Tj 0 -14 Td (Second line) Tj ET 1 0 0 RG 0 0 9 9 re S EMC"
        let right = try text("First line\rSecond line", drawn: look, flags: 4096, stale: true)
        #expect(try flat(right).lines == ["First line", "Second line"])
        #expect(try PageContent(document: reopened(right), page: 0).paths.contains { $0.stroke == [1, 0, 0] })
        let old = try text("New\nvalue", drawn: look, flags: 4096, stale: true)
        #expect(try flat(old).lines == ["New", "value"])
        // Without the hint that pictures are out of date, the file's own ones count.
        #expect(try flat(text("New", drawn: look, stale: false)).lines == ["First line", "Second line"])
        #expect(try flat(text("", drawn: look, stale: true)).lines == [])
    }
    @Test func valuesWithoutAPictureGetOne() throws {
        for stale in [false, true] { #expect(try flat(text("Zürich", drawn: nil, stale: stale)).lines == ["Zürich"]) }
        let lost = try flat(text("An漢a", drawn: nil, stale: false))
        #expect(lost.lines == ["Ana"] && lost.missing == "漢")
    }
    @Test func boxesFollowTheirValue() throws {
        let doc = try onePage("")
        func box(_ entries: String) throws -> PDFObject { doc.makeIndirect(try doc.parse("<< /Type /Annot /Subtype /Widget /F 4 /FT /Btn /Rect [10 10 30 30] /MK << /BC [0] >> \(entries) >>")) }
        let looks = "/AP << /N << /On << >> /Off << >> >> >>"
        let all = [try box("/T (a) /V /On /AS /Off \(looks)"), try box("/T (b) /V /Off /AS /On \(looks)"), try box("/T (c) /V /Yes"), try box("/T (d) /V /Off")]
        doc.page(0)["/Annots"] = doc.newArray(all)
        let form = try doc.parse("<< /NeedAppearances true >>")
        form["/Fields"] = doc.newArray(all)
        doc.root["/AcroForm"] = form
        try PDFForm(doc).completePictures(setter: setter(doc))
        #expect(all.map { $0["/AS"]?.name } == ["/On", "/Off", "/Yes", "/Off"])
        #expect(all[2...].allSatisfy { $0["/AP"]?["/N"]?["/Yes"]?.isStream == true })
    }
}
