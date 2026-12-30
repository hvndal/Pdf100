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
    @Test(arguments: [("shrink", "compress"), ("join", "merge"), ("signature", "sign"), ("word", "to-word"), ("docx", "to-word"), ("password", "encrypt"), ("ocr", "ocr"), ("comprss", "compress"), ("black out", "redact"), ("upside down", "auto-rotate"), ("photo", "to-png"), ("merge pdf files", "merge")])
    func search(_ query: String, _ expected: ToolID) { #expect(ToolSearch.find(query).prefix(4).map(\.id).contains(expected), "\(query): \(ToolSearch.find(query).prefix(5).map(\.id))") }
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
