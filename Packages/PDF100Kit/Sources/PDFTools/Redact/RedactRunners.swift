import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tool 90: removes what lies under the boxes a person drew.
struct RedactRunner: ToolRunner {
    static let tools: [ToolID] = ["redact"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        var notes = EditSupport.notes(doc)
        var groups: [(page: Int, rects: [PageMark.Rect])] = []
        for g in EditSupport.marks(job, pageCount: doc.pageCount) {
            let rects = g.marks.filter { $0.kind == .redact && $0.rect.width > 0 && $0.rect.height > 0 }.map(\.rect)
            if !rects.isEmpty { groups.append((page: g.page, rects: rects)) }
        }
        guard !groups.isEmpty else { throw ToolError("Nothing is marked yet", "Draw a box over what should disappear first.") }
        let redactor = Redactor(doc), steps = Double(groups.count) * 2
        for (n, g) in groups.enumerated() {
            try Task.checkCancellation()
            let geometry = doc.geometry(ofPage: g.page)
            try autoreleasepool { try redactor.clear(g.rects.map(geometry.box), page: g.page) }
            job.report(ToolProgress(Double(n + 1) / steps, "Page \(n + 1) of \(groups.count)"))
        }
        let data = try redactor.finish { n, total in job.report(ToolProgress(0.5 + Double(n) / Double(total) / 2, "Checking page \(n) of \(total)")) }
        notes += redactor.notes
        let count = groups.reduce(0) { $0 + $1.rects.count }
        let pages = groups.count == 1 ? "page \(groups[0].page + 1)" : "\(groups.count) pages"
        let url = try job.save(data, "\(file.name) redacted")
        return ToolResult(files: [url], message: "\(EditSupport.count(count, "area", "areas")) removed on \(pages). We checked the new copy, and nothing is left under the boxes.", notes: uniqueNotes(notes))
    }
}

/// Tool 91: finds private details and removes them.
struct AutoRedactRunner: ToolRunner {
    static let tools: [ToolID] = ["auto-redact"]

    private struct Hit {
        let kind: SensitiveText.Kind, text: String, boxes: [ContentRect]
        /// The same detail, found a second way.
        func isSame(_ o: Hit) -> Bool { kind == o.kind && boxes.contains { b in o.boxes.contains { $0.overlaps(b) } } }
    }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let o = job.options
        var kinds: Set<SensitiveText.Kind> = []
        for (id, kind) in [("emails", SensitiveText.Kind.email), ("phones", .phone), ("cards", .card), ("ids", .id), ("dates", .date)] where o.bool(id) { kinds.insert(kind) }
        let search = SensitiveText(kinds: kinds, words: o.strings("words"))
        guard !search.kinds.isEmpty else { throw ToolError("Nothing to look for", "Turn on at least one kind of detail, or add a word.") }

        var urls: [URL] = [], notes: [String] = [], unchanged: [String] = [], totals: [SensitiveText.Kind: Int] = [:]
        var perFile: [ReportRow] = [], scans = 0
        try job.eachFile { file, send in
            let doc = try PDFSource.structure(file)
            guard doc.pageCount > 0 else { throw ToolError.damaged }
            let about = EditSupport.notes(doc), redactor = Redactor(doc)
            var reader: ScanReader?, found = 0
            var seen: Set<String> = []
            func key(_ h: Hit) -> String { "\(h.kind) \(h.text.lowercased())" }
            func count(_ hits: [Hit]) { for h in hits { totals[h.kind, default: 0] += 1; found += 1; for t in h.text.split(separator: "\n") { seen.insert("\(h.kind) \(t.lowercased())") }; seen.insert(key(h)) } }
            for i in 0..<doc.pageCount {
                try Task.checkCancellation()
                try autoreleasepool {
                    let content = try PageContent(document: doc, page: i, paths: false), g = doc.geometry(ofPage: i)
                    var hits = Self.hits(in: content, search)
                    count(hits)
                    if Self.hasPictures(content, g) {
                        if reader == nil { reader = try ScanReader(file) }
                        if let page = reader?.document.page(at: i) {
                            scans += 1
                            // Hidden text of a scan and the words in its picture say the same thing. Clear both, count them once.
                            let read = try Self.hits(on: page, g, search)
                            count(read.filter { r in !hits.contains { $0.isSame(r) } })
                            hits += read
                        }
                    }
                    let fields = Self.fieldHits(doc.page(i), search), said = Self.commentHits(doc.page(i), search)
                    count(fields)
                    // A mail link usually lies on top of the address it opens.
                    count(said.filter { r in !hits.contains { $0.isSame(r) } })
                    redactor.forget(said.map(\.text))
                    hits += fields
                    guard !hits.isEmpty else { return }
                    try redactor.clear(hits.flatMap(\.boxes), page: i, quotes: hits.map(\.text))
                    // Look again: in odd files, taking something out can bring letters together that were apart.
                    for _ in 0..<3 {
                        let left = Self.hits(in: try PageContent(document: doc, page: i, paths: false), search)
                        if left.isEmpty { return }
                        try redactor.clear(left.flatMap(\.boxes), page: i, quotes: left.map(\.text))
                    }
                    if !Self.hits(in: try PageContent(document: doc, page: i, paths: false), search).isEmpty { throw Redactor.unsafe(i) }
                }
                send(Double(i + 1) / Double(doc.pageCount) * 0.8, "Page \(i + 1) of \(doc.pageCount)")
            }
            // What a page already showed is not a second find.
            let details = Self.detailHits(doc, search).filter { seen.insert(key($0)).inserted }
            count(details)
            redactor.forget(details.map(\.text))
            perFile.append(ReportRow(file.name, found == 0 ? "Nothing found" : EditSupport.count(found, "find", "finds")))
            guard found > 0 else { unchanged.append(file.name); return }
            let data = try redactor.finish { n, total in send(0.8 + 0.2 * Double(n) / Double(total), "Checking page \(n) of \(total)") }
            notes += about + redactor.notes
            urls.append(try job.save(data, "\(file.name) redacted"))
        }
        let looked = search.kinds.sorted { $0.rawValue < $1.rawValue }
        var report = [ReportSection("What was found", looked.map { ReportRow($0.heading, String(totals[$0] ?? 0)) })]
        if job.files.count > 1 { report.append(ReportSection("Files", perFile)) }
        if scans > 0 { notes.append("Words in pictures were read from the picture. Blurry or handwritten words can be missed, so check those pages.") }
        guard !urls.isEmpty else {
            return ToolResult(files: [], message: "Nothing to redact was found, so no copy was made.", notes: uniqueNotes(notes), report: report)
        }
        for name in unchanged { notes.append("Nothing was found in \(name), so no copy was made.") }
        let list = looked.filter { (totals[$0] ?? 0) > 0 }.map { EditSupport.count(totals[$0] ?? 0, $0.title(1), $0.title(2)) }
        let words = list.count > 1 ? list.dropLast().joined(separator: ", ") + " and " + (list.last ?? "") : list.first ?? ""
        return ToolResult(files: urls, message: "Removed \(words). Check every page before you share it.", notes: uniqueNotes(notes), report: report)
    }

    private static func hits(in content: PageContent, _ search: SensitiveText) -> [Hit] {
        var index = PageTextIndex()
        index.add(content)
        return hits(index, search)
    }
    private static func hits(_ index: PageTextIndex, _ search: SensitiveText) -> [Hit] {
        search.matches(in: index.text).map { m in Hit(kind: m.kind, text: m.text, boxes: index.boxes(m.range)) }.filter { !$0.boxes.isEmpty }
    }
    /// Worth reading: a scan, or a photo large enough to hold words.
    private static func hasPictures(_ content: PageContent, _ g: PageGeometry) -> Bool {
        content.images.contains { $0.box.intersection(g.visible).area > g.visible.area * 0.04 }
    }
    private static func hits(on page: PDFPage, _ g: PageGeometry, _ search: SensitiveText) throws -> [Hit] {
        let image = try PageImage.render(page, dpi: 250)
        let lines = try ScanReader.words(image, width: g.displayWidth, height: g.displayHeight)
        var index = PageTextIndex()
        index.add(lines.map { line in
            line.map { w -> (text: String, box: ContentRect) in
                // A little more than the letters, because recognized boxes can be tight.
                let pad = w.box.height * 0.12
                return (text: w.text, box: g.box(PageMark.Rect(x: w.box.x0 - pad, y: w.box.y0 - pad, width: w.box.width + 2 * pad, height: w.box.height + 2 * pad)))
            }
        })
        return hits(index, search)
    }
    /// Form values. The whole field is cleared, because its value can't be cut in place.
    private static func fieldHits(_ page: PDFObject, _ search: SensitiveText) -> [Hit] {
        (page["/Annots"]?.array ?? []).compactMap { a -> Hit? in
            guard a["/Subtype"]?.name == "/Widget", let rect = ContentRect(a["/Rect"]?.numbers), rect.area > 0 else { return nil }
            var seen: Set<String> = []
            // The value can also belong to the group the field is in.
            let found = (DocumentRedaction.texts(of: a) + [a.inherited("/V")?.string].compactMap { $0 }).flatMap { search.matches(in: $0) }.filter { seen.insert($0.text).inserted }
            return found.first.map { Hit(kind: $0.kind, text: found.map(\.text).joined(separator: "\n"), boxes: [rect]) }
        }
    }
    /// Comments and links. Those go as a whole, and what they are attached to stays.
    private static func commentHits(_ page: PDFObject, _ search: SensitiveText) -> [Hit] {
        var out: [Hit] = []
        for a in page["/Annots"]?.array ?? [] {
            let type = a["/Subtype"]?.name
            guard type != "/Widget", type != "/Popup", let rect = ContentRect(a["/Rect"]?.numbers) else { continue }
            // A comment often holds its words two or three times.
            var seen: Set<String> = []
            for t in DocumentRedaction.texts(of: a) {
                out += search.matches(in: t).filter { seen.insert("\($0.kind) \($0.text)").inserted }.map { Hit(kind: $0.kind, text: $0.text, boxes: [rect]) }
            }
        }
        return out
    }
    /// Chapter titles, the file's own details, such as its author, and everything else that no page shows.
    private static func detailHits(_ doc: QPDFDocument, _ search: SensitiveText) -> [Hit] {
        func titles(_ l: [Outlines.Item]) -> [String] { l.flatMap { [$0.title] + titles($0.children) } }
        var texts = titles(Outlines.read(doc))
        if let info = doc.trailer["/Info"], info.isDictionary { for key in info.keys where key != "/CreationDate" && key != "/ModDate" { if let v = info[key]?.string { texts.append(v) } } }
        texts += DocumentRedaction.hiddenTexts(doc)
        return texts.flatMap { search.matches(in: $0) }.map { Hit(kind: $0.kind, text: $0.text, boxes: []) }
    }
}
