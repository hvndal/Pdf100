import Foundation
import Testing
import ToolModel
@testable import PDF100

@Suite struct SuggestionTests {
    private func pdf(_ mb: Double = 0.2, pages: Int = 3, _ change: (inout FileTraits) -> Void = { _ in }) -> FileTraits {
        var f = FileTraits(kind: .pdf, bytes: Int(mb * 1_000_000), pages: pages); change(&f); return f
    }
    private func ids(_ files: FileTraits...) -> [String] { Suggestions.pick(for: files).map(\.tool.rawValue) }

    @Test func bigScanOffersSearchThenCompress() {
        let s = Suggestions.pick(for: [pdf(38, pages: 14) { $0.hasText = false; $0.isScan = true }])
        #expect(s.map(\.tool.rawValue) == ["ocr", "compress", "clean-scan"])
        #expect(s[0].reason == "The text can't be selected yet")
        #expect(s[1].reason == "38 MB is large for email")
    }
    @Test func formComesFirst() {
        let s = Suggestions.pick(for: [pdf { $0.formFields = 13; $0.signatureFields = 1 }])
        #expect(s.prefix(2).map(\.tool.rawValue) == ["fill-form", "sign"])
        #expect(s[0].reason == "It has 12 boxes to fill in")
    }
    @Test func onlyASignatureBoxOffersSigningNotFilling() { #expect(ids(pdf { $0.formFields = 1; $0.signatureFields = 1 }).first == "sign") }
    @Test func lockedAndDamagedOfferOnlyTheirFix() {
        #expect(ids(pdf { $0.isLocked = true }) == ["unlock"])
        #expect(ids(pdf { $0.isDamaged = true }) == ["repair"])
        #expect(ids(pdf { $0.isUnlocked = true }).first == "unlock")
    }
    @Test func plainFileStillGetsThree() { #expect(ids(pdf()) == ["sign", "annotate", "to-word"]) }
    @Test func longBookOffersChapters() { #expect(ids(pdf(pages: 240) { $0.chapters = 12 }).first == "split-bookmarks") }

    @Test func severalPDFsMergeFirst() {
        let s = Suggestions.pick(for: [pdf(pages: 2), pdf(pages: 9), pdf(pages: 30)])
        #expect(s.map(\.tool.rawValue) == ["merge", "compress", "encrypt"])
        #expect(s.map(\.title) == ["Merge into one PDF", "Compress all", "Protect all"])
        #expect(s[0].reason == "Combine all 3 in the order you choose")
    }
    @Test func twoAlikeOfferCompareOrMix() {
        #expect(ids(pdf(pages: 8), pdf(pages: 8))[1] == "compare")
        let scan: (inout FileTraits) -> Void = { $0.isScan = true; $0.hasText = false }
        #expect(ids(pdf(pages: 8, scan), pdf(pages: 8, scan))[1] == "interleave")
    }
    @Test func picturesBecomePDFs() {
        #expect(ids(FileTraits(kind: .heic, bytes: 1)) == ["from-heic", "ocr-text"])
        #expect(ids(FileTraits(kind: .png), FileTraits(kind: .png)) == ["from-png", "ocr-text"])
        let mixed = Suggestions.pick(for: [FileTraits(kind: .png), FileTraits(kind: .heic)])
        #expect(mixed.first == Suggestion(tool: "from-jpg", title: "Make one PDF", reason: "All 2 pictures, in the order you choose", preparation: .imagesToJPG))
        let withPDF = Suggestions.pick(for: [pdf(), FileTraits(kind: .jpg)])
        #expect(withPDF.map(\.tool.rawValue) == ["merge"] && withPDF[0].preparation == .imagesToPDF)
    }
    @Test func documentsUseTheirOwnTool() {
        #expect(ids(FileTraits(kind: .word)) == ["from-word"])
        #expect(ids(FileTraits(kind: .csv)) == ["from-excel"])
        #expect(ids(FileTraits(kind: .word), FileTraits(kind: .epub)).isEmpty)
        #expect(ids(FileTraits(kind: nil)).isEmpty)
    }
    /// Every kind the app can open leads somewhere, and nothing is offered that can't take the files.
    @Test func everyKindLeadsSomewhere() {
        for kind in FileKind.allCases where kind != .certificate {
            let s = Suggestions.pick(for: [FileTraits(kind: kind, bytes: 5000, pages: 1)])
            #expect((1...Suggestions.limit).contains(s.count), "\(kind)")
            for x in s { #expect(Catalog.tool(x.tool)?.accepts([kind], count: 1) == true, "\(x.tool)") }
        }
    }
    @Test func tooManyFilesAreNotOffered() { #expect(Suggestions.pick(for: Array(repeating: pdf(), count: 51)).isEmpty) }
}

@Suite struct WordingTests {
    @Test func sizes() {
        #expect(Wording.size(38_200_000) == "38 MB")
        #expect(Wording.size(180_400) == "180 KB")
        #expect(Wording.size(0) == "0 KB")
        #expect(Wording.size(12) == "1 KB")
        #expect(Wording.size(999_960) == "1 MB")
        #expect(Wording.size(9_990_000) == "10 MB")
        #expect(Wording.size(4_200_000).hasSuffix(" MB"))
    }
    @Test func factsLine() {
        #expect(Wording.facts(pages: 14, bytes: 38_000_000, extra: "today") == "14 pages, 38 MB, today")
        #expect(Wording.facts(pages: 1, bytes: 2000) == "1 page, 2 KB")
        #expect(Wording.facts(pages: nil, bytes: 2000) == "2 KB")
    }
    @Test func leftOutFilesAreMentioned() {
        #expect(Wording.leftOut(photos: 0, otherKinds: 0) == nil && Wording.overLimit(0, max: 50) == nil)
        #expect(Wording.leftOut(photos: 1, otherKinds: 0) == "1 photo couldn't be loaded. Check your connection and add it again")
        #expect(Wording.leftOut(photos: 3, otherKinds: 0) == "3 photos couldn't be loaded. Check your connection and add them again")
        #expect(Wording.leftOut(photos: 0, otherKinds: 2) == "2 files were left out. This tool can't open that kind")
        #expect(Wording.overLimit(10, max: 50) == "10 files were left out. This tool takes up to 50 files")
        #expect(Wording.overLimit(1, max: 1) == "1 file was left out. This tool takes one file at a time")
    }
    @Test func days() throws {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = try #require(TimeZone(identifier: "UTC")); c.locale = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_767_096_000) // Tuesday 30 December 2025, noon
        let day = 86_400.0
        #expect(Wording.day(now, now: now, calendar: c) == "today")
        #expect(Wording.day(now - 0.6 * day, now: now, calendar: c) == "yesterday")
        #expect(Wording.day(now - 3 * day, now: now, calendar: c) == "Saturday")
        #expect(Wording.day(now - 30 * day, now: now, calendar: c) == "Nov 30")
        #expect(Wording.day(now - 400 * day, now: now, calendar: c).contains("2024"))
        #expect(Wording.day(now + day, now: now, calendar: c) == "today")
    }
    @Test func nicknamesNameTheWordThatMatched() throws {
        let compress = try #require(Catalog.tool("compress"))
        let n = try #require(Wording.nicknames(of: compress, matching: "shrink"))
        #expect(n.match == "shrink" && n.others == ["smaller", "reduce"])
        #expect(Wording.nicknames(of: compress, matching: "compress") == nil)
    }
}

@Suite struct LinkTests {
    @Test func toolLinks() throws {
        #expect(DeepLink.tool(in: try #require(URL(string: "pdf100://tool/compress"))) == "compress")
        #expect(DeepLink.tool(in: try #require(URL(string: "pdf100://tool/nothing"))) == nil)
        #expect(DeepLink.tool(in: try #require(URL(string: "https://tool/compress"))) == nil)
        for tool in Catalog.all { #expect(DeepLink.url(for: tool.id).flatMap(DeepLink.tool) == tool.id) }
    }
    @Test func webAddresses() {
        #expect(WebAddress.url(from: " example.com/a.pdf ")?.absoluteString == "https://example.com/a.pdf")
        #expect(WebAddress.url(from: "http://example.com")?.absoluteString == "https://example.com")
        for bad in ["", "hello", "two words.com", "ftp://example.com/x", "https://"] { #expect(WebAddress.url(from: bad) == nil, "\(bad)") }
    }
}

@Suite struct HistoryTests {
    @Test func recentIsNewestFirstWithoutRepeats() {
        var h = ToolHistory()
        for id: ToolID in ["merge", "sign", "compress", "merge", "no-such-tool"] { h.record(id) }
        #expect(h.recent().map(\.id) == ["merge", "compress", "sign"])
    }
    @Test func quickToolsLearnFromUse() {
        var h = ToolHistory()
        #expect(h.quick().map(\.id) == ["merge", "compress", "sign"])
        h.record("ocr")
        #expect(h.quick().map(\.id) == ["merge", "compress", "sign"])
        h.record("ocr")
        #expect(h.quick().map(\.id) == ["ocr", "merge", "compress"])
    }
    @Test func searchesAreKeptOnce() {
        var s = SearchHistory()
        for q in ["rotate", "a", "password", "Rotate ", "x1", "x2", "x3", "x4"] { s.record(q) }
        #expect(s.words == ["x4", "x3", "x2", "x1", "Rotate"])
    }
}

@Suite struct VectorPathTests {
    @Test func readsTheLogosPathLanguage() {
        #expect(VectorPath.parse("M-20,20 V-118 L0,-190 H7Z") == [.move(-20, 20), .line(-20, -118), .line(0, -190), .line(7, -190), .close])
        #expect(VectorPath.parse("M234,486 Q234,430 290,430") == [.move(234, 486), .quad(cx: 234, cy: 430, x: 290, y: 430)])
        #expect(VectorPath.parse("M328.43 867.29L308 790ZM1 2") == [.move(328.43, 867.29), .line(308, 790), .close, .move(1, 2)])
        #expect(VectorPath.parse("").isEmpty)
    }
}

#if canImport(PDFKit) && canImport(UIKit)
import PDFKit
import UIKit

@MainActor @Suite struct LibraryTests {
    private func write(_ name: String, in folder: URL) throws -> URL { let url = folder.appending(path: name); try Data(name.utf8).write(to: url); return url }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "LibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    @Test func addingIsAllOrNothing() throws {
        let from = try folder(), to = try folder()
        let a = try write("a.pdf", in: from), kept = try write("kept.pdf", in: to)
        #expect(throws: (any Error).self) { try Library.copy([kept, a, from.appending(path: "missing.pdf")], to: to) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: to.path) == ["kept.pdf"])
        #expect(try Library.copy([kept, a, a], to: to).map(\.lastPathComponent) == ["kept.pdf", "a.pdf", "a 2.pdf"])
        #expect(FileManager.default.fileExists(atPath: a.path))
    }
    @Test func namesNeverHideAFileAndUndoFindsAFreeOne() async throws {
        let library = Library(), name = "LibraryTests-\(UUID().uuidString)"
        let url = try write("\(name).pdf", in: Library.folder)
        try library.rename(LibraryItem(url: url, size: 1, date: Date()), to: ".\(name) b")
        let renamed = Library.folder.appending(path: "\(name) b.pdf")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        let undo = try library.delete(LibraryItem(url: renamed, size: 1, date: Date()))
        #expect(!FileManager.default.fileExists(atPath: renamed.path))
        // Another file took the name in the meantime.
        _ = try write("\(name) b.pdf", in: Library.folder)
        #expect(undo())
        let second = Library.folder.appending(path: "\(name) b 2.pdf")
        #expect(FileManager.default.fileExists(atPath: second.path) && !undo())
        for u in [renamed, second] { try FileManager.default.removeItem(at: u) }
    }
    @Test func anOpenToolIsNoticedOnHomeToo() {
        let app = AppModel(), file = InputFile(url: URL(fileURLWithPath: "/a.pdf"))
        #expect(!app.hasOpenTool)
        app.homePath = [.tool("merge", [file]), .files([file])]
        #expect(app.hasOpenTool)
        app.tab = .files
        #expect(app.hasOpenTool)
        app.homePath = [.files([file])]
        #expect(!app.hasOpenTool)
    }
}

@Suite struct FileReaderTests {
    private func file(_ name: String = "Test", pages: Int = 2, draw: @escaping (UIGraphicsPDFRendererContext) -> Void) throws -> InputFile {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { c in for _ in 0..<pages { c.beginPage(); draw(c) } }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name).pdf")
        try data.write(to: url)
        return InputFile(url: url)
    }
    private func picture(_ size: CGFloat = 60) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: size, height: size / 2)) }
    }
    @Test func textIsNotAScan() throws {
        let t = FileReader.traits(for: try file { _ in ("Hello there" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: nil) })
        #expect(t.hasText && !t.isScan && t.pages == 2 && t.bytes > 0)
    }
    @Test func pagesOfPicturesAreAScan() throws {
        let image = picture()
        let t = FileReader.traits(for: try file { _ in image.draw(in: CGRect(x: 0, y: 0, width: 300, height: 400)) })
        #expect(!t.hasText && t.isScan)
        #expect(Suggestions.pick(for: [t]).first?.tool == "ocr")
    }
    @Test func blankPagesAreNeither() throws {
        let t = FileReader.traits(for: try file { _ in })
        #expect(t.hasText && !t.isScan)
    }
    @Test func lockedAndDamaged() throws {
        let plain = try file { _ in ("Secret" as NSString).draw(at: .zero, withAttributes: nil) }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        let doc = try #require(PDFDocument(url: plain.url))
        #expect(doc.write(to: url, withOptions: [.userPasswordOption: "a1", .ownerPasswordOption: "a1"]))
        #expect(FileReader.traits(for: InputFile(url: url)).isLocked)
        #expect(FileReader.traits(for: InputFile(url: url, password: "no")).isLocked)
        #expect(FileReader.traits(for: InputFile(url: url, password: "a1")).isUnlocked)
        let broken = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try Data("not a pdf".utf8).write(to: broken)
        #expect(FileReader.traits(for: InputFile(url: broken)).isDamaged)
    }
    @Test func samplesAreSpreadOut() {
        #expect(FileReader.spread(8, over: 3) == [0, 1, 2])
        #expect(FileReader.spread(4, over: 100) == [0, 25, 50, 75])
        #expect(FileReader.spread(8, over: 0).isEmpty)
    }
    @Test func picturesAreConvertedToFitTheTool() async throws {
        let png = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try #require(picture().pngData()).write(to: png)
        #expect(await Intake.fit([png], to: [.png]) == [png])
        let jpg = try #require(await Intake.fit([png], to: [.jpg]).first)
        #expect(jpg.pathExtension == "jpg" && UIImage(contentsOfFile: jpg.path) != nil)
        #expect(await Intake.fit([png], to: [.pdf]).isEmpty)
    }
    @Test func pageSizeReachesToolsThatAskForOne() throws {
        let word = try #require(Catalog.tool("from-word")), compress = try #require(Catalog.tool("compress"))
        #expect(Preferences.papers.map(\.id).contains(Preferences.options(for: word).string("paper")))
        #expect(Preferences.options(for: compress) == OptionValues(defaultsFor: compress))
    }
}
#endif
