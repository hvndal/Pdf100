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
