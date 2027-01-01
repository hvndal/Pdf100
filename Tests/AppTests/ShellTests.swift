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
    /// With more files than any tool takes, the tools are still offered and say how many they take.
    @Test func tooManyFilesStillGetTheirTools() {
        func picks(_ n: Int, _ file: FileTraits) -> [Suggestion] { Suggestions.pick(for: Array(repeating: file, count: n)) }
        #expect(picks(50, pdf()).map(\.tool.rawValue) == ["merge", "compress", "encrypt"] && picks(50, pdf())[0].reason == "Combine all 50 in the order you choose")
        #expect(picks(51, pdf()).map(\.tool.rawValue) == ["merge", "compress", "encrypt"])
        #expect(picks(51, pdf()).allSatisfy { $0.reason == "Takes the first 50 of your 51 files" })
        #expect(picks(21, FileTraits(kind: .word)).map(\.reason) == ["Takes the first 20 of your 21 files"])
        #expect(picks(201, FileTraits(kind: .jpg)).map(\.tool.rawValue) == ["from-jpg"])
        let mixed = Suggestions.pick(for: Array(repeating: FileTraits(kind: .png), count: 200) + [FileTraits(kind: .heic)])
        #expect(mixed.first == Suggestion(tool: "from-jpg", title: "Make one PDF", reason: "Takes the first 200 of your 201 files", preparation: .imagesToJPG))
        let withPicture = Suggestions.pick(for: Array(repeating: pdf(), count: 50) + [FileTraits(kind: .jpg)])
        #expect(withPicture.map(\.reason) == ["Takes the first 50 of your 51 files"] && withPicture.first?.tool == "merge")
        let sixty = (1...60).map { InputFile(url: URL(fileURLWithPath: "/\($0).pdf")) }
        #expect(FileTools.all(for: sixty).contains { $0.id == "merge" } && FileTools.all(for: sixty).allSatisfy { $0.input.max == 50 })
        // Comparing takes two. Three are not "too many files", they are the wrong tool.
        #expect(!FileTools.all(for: Array(sixty.prefix(3))).contains { $0.id == "compare" })
    }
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
    @Test func oneFileHasANameAndMoreHaveANumber() {
        #expect(Wording.deleted(["Lease"]) == "Lease was deleted" && Wording.deleted(["Lease", "Bill"]) == "2 files were deleted")
        #expect(Wording.added(["Lease"]) == "Lease was added to Files" && Wording.added(["a", "b", "c"]) == "3 files were added to Files")
        #expect(Wording.notBroughtBack(["Lease"]) == "Lease couldn't be brought back. Tap Undo to try again")
        #expect(Wording.stillWaiting(["a", "b"]) == "2 files couldn't be added. Free up some space, then open PDF 100 again")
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

/// Files that arrive without an ending, or with one that says nothing, are judged by what is in them.
@Suite struct FileContentsTests {
    private func kind(_ head: String, _ tail: String = "") -> FileKind? { FileContents.kind(head: Data(head.utf8), tail: Data(tail.utf8)) }
    @Test func firstBytesSayWhatItIs() {
        #expect(kind("%PDF-1.7") == .pdf && kind("\n\n%PDF-1.4") == .pdf)
        #expect(FileContents.kind(head: Data([0xFF, 0xD8, 0xFF, 0xE0]), tail: Data()) == .jpg)
        #expect(FileContents.kind(head: Data([0x89, 0x50, 0x4E, 0x47, 0x0D]), tail: Data()) == .png)
        #expect(kind("GIF89a") == .gif && kind("RIFF1234WEBPVP8 ") == .webp && kind("RIFF1234WAVE") == nil)
        #expect(kind("\0\0\0\u{18}ftypheic") == .heic && kind("\0\0\0\u{18}ftypisom") == nil)
        #expect(kind("{\\rtf1") == .rtf && kind("hello") == nil && kind("") == nil)
        #expect(kind("PK\u{3}\u{4}", "...word/document.xml...") == .word && kind("PK", "xl/workbook.xml") == .excel && kind("PK", "ppt/presentation.xml") == .powerpoint && kind("PK", "notes.txt") == nil)
        #expect(kind("PK" + String(repeating: ".", count: 28) + "mimetypeapplication/epub+zip") == .epub)
    }
    @Test func namesGetTheRightEnding() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FileContents-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, text, expected) in [("statement", "%PDF-1.7", "statement.pdf"), ("get.php", "%PDF-1.7", "get.pdf"), ("Invoice 12.03.2024", "%PDF-1.7", "Invoice 12.03.2024.pdf"), ("notes.txt", "%PDF-1.7", "notes.txt"), ("archive.zip", "PK", "archive.zip")] {
            let url = folder.appending(path: name)
            try Data(text.utf8).write(to: url)
            #expect(FileContents.name(for: url) == expected)
        }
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
import SwiftUI
import UIKit

@MainActor @Suite struct HiddenTabTests {
    private struct OneTab: View {
        let isHidden: Bool
        var body: some View { NavigationStack { Text("Home").background(Silencer(isHidden: isHidden)) } }
    }
    /// UI tests list hidden things too, so this asks the navigation stack itself.
    @Test func voiceOverSkipsATabNobodyCanSee() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: OneTab(isHidden: false)), window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        func stack(in c: UIViewController) -> UINavigationController? { c as? UINavigationController ?? c.children.compactMap { stack(in: $0) }.first }
        for hidden in [false, true, false] {
            host.rootView = OneTab(isHidden: hidden)
            var tries = 0
            while stack(in: host)?.view.accessibilityElementsHidden != hidden, tries < 50 { try await Task.sleep(for: .milliseconds(100)); tries += 1 }
            #expect(stack(in: host)?.view.accessibilityElementsHidden == hidden)
        }
    }
}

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
        try library.rename(item(url), to: ".\(name) b")
        let renamed = Library.folder.appending(path: "\(name) b.pdf")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        let gone = try library.delete(item(renamed))
        #expect(!FileManager.default.fileExists(atPath: renamed.path))
        // Another file took the name in the meantime.
        _ = try write("\(name) b.pdf", in: Library.folder)
        #expect(library.bringBack(gone))
        let second = Library.folder.appending(path: "\(name) b 2.pdf")
        #expect(FileManager.default.fileExists(atPath: second.path) && !library.bringBack(gone))
        for u in [renamed, second] { try FileManager.default.removeItem(at: u) }
    }
    // SwiftUI brings a LibraryItem of its own, so this names ours in full.
    private func item(_ url: URL) -> PDF100.LibraryItem { .init(url: url, size: 1, date: Date()) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private var binned: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: Library.bin.path)) ?? []) }

    @Test func oneUndoBringsBackEverythingDeletedJustNow() throws {
        let app = AppModel(), name = "LibraryTests-\(UUID().uuidString)"
        let a = try write("\(name) a.pdf", in: Library.folder), b = try write("\(name) b.pdf", in: Library.folder)
        defer { for u in [a, b] { try? FileManager.default.removeItem(at: u) } }
        let before = binned
        app.delete(item(a))
        #expect(app.toast?.text == "\(name) a was deleted")
        app.delete(item(b))
        #expect(app.toast?.text == "2 files were deleted" && !exists(a) && !exists(b))
        // A plain message waits, so the offer to undo stays.
        app.say("Copied")
        let toast = try #require(app.toast)
        #expect(toast.text == "2 files were deleted")
        toast.undo?()
        app.end(toast)
        #expect(exists(a) && exists(b) && app.toast?.text == "Copied" && binned == before)
    }
    @Test func deletedFilesAreGoneOnceTheOfferIsOver() throws {
        let app = AppModel(), name = "LibraryTests-\(UUID().uuidString)", before = binned
        app.delete(item(try write("\(name) a.pdf", in: Library.folder)))
        #expect(binned.count == before.count + 1)
        app.end(try #require(app.toast))
        #expect(binned == before && app.toast == nil)
        // The next offer is only about the next file, also when another message with an Undo took the place of this one.
        app.delete(item(try write("\(name) b.pdf", in: Library.folder)))
        #expect(app.toast?.text == "\(name) b was deleted")
        app.say("Saved") {}
        #expect(binned == before && app.toast?.text == "Saved")
    }
    @Test func leftoversGoByWhenTheyArrived() throws {
        let inbox = try folder()
        let old = try write("scan.pdf", in: inbox), hidden = try write(".half", in: inbox)
        // Made years ago, here since a moment ago.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1), .creationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: old.path)
        Library.remove(from: inbox, before: Date().addingTimeInterval(-3600))
        #expect(exists(old) && exists(hidden))
        Library.remove(from: inbox, before: Date().addingTimeInterval(60)) { $0.hasPrefix(".") }
        #expect(exists(old) && !exists(hidden))
        Library.remove(from: inbox, before: Date().addingTimeInterval(60))
        #expect(!exists(old))
    }
    @Test func theSameFolderIsKnownThroughALink() throws {
        let real = try folder(), other = try folder(), link = FileManager.default.temporaryDirectory.appending(path: "link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(Library.isSame(real, link) && !Library.isSame(real, other))
        let inbox = FileManager.default.temporaryDirectory.appending(path: "Test-Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        #expect(Library.isHandOver(inbox.appending(path: "a.pdf")) && Library.isHandOver(Library.folder.appending(path: "Inbox/a.pdf")))
        #expect(!Library.isHandOver(Library.folder.appending(path: "a.pdf")) && !Library.isHandOver(real.appending(path: "a.pdf")))
    }
    @Test func sharedFilesComeInInOrderAndMissingOnesAreNamed() async throws {
        let from = try folder(), library = Library(), name = UUID().uuidString
        let pages = try ["Page 10", "Page 2", "Page 1"].map { try write("\(name) \($0).pdf", in: from) }
        let sorted = Library.inOrder(pages)
        #expect(sorted == [pages[2], pages[1], pages[0]])
        let got = await library.take(sorted + [from.appending(path: "gone.pdf")])
        #expect(got.files.map(\.name) == ["\(name) Page 1", "\(name) Page 2", "\(name) Page 10"] && got.missed == ["gone"])
        #expect(pages.allSatisfy { !exists($0) } && got.files.allSatisfy { exists($0.url) })
        for f in got.files { try FileManager.default.removeItem(at: f.url) }
    }
    @Test func stoppingLeavesNothingBehind() async throws {
        let from = try folder(), to = try folder(), a = try write("a.pdf", in: from)
        let work = Task.detached { () -> [URL] in
            while !Task.isCancelled { await Task.yield() }
            return try Library.copy([a], to: to)
        }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: to.path).isEmpty)
    }
    @Test func filesAreFoundByWordsInAnyOrder() {
        let lease = item(URL(fileURLWithPath: "/Lease agreement 2024.pdf"))
        for query in ["", "  ", "lease 2024", "2024 LEASE", "agree pdf"] { #expect(lease.matches(query), "\(query)") }
        #expect(!lease.matches("lease 2023"))
    }
    @Test func arrivingFilesOpenOnHomeAndKeepTheOtherTabsSearch() {
        let app = AppModel(), shell = ShellModel(), file = InputFile(url: URL(fileURLWithPath: "/a.pdf")), new = InputFile(url: URL(fileURLWithPath: "/b.pdf"))
        shell.search(true, on: .home); shell.search(true, on: .tools)
        app.tab = .tools
        app.homePath = [.files([file])]
        app.show([new], shell: shell)
        #expect(app.tab == .home && app.homePath == [.files([new])] && shell.searching == [.tools])
        app.homePath = [.tool("merge", [file])]
        app.show([new], shell: shell)
        #expect(app.homePath == [.tool("merge", [file])] && app.toast?.text == "b was added to Files")
    }
    @Test func newPagesMatchThePaperPeopleBuy() {
        for region in ["en_US", "en_CA", "fr_CA", "es_MX", "en_PH", "es_CO", "es_CL", "es_PR"] { #expect(Preferences.regional(Locale(identifier: region)) == "letter", "\(region)") }
        for region in ["en_GB", "de_DE", "pt_BR", "hi_IN", "he_IL", "ja_JP", "en"] { #expect(Preferences.regional(Locale(identifier: region)) == "a4", "\(region)") }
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
        // See-through parts turn white, not black.
        let clear = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        let nothing = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }.pngData()
        try #require(nothing).write(to: clear)
        let white = try #require(await Intake.fit([clear], to: [.jpg]).first)
        let image = UIImage(contentsOfFile: white.path)?.cgImage
        let drawn = try #require(image)
        let small = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let pixel = try #require(small)
        pixel.draw(drawn, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(pixel.data)
        let red = bytes.load(as: UInt8.self)
        #expect(red > 250)
    }
    @Test func hugePicturesAreMadeSmallerAndFilesWithoutAnEndingAreTaken() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png"), pdf = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let all = CGRect(x: 0, y: 0, width: 7000, height: 70)
        let strip = UIGraphicsImageRenderer(size: all.size, format: format).image { c in UIColor.red.setFill(); c.fill(all) }.pngData()
        try #require(strip).write(to: wide)
        let jpg = try #require(await Intake.fit([wide], to: [.jpg]).first)
        let width = UIImage(contentsOfFile: jpg.path)?.cgImage?.width
        #expect(width == Intake.longest)
        try Data("%PDF-1.7".utf8).write(to: pdf)
        #expect(await Intake.fit([pdf], to: [.pdf]) == [pdf])
        #expect(Intake.isRaw(URL(fileURLWithPath: "/IMG_1.DNG")) && !Intake.isRaw(URL(fileURLWithPath: "/IMG_1.jpg")) && !Intake.isRaw(pdf))
    }
    @Test func pageSizeReachesToolsThatAskForOne() throws {
        let word = try #require(Catalog.tool("from-word")), compress = try #require(Catalog.tool("compress"))
        #expect(Preferences.papers.map(\.id).contains(Preferences.options(for: word).string("paper")))
        #expect(Preferences.options(for: compress) == OptionValues(defaultsFor: compress))
    }
}
#endif
