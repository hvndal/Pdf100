import FormatKit
import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

/// Small PDFs written by hand, so tests can hold exactly the links, fields and tags they need.
enum HandPDF {
    /// `objects[0]` is object 1 and has to be the catalog. Streams are written as "<< >> stream ... endstream".
    static func data(_ objects: [String]) -> Data {
        var out = Data("%PDF-1.7\n".utf8), offsets: [Int] = []
        for (i, o) in objects.enumerated() { offsets.append(out.count); out.append(Data("\(i + 1) 0 obj\n\(o)\nendobj\n".utf8)) }
        let start = out.count
        out.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for o in offsets { let s = String(o); out.append(Data("\(String(repeating: "0", count: 10 - s.count))\(s) 00000 n \n".utf8)) }
        out.append(Data("trailer << /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }
    static func stream(_ s: String) -> String { "<< /Length \(s.utf8.count) >> stream\n\(s)\nendstream" }

    /// Pages that say "`prefix` 1", "`prefix` 2" and so on. Page n is object 10 + n, its content 1000 + n in effect placed after the pages.
    /// `extra` holds additional page entries by page, `catalog` additional catalog entries, `more` objects from number 11 + 2 * pages on.
    static func pages(_ count: Int, prefix: String = "Page", box: String = "[0 0 612 792]", catalog: String = "", extra: [Int: String] = [:], more: [String] = [],
                      content: [Int: String] = [:]) -> Data {
        var o = ["<< /Type /Catalog /Pages 2 0 R \(catalog) >>",
                 "<< /Type /Pages /Count \(count) /MediaBox \(box) /Resources << /Font << /F1 3 0 R >> >> /Kids [\((0..<count).map { "\(11 + $0) 0 R" }.joined(separator: " "))] >>",
                 "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
        while o.count < 10 { o.append("null") }
        for i in 0..<count { o.append("<< /Type /Page /Parent 2 0 R /Contents \(11 + count + i) 0 R \(extra[i + 1] ?? "") >>") }
        for i in 0..<count { o.append(stream(content[i + 1] ?? "BT /F1 24 Tf 72 700 Td (\(prefix) \(i + 1)) Tj ET")) }
        return data(o + more)
    }
    static func file(_ data: Data, _ name: String = "Sample") throws -> InputFile {
        let url = try Fixture.folder().appendingPathComponent("\(name).pdf")
        try data.write(to: url)
        return InputFile(url: url)
    }
    static func file(_ count: Int, _ prefix: String = "Page", name: String = "Sample") throws -> InputFile { try file(pages(count, prefix: prefix), name) }
    static func open(_ url: URL) throws -> QPDFDocument {
        let d = try QPDFDocument(url: url)
        #expect(d.takeWarnings().isEmpty)
        return d
    }
    /// The words drawn by each page.
    static func texts(_ d: QPDFDocument) -> [String] { (0..<d.pageCount).map { strings(String(decoding: d.page($0).pageContent ?? Data(), as: UTF8.self)) } }
    static func texts(_ url: URL) throws -> [String] { texts(try open(url)) }
    static func text(_ d: Data?) -> String { d.map { String(decoding: $0, as: UTF8.self) } ?? "" }
    static func strings(_ content: String) -> String { content.components(separatedBy: ") Tj").dropLast().map { String($0.split(separator: "(").last ?? "") }.joined(separator: " ") }
    static func page(_ d: QPDFDocument, of dest: PDFObject?) -> Int? { guard let p = dest?[0] else { return nil }; return (0..<d.pageCount).first { d.page($0).objectID == p.objectID } }
    /// "Title>page" with children in brackets.
    static func outline(_ d: QPDFDocument) -> String {
        func walk(_ first: PDFObject?) -> String {
            var out: [String] = [], next = first
            while let i = next, i.isDictionary {
                let kids = walk(i["/First"])
                out.append("\(i["/Title"]?.string ?? "")>\(page(d, of: i["/Dest"]).map { String($0 + 1) } ?? "-")\(kids.isEmpty ? "" : "[\(kids)]")"); next = i["/Next"]
            }
            return out.joined(separator: ",")
        }
        return walk(d.root["/Outlines"]?["/First"])
    }

    /// Four pages: page 1 links to pages 3 (by name) and 4, page 2 has a filled field, bookmarks nest, labels start with roman numbers, everything is tagged.
    static func rich(_ prefix: String = "Page", value: String = "Ada") -> Data {
        // more starts at 19
        let more = ["<< /Type /Annot /Subtype /Link /Rect [72 600 200 620] /Border [0 0 0] /Dest (third) /StructParent 4 >>", // 19
                    "<< /Type /Annot /Subtype /Link /Rect [72 560 200 580] /A << /S /GoTo /D [14 0 R /XYZ 72 700 0] >> >>", // 20
                    "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (\(value)) /DA (/Helv 12 Tf 0 g) /Rect [72 500 300 520] /P 12 0 R /F 4 >>", // 21
                    "<< /Type /Outlines /First 23 0 R /Last 25 0 R /Count 2 >>", // 22
                    "<< /Title (One) /Parent 22 0 R /Dest [11 0 R /Fit] /Next 25 0 R /First 24 0 R /Last 24 0 R /Count -1 >>", // 23
                    "<< /Title (One B) /Parent 23 0 R /Dest [12 0 R /Fit] >>", // 24
                    "<< /Title (Two) /Parent 22 0 R /Prev 23 0 R /Dest (third) >>", // 25
                    "<< /Type /StructTreeRoot /K [27 0 R] /ParentTree << /Nums [0 [28 0 R] 1 [29 0 R] 2 [30 0 R] 3 [31 0 R] 4 28 0 R] >> /ParentTreeNextKey 5 >>", // 26
                    "<< /Type /StructElem /S /Document /P 26 0 R /K [28 0 R 29 0 R 30 0 R 31 0 R] >>",
                    "<< /Type /StructElem /S /P /P 27 0 R /Pg 11 0 R /K [0 << /Type /OBJR /Obj 19 0 R >>] /ActualText (\(prefix) tag 1) >>",
                    "<< /Type /StructElem /S /P /P 27 0 R /Pg 12 0 R /K 0 /ActualText (\(prefix) tag 2) >>",
                    "<< /Type /StructElem /S /P /P 27 0 R /Pg 13 0 R /K 0 /ActualText (\(prefix) tag 3) >>",
                    "<< /Type /StructElem /S /P /P 27 0 R /Pg 14 0 R /K 0 /ActualText (\(prefix) tag 4) >>"]
        var content: [Int: String] = [:]
        for i in 1...4 { content[i] = "/P << /MCID 0 >> BDC BT /F1 24 Tf 72 700 Td (\(prefix) \(i)) Tj ET EMC" }
        return pages(4, prefix: prefix,
                     catalog: "/Outlines 22 0 R /Names << /Dests << /Names [(third) [13 0 R /FitH 650]] >> >> /AcroForm << /Fields [21 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 3 0 R >> >> >> "
                        + "/PageLabels << /Nums [0 << /S /r >> 2 << /S /D >>] >> /StructTreeRoot 26 0 R /MarkInfo << /Marked true >> /Lang (en)",
                     extra: [1: "/Annots [19 0 R 20 0 R] /StructParents 0", 2: "/Annots [21 0 R] /StructParents 1", 3: "/StructParents 2", 4: "/StructParents 3"], more: more, content: content)
    }
}

@Suite struct OrganizeTests {
    typealias H = HandPDF

    @Test func mergeKeepsLinksFormsTagsAndNestsBookmarks() async throws {
        let a = try H.file(H.rich("A", value: "Ada"), "First"), b = try H.file(H.rich("B", value: "Bo"), "Second")
        let r = try await Fixture.run("merge", [a, b])
        let d = try H.open(r.files[0])
        #expect(H.texts(d) == ["A 1", "A 2", "A 3", "A 4", "B 1", "B 2", "B 3", "B 4"])
        #expect(H.outline(d) == "First>1[One>1[One B>2],Two>3],Second>5[One>5[One B>6],Two>7]")
        let links = try #require(d.page(4)["/Annots"]?.array)
        #expect(H.page(d, of: links[0]["/Dest"]) == 6 && links[0]["/Dest"]?[1].name == "/FitH" && links[0]["/Dest"]?[2].double == 650)
        #expect(H.page(d, of: links[1]["/A"]?["/D"]) == 7)
        let fields = try #require(d.root["/AcroForm"]?["/Fields"]?.array)
        #expect(fields.map { $0["/T"]?.string } == ["name", "name_2"] && fields.map { $0["/V"]?.string } == ["Ada", "Bo"])
        #expect(d.page(5)["/Annots"]?[0].objectID == fields[1].objectID && fields[1]["/P"]?.objectID == d.page(5).objectID)
        #expect(r.notes.contains { $0.contains("renamed") })
        // Every page finds its own tag again.
        let tree = NumberTree.entries(d.root["/StructTreeRoot"]?["/ParentTree"])
        for i in 0..<8 {
            let key = try #require(d.page(i)["/StructParents"]?.int), tag = try #require(tree.first { $0.0 == key }?.1[0])
            #expect(tag["/ActualText"]?.string == "\(i < 4 ? "A" : "B") tag \(i % 4 + 1)" && tag["/Pg"]?.objectID == d.page(i).objectID)
        }
        #expect(r.message.contains("8 pages"))
    }
    @Test func mergeKeepsAttachmentsLayersAndLabels() async throws {
        func file(_ name: String, _ off: Bool) throws -> InputFile {
            // Object 13 is a layer, 14 an attached file.
            try H.file(H.pages(1, prefix: name, catalog: "/OCProperties << /OCGs [13 0 R] /D << /Order [13 0 R] \(off ? "/OFF [13 0 R]" : "") >> >> /Names << /EmbeddedFiles << /Names [(notes.txt) 14 0 R] >> >> /PageLabels << /Nums [0 << /P (\(name)-) /S /D /St 7 >>] >>",
                                 extra: [1: "/Resources << /Font << /F1 3 0 R >> /Properties << /L 13 0 R >> >>"],
                                 more: ["<< /Type /OCG /Name (\(name) layer) >>", "<< /Type /Filespec /F (notes.txt) /Desc (\(name)) >>"]), name)
        }
        let a = try file("A", true), b = try file("B", false)
        let d = try H.open(await Fixture.run("merge", [a, b]).files[0])
        let files = NameTree.entries(d.root["/Names"]?["/EmbeddedFiles"])
        #expect(files.map { String(decoding: $0.0, as: UTF8.self) } == ["notes.txt", "notes.txt 2"] && files.map { $0.1["/Desc"]?.string } == ["A", "B"])
        let layers = try #require(d.root["/OCProperties"])
        #expect(layers["/OCGs"]?.count == 2 && layers["/D"]?["/OFF"]?.count == 1 && layers["/D"]?["/OFF"]?[0]["/Name"]?.string == "A layer")
        #expect(d.page(1)["/Resources"]?["/Properties"]?["/L"]?.objectID == layers["/OCGs"]?[1].objectID)
        #expect(d.root["/PageLabels"]?["/Nums"]?[3]["/P"]?.string == "B-" && d.root["/PageLabels"]?["/Nums"]?[3]["/St"]?.int == 7)
        // Parts don't carry attachments, and say so.
        #expect(try await Fixture.run("extract", [a], payload: .selection([0])).notes.contains { $0.contains("attached") })
    }
    @Test func mergeWithoutFileBookmarksKeepsTheOriginalOnes() async throws {
        let r = try await Fixture.run("merge", [H.file(H.rich("A"), "First"), H.file(2, "B")], ["bookmarks": .bool(false)])
        #expect(try H.outline(H.open(r.files[0])) == "One>1[One B>2],Two>3")
    }
    @Test func mergeNamesTheFileThatWontOpen() async throws {
        let bad = try H.file(Data("not a pdf".utf8), "Broken")
        await #expect { try await Fixture.run("merge", [H.file(1), bad]) } throws: { ($0 as? ToolError)?.title.contains("Broken") == true }
    }
    @Test func interleaveTurnsTheBacksAroundAndNotesLeftovers() async throws {
        let r = try await Fixture.run("interleave", [H.file(3, "Front"), H.file(3, "Back")])
        #expect(try H.texts(r.files[0]) == ["Front 1", "Back 3", "Front 2", "Back 2", "Front 3", "Back 1"] && r.notes.isEmpty)
        let u = try await Fixture.run("interleave", [H.file(1, "Front"), H.file(3, "Back")], ["reverseSecond": .bool(false)])
        #expect(try H.texts(u.files[0]) == ["Front 1", "Back 1", "Back 2", "Back 3"] && u.notes.count == 1 && u.notes[0].contains("The last 2 pages of Sample are at the end."))
        let one = try await Fixture.run("interleave", [H.file(2, "Front"), H.file(1, "Back")])
        #expect(one.notes.count == 1 && one.notes[0].contains("The last page of Sample is at the end."))
        let turned = try await Fixture.run("interleave", [H.file(1, "Front"), H.file(3, "Back")])
        #expect(try H.texts(turned.files[0]) == ["Front 1", "Back 3", "Back 2", "Back 1"] && turned.notes.count == 1 && turned.notes[0].contains("The first 2 pages of Sample are at the end."))
    }
    @Test func extractLeavesNothingOfTheOtherPages() async throws {
        let r = try await Fixture.run("extract", [H.file(H.rich("Page"))], payload: .selection([2, 0]))
        let d = try H.open(r.files[0])
        #expect(H.texts(d) == ["Page 1", "Page 3"])
        #expect(d.page(0)["/Annots"]?.count == 1 && H.page(d, of: d.page(0)["/Annots"]?[0]["/Dest"]) == 1)
        #expect(r.notes.contains { $0.hasPrefix("1 link") })
        #expect(H.outline(d) == "One>1,Two>2")
        #expect(d.root["/AcroForm"] == nil)
        #expect(d.root["/PageLabels"]?["/Nums"]?[1]["/S"]?.name == "/r" && d.root["/PageLabels"]?["/Nums"]?[3]["/S"]?.name == "/D")
        // Not even in the raw objects.
        var all = ""
        for id in 1..<200 { let o = d.object(id: id, generation: 0); all += o.syntax; if o.isStream { all += String(decoding: o.streamData(.full) ?? Data(), as: UTF8.self) } }
        #expect(!all.contains("Page 2") && !all.contains("Page 4") && !all.contains("tag 2") && !all.contains("tag 4") && !all.contains("Ada"))
        #expect(all.contains("tag 3"))
    }
    @Test func deletePagesRefusesToEmptyTheFile() async throws {
        let f = try H.file(3)
        #expect(try H.texts(await Fixture.run("delete-pages", [f], payload: .selection([1])).files[0]) == ["Page 1", "Page 3"])
        await #expect(throws: ToolError.self) { try await Fixture.run("delete-pages", [f], payload: .selection([0, 1, 2])) }
        await #expect(throws: ToolError.noPages) { try await Fixture.run("delete-pages", [f], payload: .selection([])) }
    }
    @Test func copiesHaveFieldsOfTheirOwn() async throws {
        let r = try await Fixture.run("duplicate-pages", [H.file(H.rich())], ["copies": .number(2)], payload: .selection([1]))
        let d = try H.open(r.files[0])
        #expect(H.texts(d) == ["Page 1", "Page 2", "Page 2", "Page 2", "Page 3", "Page 4"])
        let fields = try #require(d.root["/AcroForm"]?["/Fields"]?.array)
        #expect(fields.count == 3 && Set(fields.map(\.objectID)).count == 3 && Set(fields.compactMap { $0["/T"]?.string }).count == 3)
        for i in 1...3 { #expect(fields.contains { $0.objectID == d.page(i)["/Annots"]?[0].objectID }) }
        #expect(H.outline(d) == "One>1[One B>2],Two>5")
    }
    @Test func reorderTurnsAndMovesPages() async throws {
        let f = try H.file(H.rich())
        let r = try await Fixture.run("reorder", [f], payload: .pages([PageSlot(source: 3), PageSlot(source: 0, rotation: 90), PageSlot(source: 1), PageSlot(source: 2)]))
        let d = try H.open(r.files[0])
        #expect(H.texts(d) == ["Page 4", "Page 1", "Page 2", "Page 3"] && d.page(1)["/Rotate"]?.int == 90)
        #expect(H.page(d, of: d.page(1)["/Annots"]?[1]["/A"]?["/D"]) == 0)
        await #expect(throws: ToolError.self) { try await Fixture.run("reorder", [f], payload: .pages((0..<4).map { PageSlot(source: $0) })) }
    }
    @Test func rotateAddsToTheTurnAPageAlreadyHas() async throws {
        let f = try H.file(H.pages(2, extra: [1: "/Rotate 270"]))
        let r = try await Fixture.run("rotate", [f], payload: .pages([PageSlot(source: 0, rotation: 180), PageSlot(source: 1, rotation: -90)]))
        let d = try H.open(r.files[0])
        #expect(d.page(0)["/Rotate"]?.int == 90 && d.page(1)["/Rotate"]?.int == 270)
    }
    @Test func reverseDoesEveryFile() async throws {
        let r = try await Fixture.run("reverse", [H.file(3, "A"), H.file(2, "B")])
        #expect(try r.files.map(H.texts) == [["A 3", "A 2", "A 1"], ["B 2", "B 1"]])
    }
    @Test func splitRangesUsesThePartsAndSaysWhatIsMissing() async throws {
        let f = try H.file(5, "P", name: "Report")
        let r = try await Fixture.run("split-ranges", [f], payload: .parts([0...1, 3...9]))
        #expect(try r.files.map(H.texts) == [["P 1", "P 2"], ["P 4", "P 5"]])
        #expect(r.files.map(\.lastPathComponent) == ["Report pages 1-2.pdf", "Report pages 4-5.pdf"] && r.notes == ["Page 3 isn't in any part."])
        #expect(try await Fixture.run("split-ranges", [f]).files.count == 5)
    }
    @Test func splitEveryLeavesAShortLastPart() async throws {
        let r = try await Fixture.run("split-every", [H.file(5, "P")], ["count": .number(2)])
        #expect(try r.files.map { try H.texts($0).count } == [2, 2, 1])
    }
    @Test func splitSizeStaysUnderTheLimit() async throws {
        // Noise doesn't compress. Page 4 alone is over the limit.
        var seed: UInt64 = 7
        func noise(_ n: Int) -> String { "% " + String(decoding: (0..<n).map { _ -> UInt8 in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return UInt8(33 + (seed >> 40) % 90) }, as: UTF8.self) }
        let sizes = [110_000, 80_000, 110_000, 400_000, 50_000, 50_000]
        var content: [Int: String] = [:]
        for (i, s) in sizes.enumerated() { content[i + 1] = noise(s) + "\nBT /F1 24 Tf 72 700 Td (P \(i + 1)) Tj ET" }
        let r = try await Fixture.run("split-size", [H.file(H.pages(6, content: content))], ["megabytes": .number(0.2)])
        #expect(try r.files.map(H.texts) == [["P 1", "P 2"], ["P 3"], ["P 4"], ["P 5", "P 6"]])
        for (i, u) in r.files.enumerated() where i != 2 { #expect(try Data(contentsOf: u).count <= 200_000) }
        #expect(r.notes.count == 1 && r.notes[0].hasPrefix("Page 4"))
    }
    @Test func splitBookmarksKeepsWhatComesBeforeTheFirst() async throws {
        let more = ["<< /Type /Outlines /First 22 0 R /Last 23 0 R >>", "<< /Title (Late) /Parent 21 0 R /Dest [14 0 R /Fit] /Next 23 0 R >>", "<< /Title (Early) /Parent 21 0 R /Prev 22 0 R /Dest [12 0 R /Fit] >>"]
        let r = try await Fixture.run("split-bookmarks", [H.file(H.pages(5, prefix: "P", catalog: "/Outlines 21 0 R", more: more))])
        #expect(r.files.map(\.lastPathComponent) == ["01 Before the first chapter.pdf", "02 Early.pdf", "03 Late.pdf"])
        #expect(try r.files.map(H.texts) == [["P 1"], ["P 2", "P 3"], ["P 4", "P 5"]])
        await #expect { try await Fixture.run("split-bookmarks", [H.file(2)]) } throws: { ($0 as? ToolError)?.fix == "bookmarks" }
    }
    @Test func copiesOfAPageTurnOnTheirOwn() async throws {
        let turns = [PageSlot(source: 0, rotation: 90), PageSlot(source: 0), PageSlot(source: 1), PageSlot(source: 1, rotation: 180), PageSlot(source: 1)]
        let d = try H.open(await Fixture.run("reorder", [H.file(H.pages(2, extra: [2: "/Rotate 90"]))], payload: .pages(turns)).files[0])
        #expect((0..<d.pageCount).map { d.geometry(ofPage: $0).rotation } == [90, 0, 90, 270, 90])
    }
    @Test func splitSingleMakesAZipOrFiles() async throws {
        let f = try H.file(3, name: "Report")
        let z = try await Fixture.run("split-single", [f])
        #expect(z.files.count == 1 && z.files[0].pathExtension == "zip")
        let zip = try ZipReader(url: z.files[0])
        #expect(zip.paths == ["Report 01.pdf", "Report 02.pdf", "Report 03.pdf"])
        #expect(try H.texts(QPDFDocument(data: zip.data("Report 02.pdf"))) == ["Page 2"])
        #expect(try await Fixture.run("split-single", [f], ["zip": .bool(false)]).files.count == 3)
    }
    @Test func insertedPaperMatchesTheNeighbour() async throws {
        let f = try H.file(H.pages(2, extra: [2: "/MediaBox [0 0 400 300] /Rotate 90"]))
        let r = try await Fixture.run("insert-pages", [f], ["style": .string("grid"), "where": .string("every"), "count": .number(1)])
        let d = try H.open(r.files[0])
        #expect(d.pageCount == 4 && d.page(1)["/MediaBox"]?.numbers == [0, 0, 612, 792] && d.page(3)["/MediaBox"]?.numbers == [0, 0, 300, 400])
        #expect(H.text(d.page(1).pageContent).contains(" l S"))
        let s = try await Fixture.run("insert-pages", [f], ["where": .string("after"), "page": .number(1), "count": .number(3)])
        #expect(try H.texts(s.files[0]) == ["Page 1", "", "", "", "Page 2"])
        await #expect(throws: ToolError.self) { try await Fixture.run("insert-pages", [f], ["where": .string("after"), "page": .number(9)]) }
    }
    @Test func lockedFilesOpenWithTheirPasswordAndComeOutUnlocked() async throws {
        var o = QPDFWriteOptions()
        o.encryption = .aes256(user: "open", owner: "own", permissions: PDFPermissions())
        var f = try H.file(QPDFDocument(data: H.pages(2)).write(o))
        await #expect(throws: ToolError.locked) { try await Fixture.run("reverse", [f]) }
        f.password = "open"
        let r = try await Fixture.run("reverse", [f])
        #expect(try H.texts(r.files[0]) == ["Page 2", "Page 1"] && r.notes == [EditSupport.unlockedNote])
        #expect(try await Fixture.run("rotate", [f], payload: .pages([PageSlot(source: 0, rotation: 90), PageSlot(source: 1)])).notes == [EditSupport.unlockedNote])
        #expect(try await Fixture.run("scale", [f]).notes.contains(EditSupport.unlockedNote))
    }

    // MARK: Blank pages

    /// A gray picture of an A4 page at 72 dpi with things painted on it.
    private func scan(paper: UInt8 = 235, _ paint: (inout [UInt8], Int, Int) -> Void) -> InkMap {
        let w = 595, h = 842
        var p = [UInt8](repeating: paper, count: w * h), seed: UInt32 = 1
        for i in 0..<p.count { seed = seed &* 1664525 &+ 1013904223; p[i] = UInt8(clamping: Int(paper) + Int(seed >> 28) - 8) } // grain
        paint(&p, w, h)
        return p.withUnsafeBufferPointer { InkMap($0, width: w, height: h, rowBytes: w) }
    }
    private func fill(_ p: inout [UInt8], _ w: Int, _ x: Range<Int>, _ y: Range<Int>, _ v: UInt8 = 20) { for b in y { for a in x { p[b * w + a] = v } } }

    @Test func scannerDirtIsNotContent() {
        let dirty = scan { p, w, h in
            fill(&p, w, 0..<14, 0..<h, 60) // shadow down the left edge
            fill(&p, w, 0..<w, 0..<6, 40)
            for (x, y) in [(200, 300), (411, 90), (333, 700)] { fill(&p, w, x..<x + 2, y..<y + 1) } // dust
            for cy in [280, 560] { for y in -8...8 { for x in -8...8 where x * x + y * y <= 64 { p[(cy + y) * w + 40 + x] = 30 } } } // punch holes
        }
        #expect(dirty.isBlank("normal") && dirty.isBlank("loose") && !dirty.isBlank("strict"))
        #expect(scan { _, _, _ in }.isBlank("strict"))
    }
    @Test func littleContentIsStillContent() {
        // A page number: two digits of about 6 by 8 points.
        let number = scan { p, w, _ in fill(&p, w, 290..<293, 800..<808); fill(&p, w, 297..<300, 800..<808) }
        #expect(!number.isBlank("normal") && !number.isBlank("strict") && number.isBlank("loose"))
        #expect(!scan { p, w, _ in fill(&p, w, 100..<400, 100..<140, 180) }.isBlank("normal")) // pale gray
        #expect(!scan(paper: 20) { _, _, _ in }.isBlank("loose")) // a black page is not an empty one
        let box = scan { p, w, _ in fill(&p, w, 100..<400, 150..<500) }.bounds(scale: 1)
        #expect(box?.left == 100 && box?.top == 150 && box?.right == 400 && box?.bottom == 500)
    }

    // MARK: Comparing

    @Test func wordStepsRebuildBothTexts() {
        var seed: UInt64 = 3
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int(seed >> 33) % n }
        for round in 0..<300 {
            let a = (0..<next(30)).map { _ in "w\(next(8))" }
            var b = a
            for _ in 0..<next(8) { if !b.isEmpty, next(2) == 0 { b.remove(at: next(b.count)) } else { b.insert("w\(next(8))", at: next(b.count + 1)) } }
            let steps = TextDiff.steps(a, b)
            var oldWords: [String] = [], honest = true
            for step in steps { switch step { case .same(let i, let j): honest = honest && a[i] == b[j]; oldWords.append(a[i]); case .removed(let i): oldWords.append(a[i]); case .added: break } }
            #expect(honest && oldWords == a, "\(round)")
            #expect(steps.compactMap { s -> String? in switch s { case .same(_, let j), .added(let j): return b[j]; case .removed: return nil } } == b, "\(round)")
        }
        #expect(TextDiff.steps(["the", "old", "car"], ["the", "new", "car"]) == [.same(0, 0), .removed(1), .added(1), .same(2, 2)])
        // Nothing in common and long: still complete.
        let far = TextDiff.steps((0..<4000).map { "a\($0)" }, (0..<4000).map { "b\($0)" })
        #expect(far.count == 8000)
    }
    @Test func anInsertedPageDoesNotShiftTheRest() {
        var words = TextDiff.Lexicon()
        let left = ["one apple pie", "two banana split", "three cherry tart"].map { words.bag($0.components(separatedBy: " ")) }
        let right = ["one apple pie", "something else entirely", "two banana bread", "three cherry tart"].map { words.bag($0.components(separatedBy: " ")) }
        let pairs = TextDiff.align(3, 4, least: 0.35) { TextDiff.likeness(left[$0], right[$1]) }
        #expect(pairs.map { "\($0.0 ?? -1)/\($0.1 ?? -1)" } == ["0/0", "-1/1", "1/2", "2/3"])
        #expect(TextDiff.align(2, 2, least: 0.35) { _, _ in 0 }.map { "\($0.0 ?? -1)/\($0.1 ?? -1)" } == ["0/0", "1/1"])
    }
    @Test func wordsKeepTheirPlaces() {
        let w = TextDiff.words("  It\u{2019}s \u{FB01}ne\n\u{1F600} ok")
        #expect(w.map(\.word) == ["It's", "fine", "\u{1F600}", "ok"] && w[1].range == NSRange(location: 7, length: 3) && w[2].range.length == 2)
        // Two programs can store the same characters differently, once as radicals. Nothing changed for the reader.
        #expect(TextDiff.words("\u{2F2D}\u{2F65} \u{2EA0}").map(\.word) == TextDiff.words("山田 民").map(\.word))
        #expect(TextDiff.normal("黑") != TextDiff.normal("黒"))
    }
    @Test func pictureChangesAreFoundAndSoftEdgesAreNot() {
        let w = 200, h = 300
        var a = [UInt8](repeating: 255, count: w * h), b = a
        fill(&a, w, 20..<60, 20..<40); fill(&b, w, 21..<61, 20..<40) // moved by one pixel
        #expect(PictureRegions.find(a, b, width: w, height: h).isEmpty)
        fill(&b, w, 100..<140, 200..<230)
        let r = PictureRegions.find(a, b, width: w, height: h)
        #expect(r.count == 1 && r[0].left <= 100 && r[0].top <= 200 && r[0].right >= 140 && r[0].bottom >= 230 && r[0].right - r[0].left < 70)
    }
}

#if canImport(PDFKit)
/// Tests that need PDFKit to look at pages.
@Suite struct OrganizeViewTests {
    typealias H = HandPDF

    @Test func blankPagesGoAndFaintOnesStay() async throws {
        let dust = "0.5 g 100 100 1 1 re f"
        let f = try H.file(H.pages(5, extra: [4: "/Annots [<< /Type /Annot /Subtype /Square /Rect [100 100 200 200] /C [1 0 0] /F 4 >>]"],
                                   content: [2: "", 3: dust, 4: "", 5: "0.8 g 100 100 300 200 re f"]))
        let r = try await Fixture.run("remove-blank", [f])
        let d = try #require(PDFDocument(url: r.files[0]))
        #expect(d.pageCount == 3 && d.page(at: 0)?.string?.contains("Page 1") == true && r.message.contains("2 blank pages"))
        #expect(r.notes.contains { $0.contains("2-3") })
        #expect(try H.open(await Fixture.run("remove-blank", [f], ["sensitivity": .string("strict")]).files[0]).pageCount == 4)
        await #expect(throws: ToolError.self) { try await Fixture.run("remove-blank", [H.file(H.pages(2, content: [1: "", 2: ""]))]) }
        // Pale gray stays when only empty pages should go.
        let pale = try H.file(H.pages(3, content: [2: "", 3: "0.9 g 100 100 200 60 re f"]))
        #expect(try H.open(await Fixture.run("remove-blank", [pale], ["sensitivity": .string("strict")]).files[0]).pageCount == 2)
        // A wrong page count in the file must not cost a page.
        let short = H.text(H.pages(4, content: [2: ""])).replacingOccurrences(of: "/Count 4", with: "/Count 3")
        let kept = try H.open(await Fixture.run("remove-blank", [H.file(Data(short.utf8))]).files[0])
        #expect(H.texts(kept) == ["Page 1", "Page 3", "Page 4"])
        let parts = try await Fixture.run("split-blank", [H.file(Data(short.utf8))]).files
        #expect(try parts.flatMap { try H.texts($0) } == ["Page 1", "Page 3", "Page 4"])
        await #expect(throws: ToolError.self) { try await Fixture.run("remove-blank", [H.file(2)]) }
    }
    @Test func comparingFindsTheWordAndTheNewPage() async throws {
        let a = try Fixture.pdf(texts: ["The quick brown fox\njumps over the dog", "Second page about apples and pears", "Third page about boats and trains"], name: "Old")
        let b = try Fixture.pdf(texts: ["The quick red fox\njumps over the dog", "A brand new text nobody saw before", "Second page about apples and pears", "Third page about boats"], name: "New")
        let pairs = try Comparison.pages(a, b)
        #expect(pairs.map(\.kind) == [.changed, .added, .same, .changed])
        #expect(pairs[0].removedWords == 1 && pairs[0].addedWords == 1 && pairs[0].addedMarks.count == 1 && pairs[0].gapMarks.isEmpty)
        // "red" is on the first line, right of "The quick ".
        let mark = try #require(pairs[0].addedMarks.first)
        #expect(mark.x > 100 && mark.x < 250 && mark.y > 60 && mark.y < 100 && mark.width < 60)
        #expect(pairs[3].removedWords == 2 && pairs[3].gapMarks.count == 1)
        let same = try Comparison.image(pairs[2], a, b, width: 300)
        #expect(same.left.width == 300 && same.overlay.height == same.right.height)
        let r = try await Fixture.run("compare", [a, b])
        #expect(r.message == "2 pages changed, 1 page added." && r.report.first?.rows.count == 3)
        let report = try #require(PDFDocument(url: r.files[0]))
        let words = (0..<report.pageCount).map { report.page(at: $0)?.string ?? "" }
        #expect(words.count == 4)
        #expect(words.first?.contains("What changed") == true && words.first?.contains("Red bar: words are gone here") == true)
        #expect(words.dropFirst().first?.contains("quick red fox") == true, "\(words)")
        // The marks lie over the page: behind the new word, under it, and the same for the old one.
        #expect(report.page(at: 1)?.annotations.compactMap(\.type).sorted() == ["Highlight", "Highlight", "StrikeOut", "Underline"])
        // Apple's viewer shows highlights at full strength, so their colors have to be pale by themselves.
        let saved = try H.open(r.files[0]), lights = saved.page(1)["/Annots"]?.array?.filter { $0["/Subtype"]?.name == "/Highlight" } ?? []
        #expect(lights.count == 2 && lights.allSatisfy { $0["/CA"]?.double == 1 && $0["/C"]?.numbers?.allSatisfy { $0 > 0.75 } == true })
    }
    @Test func rewordedTextLeavesNoGap() throws {
        let a = try Fixture.pdf(texts: ["6. Pets\nOne cat or one small dog is allowed"], name: "Old"), b = try Fixture.pdf(texts: ["6. Pets\nTwo cats are allowed"], name: "New")
        let pairs = try Comparison.pages(a, b), pair = try #require(pairs.first)
        #expect(pair.removedWords == 7 && pair.addedWords == 3 && pair.gapMarks.isEmpty)
    }
    @Test func aMovedPictureIsAChangeEvenWithTheSameWords() async throws {
        func page(_ x: Int) throws -> InputFile { try H.file(H.pages(1, content: [1: "BT /F1 24 Tf 72 700 Td (Three words here) Tj ET 0 0 1 rg \(x) 200 90 90 re f"])) }
        #expect(try await Fixture.run("compare", [page(100), page(300)]).message == "1 page changed.")
        #expect(try await Fixture.run("compare", [page(100), page(100)]).message == "No changes found.")
    }
}
#endif
