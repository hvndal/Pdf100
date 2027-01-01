import Foundation
import ToolModel
#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import PDF100
import PDFTools

/// What each tool gets to work on, and what should come out.
private struct Case {
    let id: ToolID
    var files: [String]
    var options: [String: OptionValue] = [:]
    var payload: ToolPayload = .none
    /// Pages of the first PDF that comes out, if that is certain.
    var pages: Int?
    /// How many files come out, if that is certain.
    var count: Int?
    /// Words that must be in what comes out.
    var words: [String] = []
}

/// Runs all 100 tools on realistic files, in the app's own process on a simulated iPhone.
/// If a folder named every-tool-out lies beside the project, the finished files are kept there for a closer look.
@Suite(.serialized) struct EveryToolTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let samples = root.appending(path: "Tests/Samples"), out = root.appending(path: "every-tool-out")
    private static let isHere = FileManager.default.fileExists(atPath: samples.appending(path: "Lease agreement.pdf").path)

    private static let lease = "Lease agreement.pdf", city = "The Quiet City.pdf", invoice = "Invoice 2048.pdf", quote = "Kitchen quote.pdf", letter = "Old letter scan.pdf", trip = "Trip plan.docx"
    private static func mark(_ kind: PageMark.Kind, _ x: Double, _ y: Double, _ w: Double, _ h: Double, page: Int = 0, color: String = "#1B1A1C") -> PageMark {
        PageMark(page: page, rect: PageMark.Rect(x: x, y: y, width: w, height: h), kind: kind, color: color)
    }
    private static func logo() -> Data { (try? Data(contentsOf: samples.appending(path: "Logo.png"))) ?? Data() }

    // In groups, because the compiler struggles with one list of a hundred.
    private static func cases() -> [Case] {
        var all: [Case] = organize
        all += layout
        all += export
        all += create
        all += scan
        all += edit
        all += protect
        return all
    }
    private static var organize: [Case] { [
            Case(id: "merge", files: [lease, invoice, quote], pages: 5, count: 1, words: ["Residential", "Northlight"]),
            Case(id: "interleave", files: ["Fronts.pdf", "Backs.pdf"], pages: 3, count: 1),
            Case(id: "split-ranges", files: [city], payload: .parts([0...2, 3...8]), pages: 3, count: 2),
            Case(id: "split-every", files: [city], pages: 2, count: 5),
            Case(id: "split-size", files: ["Mixed stack scan.pdf"], options: ["megabytes": .number(0.5)]),
            Case(id: "split-bookmarks", files: [city]),
            Case(id: "split-single", files: [lease], count: 1),
            Case(id: "extract", files: [city], payload: .selection([0, 3]), pages: 2, count: 1),
            Case(id: "delete-pages", files: [lease], payload: .selection([1]), pages: 2, count: 1),
            Case(id: "reorder", files: [lease], payload: .pages([PageSlot(source: 2), PageSlot(source: 0), PageSlot(source: 1)]), pages: 3, count: 1),
            Case(id: "duplicate-pages", files: [lease], payload: .selection([0]), pages: 4, count: 1),
            Case(id: "reverse", files: [lease], pages: 3, count: 1),
            Case(id: "rotate", files: [lease], payload: .pages([PageSlot(source: 0, rotation: 90), PageSlot(source: 1), PageSlot(source: 2)]), pages: 3, count: 1),
            Case(id: "insert-pages", files: [lease], options: ["style": .string("lined"), "count": .number(2)], pages: 5, count: 1),
            Case(id: "remove-blank", files: ["Draft with blank pages.pdf"], pages: 9, count: 1),
            Case(id: "compare", files: [lease, "Lease agreement, new version.pdf"], count: 1),
    ] }
    private static var layout: [Case] { [
            Case(id: "crop", files: [quote], payload: .marks([mark(.crop, 50, 50, 500, 500)]), pages: 1, count: 1),
            Case(id: "trim-margins", files: [quote], pages: 1), Case(id: "resize", files: [lease], pages: 3), Case(id: "margins", files: [invoice], pages: 1),
            Case(id: "n-up", files: [city], pages: 5), Case(id: "booklet", files: [city], pages: 6), Case(id: "poster", files: [quote]), Case(id: "scale", files: [invoice], pages: 1),
            Case(id: "grayscale", files: [quote], pages: 1, words: ["kitchen"]), Case(id: "dark-mode", files: [city], pages: 9), Case(id: "adjust-colors", files: [letter], options: ["contrast": .number(30)], pages: 1),
            Case(id: "page-numbers", files: [city], options: ["format": .string("of")], pages: 9), Case(id: "bates", files: [lease, invoice], options: ["prefix": .string("GC-")], pages: 3, count: 2),
            Case(id: "header-footer", files: [lease], options: ["header": .string("Copy for the owner"), "footer": .string("{page} of {pages}")], pages: 3, words: ["Copy for the owner"]),
    ] }
    private static var export: [Case] { [
            Case(id: "to-epub", files: [city]), Case(id: "to-markdown", files: [city]), Case(id: "to-text", files: [lease]), Case(id: "to-rtf", files: [lease]), Case(id: "to-html", files: [city]), Case(id: "to-xml", files: [invoice]),
            Case(id: "to-word", files: [city]), Case(id: "to-powerpoint", files: [city]), Case(id: "to-csv", files: [quote]), Case(id: "to-cbz", files: [city]),
            Case(id: "to-png", files: [lease]), Case(id: "to-jpg", files: [lease], count: 3), Case(id: "to-webp", files: [quote], count: 1), Case(id: "to-heic", files: [quote], count: 1), Case(id: "to-tiff", files: [lease], count: 1),
            Case(id: "to-bmp-gif", files: [lease], options: ["format": .string("animated")], count: 1), Case(id: "to-archive", files: [lease], pages: 3), Case(id: "to-long-image", files: [lease], count: 1), Case(id: "extract-images", files: [letter], count: 1),
    ] }
    private static var create: [Case] { [
            Case(id: "from-jpg", files: ["House.jpg"], pages: 1), Case(id: "from-png", files: ["House.png"], pages: 1), Case(id: "from-heic", files: ["House.heic"], pages: 1), Case(id: "from-webp", files: ["House.webp"], pages: 1),
            Case(id: "from-tiff", files: ["House.tiff"], pages: 2), Case(id: "from-bmp", files: ["House.bmp"], pages: 1), Case(id: "from-gif", files: ["House.gif"]), Case(id: "from-svg", files: ["Logo.svg"], pages: 1),
            Case(id: "from-epub", files: ["Trip plan.epub"], words: ["ferry"]), Case(id: "from-comic", files: ["Comic.cbz"], pages: 3), Case(id: "from-markdown", files: ["Notes.md"], words: ["lettuce"]), Case(id: "from-html", files: ["Web page.html"], words: ["beans"]),
            Case(id: "from-text", files: ["Notes.txt"], words: ["rain"]), Case(id: "from-rtf", files: ["Trip plan.rtf"], words: ["thermos"]), Case(id: "from-word", files: [trip, "Trip plan.doc"], count: 2, words: ["thermos", "naïve"]),
            Case(id: "from-excel", files: ["Budget.xlsx", "Budget.xls", "Stock.csv"], count: 3, words: ["January"]), Case(id: "from-powerpoint", files: ["Talk.pptx", "Talk.ppt"], count: 2, words: ["neighbors"]),
            Case(id: "from-office", files: ["Trip plan.odt", "Budget.ods", "Talk.odp"], count: 3, words: ["thermos"]), Case(id: "from-email", files: ["Message.eml"], words: ["nine"]), Case(id: "from-camera", files: ["House.jpg"], options: ["searchable": .bool(false)], pages: 1),
    ] }
    private static var scan: [Case] { [
            Case(id: "ocr", files: [letter], pages: 1, words: ["swallows"]), Case(id: "ocr-text", files: [letter]), Case(id: "auto-rotate", files: ["Sideways scan.pdf"], pages: 3), Case(id: "deskew", files: [letter], pages: 1),
            Case(id: "clean-scan", files: [letter], pages: 1), Case(id: "split-spreads", files: ["Book spreads scan.pdf"], pages: 4), Case(id: "auto-rename", files: [invoice, letter]), Case(id: "split-blank", files: ["Mixed stack scan.pdf"], count: 3),
    ] }
    private static var edit: [Case] { [
            Case(id: "edit-content", files: [invoice], payload: .marks([mark(.replaceText(original: "Invoice", with: "Receipt"), 60, 150, 250, 70)]), pages: 1),
            Case(id: "add-content", files: [invoice], payload: .marks([mark(.text("Paid on 2 April", size: 18, bold: true, font: "Helvetica"), 72, 640, 240, 30), mark(.image(logo()), 440, 600, 90, 90)]), pages: 1, words: ["Paid on 2 April"]),
            Case(id: "sign", files: [lease], payload: .marks([mark(.ink([ink]), 80, 165, 180, 50, page: 2)]), pages: 3, count: 1),
            Case(id: "fill-form", files: ["Membership form.pdf"], payload: .formValues(["Name": "Ines Calder", "City": "Portland, 97209", "Seeds": "On"]), pages: 1),
            Case(id: "detect-fields", files: ["Paper form.pdf"], pages: 1), Case(id: "flatten", files: ["Membership form.pdf"], pages: 1), Case(id: "watermark-text", files: [quote], pages: 1, words: ["CONFIDENTIAL"]),
            Case(id: "watermark-image", files: [quote], options: ["image": .file(samples.appending(path: "Logo.png"))], pages: 1), Case(id: "stamp", files: [invoice], payload: .marks([mark(.shape(.rectangle, lineWidth: 3, filled: false), 360, 120, 160, 50, color: "#1F8A5B"), mark(.text("PAID", size: 28, bold: true, font: "Helvetica"), 390, 128, 120, 36, color: "#1F8A5B")]), pages: 1),
            Case(id: "annotate", files: [lease], payload: .marks([mark(.highlight([PageMark.Rect(x: 72, y: 300, width: 300, height: 16)]), 72, 300, 300, 16, color: "#FFD84D"), mark(.note("Ask about the garden"), 480, 300, 24, 24)]), pages: 3),
            Case(id: "remove-annotations", files: ["Lease with notes.pdf"], pages: 3), Case(id: "bookmarks", files: [lease], payload: .bookmarks([Bookmark(title: "The home", page: 0), Bookmark(title: "Signatures", page: 2)]), pages: 3),
    ] }
    private static var protect: [Case] { [
            Case(id: "redact", files: ["Contact list.pdf"], payload: .marks([mark(.redact, 60, 200, 490, 40)]), pages: 1), Case(id: "auto-redact", files: ["Contact list.pdf"], pages: 1),
            Case(id: "encrypt", files: [lease], options: ["password": .string("Harbor 27")], count: 1), Case(id: "unlock", files: ["Locked payslip.pdf"], options: ["password": .string("harbor27")], pages: 1), Case(id: "permissions", files: [lease], options: ["password": .string("Harbor 27")], pages: 3),
            Case(id: "scrub", files: ["Draft with blank pages.pdf"], pages: 11), Case(id: "metadata", files: [lease], options: ["title": .string("Lease for 4B"), "author": .string("Maya Ellison")], pages: 3),
            Case(id: "certificate", files: [lease], options: ["certificate": .file(samples.appending(path: "Rosa.p12")), "password": .string("garden")], pages: 3),
            Case(id: "compress", files: ["Mixed stack scan.pdf"], pages: 5), Case(id: "repair", files: ["Damaged invoice.pdf"], pages: 1, words: ["Northlight"]), Case(id: "inspect", files: [lease], payload: .attachments(add: [samples.appending(path: "Stock.csv")], remove: []), pages: 3),
    ] }
    /// A wavy line, as a finger draws it.
    private static let ink = PageMark.Stroke(points: (0...30).map { PageMark.Point(90 + Double($0) * 5, 190 + sin(Double($0) / 2) * 14) }, width: 2)

    @Test(.enabled(if: isHere, "The sample files aren't on this machine")) func everyToolWorksOnRealFiles() async throws {
        let cases = Self.cases(), keep = FileManager.default.fileExists(atPath: Self.out.path)
        #expect(Set(cases.map(\.id)) == Set(Catalog.all.map(\.id)) && cases.count == 100, "Missing: \(Set(Catalog.all.map(\.id)).subtracting(cases.map(\.id))), unknown: \(Set(cases.map(\.id)).subtracting(Catalog.all.map(\.id)))")
        var lines: [String] = []
        for c in cases {
            guard let tool = Catalog.tool(c.id) else { continue }
            let folder = JobFolder(), started = Date()
            var options = OptionValues(defaultsFor: tool)
            for (k, v) in c.options { options[k] = v }
            let files = c.files.map { InputFile(url: Self.samples.appending(path: $0), password: $0.hasPrefix("Locked") ? "harbor27" : nil) }
            for f in files { #expect(FileManager.default.fileExists(atPath: f.url.path), "\(c.id): \(f.name) is missing") }
            let before = files.map { try? Data(contentsOf: $0.url) }
            do {
                let r = try await ToolEngine.run(ToolJob(tool: c.id, files: files, options: options, payload: c.payload, directory: folder.url))
                let took = Date().timeIntervalSince(started)
                check(c, r)
                #expect(files.map { try? Data(contentsOf: $0.url) } == before, "\(c.id) changed the original")
                lines.append("EVERY|\(tool.number)|\(c.id)|ok|\(String(format: "%.1f", took)) s|\(r.files.map(\.lastPathComponent).joined(separator: "; "))|\(r.message)|\(r.notes.joined(separator: " / "))")
                if keep {
                    let to = Self.out.appending(path: "\(String(format: "%03d", tool.number)) \(c.id)")
                    try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                    for f in r.files { try? FileManager.default.copyItem(at: f, to: to.appending(path: f.lastPathComponent)) }
                    if let t = r.text { try? Data(t.utf8).write(to: to.appending(path: "text on screen.txt")) }
                }
            } catch {
                let e = error as? ToolError
                Issue.record("\(c.id): \(e.map { "\($0.title). \($0.message)" } ?? "\(error)")")
                lines.append("EVERY|\(tool.number)|\(c.id)|failed||\(e?.title ?? "\(error)")|\(e?.message ?? "")|")
            }
        }
        for l in lines { print(l.replacingOccurrences(of: "\n", with: " ")) }
        if keep { try? Data(lines.joined(separator: "\n").utf8).write(to: Self.out.appending(path: "results.txt")) }
    }

    private func check(_ c: Case, _ r: ToolResult) {
        #expect(!r.message.isEmpty, "\(c.id) says nothing")
        #expect(!r.files.isEmpty || r.text?.isEmpty == false, "\(c.id) made nothing: \(r.message)")
        if let n = c.count { #expect(r.files.count == n, "\(c.id) made \(r.files.map(\.lastPathComponent))") }
        for f in r.files {
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            #expect(size > 20, "\(c.id): \(f.lastPathComponent) is empty")
            guard f.pathExtension == "pdf" else { continue }
            guard let d = PDFDocument(url: f) else { Issue.record("\(c.id): \(f.lastPathComponent) doesn't open"); continue }
            #expect(c.id == "encrypt" ? d.isLocked : d.pageCount > 0, "\(c.id): \(f.lastPathComponent)")
        }
        guard let first = r.files.first(where: { $0.pathExtension == "pdf" }), let d = PDFDocument(url: first), !d.isLocked else { return }
        if let n = c.pages { #expect(d.pageCount == n, "\(c.id) has \(d.pageCount) pages") }
        let text = (d.string ?? "").precomposedStringWithCompatibilityMapping
        for w in c.words { #expect(text.localizedCaseInsensitiveContains(w), "\(c.id): “\(w)” is missing in \(text.prefix(300))") }
    }
}
#endif
