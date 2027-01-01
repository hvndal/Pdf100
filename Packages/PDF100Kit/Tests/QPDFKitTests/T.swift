import CQPDF
import Foundation
import Testing
@testable import QPDFKit

/// A document whose pages each show their own number.
func sample(pages: Int, prefix: String = "Page") throws -> QPDFDocument {
    let doc = QPDFDocument()
    let font = doc.makeIndirect(try doc.parse("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"))
    let base = QPDFDocument()
    for n in 1...pages {
        let page = base.newDictionary(["/Type": base.newName("Page"), "/MediaBox": base.newArray(numbers: [0, 0, 612, 792])])
        page["/Contents"] = base.newStream(Data("BT /F1 24 Tf 72 700 Td (\(prefix) \(n)) Tj ET".utf8))
        let f = base.copyForeign(font)
        page["/Resources"] = base.newDictionary(["/Font": base.newDictionary(["/F1": f])])
        _ = qpdf_add_page(base.q, base.q, base.makeIndirect(page).handle, 0)
    }
    try base.check()
    return try QPDFDocument(data: base.write())
}
func labels(_ data: Data, password: String? = nil) throws -> [String] {
    let doc = try QPDFDocument(data: data, password: password)
    return (0..<doc.pageCount).map { i in
        let text = String(decoding: doc.page(i).pageContent ?? Data(), as: UTF8.self)
        return String(text.split(separator: "(").last?.split(separator: ")").first ?? "")
    }
}

@Suite struct QPDFKitTests {
    @Test func linksRightVersion() { #expect(String(cString: qpdf_get_qpdf_version()) == "12.4.4") }

    @Test func roundTrip() throws {
        let data = try sample(pages: 3).write()
        #expect(try labels(data) == ["Page 1", "Page 2", "Page 3"])
    }
    @Test func reorderDuplicateDelete() throws {
        let doc = try sample(pages: 4)
        try doc.selectPages([3, 0, 0, 2])
        #expect(try labels(doc.write()) == ["Page 4", "Page 1", "Page 1", "Page 3"])
    }
    @Test func merge() throws {
        let a = try sample(pages: 2, prefix: "A"), b = try sample(pages: 2, prefix: "B")
        try a.insertPage(from: b, index: 1, at: 1)
        try a.insertPage(from: b, index: 0)
        #expect(try labels(a.write()) == ["A 1", "B 2", "A 2", "B 1"])
    }
    @Test func encryption() throws {
        var options = QPDFWriteOptions()
        var allowed = PDFPermissions(); allowed.copy = false
        options.encryption = .aes256(user: "open", owner: "own", permissions: allowed)
        let data = try sample(pages: 1).write(options)
        #expect(throws: QPDFError.self) { try QPDFDocument(data: data) }
        do { _ = try QPDFDocument(data: data, password: "nope"); Issue.record("opened") } catch let e as QPDFError { #expect(e.code == .wrongPassword) }
        let doc = try QPDFDocument(data: data, password: "open")
        #expect(doc.isEncrypted && !doc.permissions.copy && doc.permissions.print)
        #expect(doc.trailer["/Encrypt"]?["/R"]?.int == 6)
        let plain = try QPDFDocument(data: doc.write())
        #expect(!plain.isEncrypted)
    }
    /// Before 2008 a lock took the bytes of the password as the system stored them, not as UTF-8.
    @Test func oldLocksOpenWithAccents() throws {
        #expect(QPDFDocument.spellings("plain").count == 1 && QPDFDocument.spellings(nil).count == 1)
        let typed = "Müller€"
        for bytes: [UInt8] in [[77, 0xFC, 108, 108, 101, 114, 0xA0], [77, 0xFC, 108, 108, 101, 114, 0x80], Array(typed.utf8)] {
            let doc = try sample(pages: 1)
            qpdf_init_write_memory(doc.q)
            (bytes + [0]).withUnsafeBufferPointer { b in b.withMemoryRebound(to: CChar.self) { p in
                qpdf_set_r4_encryption_parameters_insecure(doc.q, p.baseAddress, "owner", 1, 1, 1, 1, 1, 1, qpdf_r3p_full, 1, 1)
            } }
            qpdf_write(doc.q)
            let data = Data(bytes: qpdf_get_buffer(doc.q), count: Int(qpdf_get_buffer_length(doc.q)))
            #expect(try labels(data, password: typed) == ["Page 1"], "\(bytes)")
            do { _ = try QPDFDocument(data: data, password: "Muller€"); Issue.record("opened") } catch let e as QPDFError { #expect(e.code == .wrongPassword) }
        }
    }
    /// Damaged files hold numbers of any size. Adding one to them must not end the app.
    @Test func hugeNumbers() throws {
        let most = "9223372036854775807", doc = try onePage("BT /F3 12 Tf 72 700 Td <00010002> Tj /F4 12 Tf (ab) Tj ET") { d, page in
            let fonts = page["/Resources"]?["/Font"]
            fonts?["/F3"] = try d.parse("<< /Type /Font /Subtype /Type0 /BaseFont /A /Encoding /Identity-V /DescendantFonts [<< /Type /Font /Subtype /CIDFontType2 /BaseFont /A /W [\(most) [500 600] 5 \(most) 300 -\(most) \(most) 200] /W2 [\(most) [1 2 3 4 5 6]] >>] >>")
            fonts?["/F4"] = try d.parse("<< /Type /Font /Subtype /TrueType /BaseFont /B /FirstChar \(most) /Widths [500 600] /Encoding << /Differences [\(most) /a /b] >> >>")
        }
        #expect(try PageContent(document: doc, page: 0).glyphs.count == 4)
        for n in [most, "-\(most)", "2147483648", "99999999999999999999999.5"] { #expect(try doc.parse(n).int == nil, "\(n)") }
        #expect(try doc.parse("2147483647").int == 2_147_483_647 && doc.parse("-2147483648").int == -2_147_483_648)
    }
    /// A file whose ending is lost gets a new one from the engine, without the size that readers need.
    @Test func rebuiltFilesHaveASize() throws {
        var options = QPDFWriteOptions(); options.objectStreams = .disable
        let whole = try sample(pages: 2).write(options), cut = whole[..<(try #require(whole.range(of: Data("\nxref".utf8))).lowerBound)]
        // The engine drops the last object if nothing follows it.
        let data = try QPDFDocument(data: Data(cut) + Data("\n%%EOF\n".utf8)).write(options)
        #expect(try #require(QPDFDocument(data: data).trailer["/Size"]?.int) > 5)
        let again = try QPDFDocument(data: data), found = again.takeWarnings()
        #expect(found.isEmpty, "\(found)")
        let shown = try labels(data)
        #expect(shown == ["Page 1", "Page 2"], "\(shown)")
    }
    @Test func linearize() throws {
        var options = QPDFWriteOptions(); options.linearize = true
        #expect(try QPDFDocument(data: sample(pages: 5).write(options)).isLinearized)
    }
    @Test func repairsBrokenTable() throws {
        var data = try sample(pages: 2).write({ var o = QPDFWriteOptions(); o.objectStreams = .disable; return o }())
        data = data.prefix(data.count - 60)
        let doc = try QPDFDocument(data: data)
        #expect(doc.pageCount == 2 && !doc.takeWarnings().isEmpty)
    }
    @Test func infoAndUnicode() throws {
        let doc = try sample(pages: 1)
        doc.setInfo("Title", "Überprüfung 日本 🎉")
        #expect(try QPDFDocument(data: doc.write()).info("Title") == "Überprüfung 日本 🎉")
    }
    @Test func rejectsGarbage() { #expect(throws: QPDFError.self) { try QPDFDocument(data: Data("not a pdf".utf8)) } }
    @Test func manySmallHandlesDoNotLeakOrCrash() throws {
        let doc = try sample(pages: 1)
        for _ in 0..<50_000 { _ = doc.page(0)["/MediaBox"]?.numbers }
        #expect(doc.pageCount == 1)
    }
}
