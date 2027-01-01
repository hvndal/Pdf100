import Foundation
import Testing
@testable import ToolModel

@Suite struct CatalogTests {
    @Test func hundredToolsInOrder() {
        #expect(Catalog.all.map(\.number) == Array(1...100))
        #expect(Set(Catalog.all.map(\.id)).count == 100 && Set(Catalog.all.map(\.name)).count == 100)
    }
    @Test func optionsAreSound() {
        for tool in Catalog.all {
            #expect(Set(tool.options.map(\.id)).count == tool.options.count, "\(tool.id)")
            #expect((tool.screen == .onPage) == (tool.markMode != nil), "\(tool.id)")
            for o in tool.options {
                switch (o.kind, o.defaultValue) {
                case let (.cards(c), .string(v)), let (.segments(c), .string(v)), let (.menu(c), .string(v)): #expect(c.contains { $0.id == v }, "\(tool.id).\(o.id)")
                case let (.slider(r, _, _), .number(v)), let (.number(r, _), .number(v)): #expect(r.contains(v), "\(tool.id).\(o.id)")
                case (.toggle, .bool), (.words, .strings), (.text, .string), (.password, .string), (.pages, .string), (.color, .string), (.image, .string), (.file, .string): break
                default: Issue.record("\(tool.id).\(o.id) has the wrong default type")
                }
                if let w = o.visibleWhen { #expect(tool.options.contains { $0.id == w.option }) }
            }
        }
    }
    /// A warning on every second tool is one nobody reads. Only what can be lost, leak or come out wrong gets one.
    @Test func warnsOnlyWhereItMatters() {
        #expect(Set(Catalog.all.filter { $0.caution != nil }.map(\.id)) == ["redact", "auto-redact", "to-csv", "detect-fields", "permissions"])
        #expect(!Catalog.all.contains { $0.caution != nil && $0.tip != nil })
        // Most pages keep their text and lines, and the result says so if one became a picture.
        #expect(Catalog.tool("grayscale")?.tip == nil)
    }
    @Test func posterOverlapIsInMillimeters() {
        let overlap = Catalog.tool("poster")?.options.first { $0.id == "overlap" }
        #expect(overlap?.kind == .slider(0...25, step: 1, unit: "mm") && overlap?.defaultValue == .number(7))
    }
    @Test(arguments: [("shrink", "compress"), ("join", "merge"), ("signature", "sign"), ("word", "to-word"), ("docx", "to-word"), ("password", "encrypt"), ("ocr", "ocr"), ("comprss", "compress"), ("black out", "redact"), ("upside down", "auto-rotate"), ("photo", "to-png"), ("merge pdf files", "merge")])
    func search(_ query: String, _ expected: ToolID) { #expect(ToolSearch.find(query).prefix(4).map(\.id).contains(expected), "\(query): \(ToolSearch.find(query).prefix(5).map(\.id))") }
    /// The keyboard's Search key opens the first tool, so the first one has to go the right way.
    @Test func searchKnowsWhichWayToConvert() {
        for (format, out, into) in [("word", "to-word", "from-word"), ("jpg", "to-jpg", "from-jpg"), ("png", "to-png", "from-png"), ("heic", "to-heic", "from-heic"), ("webp", "to-webp", "from-webp"), ("tiff", "to-tiff", "from-tiff"),
                                    ("excel", "to-csv", "from-excel"), ("csv", "to-csv", "from-excel"), ("powerpoint", "to-powerpoint", "from-powerpoint"), ("ppt", "to-powerpoint", "from-powerpoint"), ("text", "to-text", "from-text"), ("rtf", "to-rtf", "from-rtf"),
                                    ("html", "to-html", "from-html"), ("markdown", "to-markdown", "from-markdown"), ("epub", "to-epub", "from-epub"), ("comic", "to-cbz", "from-comic")] as [(String, ToolID, ToolID)] {
            for query in ["pdf to \(format)", "PDF into \(format)", "convert pdf to \(format)", "convert from pdf to \(format)", "convertir pdf a \(format)", "pdf转\(format)"] { #expect(ToolSearch.find(query).first?.id == out, "\(query)") }
            for query in ["\(format) to pdf", "convert \(format) to pdf", "make a pdf from \(format)", "\(format) en pdf", "\(format) से pdf"] { #expect(ToolSearch.find(query).first?.id == into, "\(query)") }
        }
        #expect(ToolSearch.find("image to pdf").first?.id == "from-jpg" && ToolSearch.find("photos to pdf").first?.id == "from-jpg")
        #expect(ToolSearch.find("add text to pdf").first?.id == "add-content" && ToolSearch.find("add image").first?.id == "add-content")
    }
    @Test(arguments: [("add signature", "sign"), ("sign document", "sign"), ("e-sign", "sign"), ("add watermark", "watermark-text"), ("add page numbers", "page-numbers"), ("add page", "insert-pages"), ("scan document", "from-camera"), ("scanner", "from-camera"),
                      ("annotate", "annotate"), ("highlight text in pdf", "annotate"), ("comments", "remove-annotations"), ("resize", "resize"), ("optimize", "compress"), ("make pdf smaller", "compress"), ("colour", "grayscale"), ("how do i merge two files", "merge"),
                      ("merge jpg to pdf", "merge"), ("delete blank pages", "remove-blank"), ("remove password from pdf", "unlock"), ("lock", "encrypt"), ("extract text from pdf", "to-text"), ("create form", "detect-fields"), ("n-up", "n-up"), ("won't open", "repair"), ("pdf/a", "to-archive"), ("archival", "to-archive"), ("deskew", "deskew"), ("blur", "redact"),
                      ("firmar", "sign"), ("comprimir", "compress"), ("unir pdf", "merge"), ("assinar", "sign"), ("juntar pdf", "merge"), ("signer", "sign"), ("fusionner", "merge"), ("unterschreiben", "sign"), ("pdf zusammenfügen", "merge"), ("firmare", "sign"), ("połącz pdf", "merge"), ("sıkıştır", "compress"),
                      ("gabung pdf", "merge"), ("сжать pdf", "compress"), ("पीडीएफ जोड़ें", "merge"), ("साइन", "sign"), ("כיווץ pdf", "compress"), ("לחתום", "sign"), ("دمج pdf", "merge"), ("pdf圧縮", "compress"), ("合并pdf", "merge")] as [(String, ToolID)])
    func searchPutsFirst(_ query: String, _ expected: ToolID) { #expect(ToolSearch.find(query).first?.id == expected, "\(query): \(ToolSearch.find(query).prefix(5).map(\.id))") }
    @Test func everyNameFindsItsTool() {
        for tool in Catalog.all { #expect(ToolSearch.find(tool.name).first?.id == tool.id, "\(tool.name)") }
        for id in ToolSearch.more.keys { #expect(Catalog.tool(ToolID(rawValue: id)) != nil, "\(id)") }
        // Halfway through "PDF to Word" there is something to see already.
        #expect(!ToolSearch.find("pdf").isEmpty && ToolSearch.find("pdf to w").contains { $0.id == "to-word" })
    }
    @Test func searchFindsNothing() { #expect(ToolSearch.find("zzqx").isEmpty && ToolSearch.find("  ").isEmpty) }
    @Test func pageSelection() throws {
        #expect(try PageSelection.parse("1-3, 8", pageCount: 10) == [0, 1, 2, 7])
        #expect(try PageSelection.parse("", pageCount: 3) == [0, 1, 2])
        #expect(try PageSelection.parse("5-3,last", pageCount: 6) == [4, 3, 2, 5])
        #expect(try PageSelection.parse("3, 1-4, odd", pageCount: 6) == [2, 0, 1, 3, 4])
        #expect(PageSelection.format([0, 1, 2, 7]) == "1-3, 8")
        #expect(throws: PageSelection.Problem.self) { try PageSelection.parse("9", pageCount: 3) }
        #expect(throws: PageSelection.Problem.self) { try PageSelection.parse("two", pageCount: 3) }
    }
}
