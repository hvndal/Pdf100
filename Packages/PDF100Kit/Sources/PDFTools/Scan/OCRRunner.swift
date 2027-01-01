import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import QPDFKit
import ToolModel

/// Tools 70 and 71: make scans searchable, and get the words out.
struct OCRRunner: ToolRunner {
    static let tools: [ToolID] = ["ocr", "ocr-text"]
    init() {}
    func run(_ job: ToolJob) async throws -> ToolResult {
        job.tool == "ocr" ? try await searchable(job) : try await text(job)
    }

    // MARK: Searchable

    private struct Made { var url: URL; var added: Int; var had: Int; var empty: Int; var notes: [String] }

    private func searchable(_ job: ToolJob) async throws -> ToolResult {
        let language = job.options.string("language"), skip = job.options.bool("skipText")
        let batch = try await Batch<Made>.run(job) { file, report in
            let document = try PDFSource.structure(file)
            var notes = Saved.warnings(document, file)
            let count = document.pageCount
            var wanted: [Int] = []
            var source = file, temporary: URL?
            defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
            if skip {
                let reader = try PDFSource.document(file)
                for i in 0..<count {
                    try Task.checkCancellation()
                    autoreleasepool { if let p = reader.pageIfAny(at: i), !PageText.isReadable(p, in: document, index: i) { wanted.append(i) } }
                }
            } else {
                wanted = Array(0..<count)
                // Words from an earlier reading are replaced, not doubled.
                var changed = false
                for i in 0..<count where removeHiddenText(document, i) { changed = true }
                if changed {
                    let url = job.directory.appendingPathComponent(".\(UUID().uuidString).pdf")
                    try document.write(to: url)
                    temporary = url
                    source = InputFile(url: url, name: file.name)
                }
            }
            if wanted.isEmpty {
                let url = job.output("\(file.name) searchable", "pdf")
                try document.write(to: url)
                return Made(url: url, added: 0, had: count, empty: 0, notes: notes)
            }
            let total = wanted.count
            let added = try await OCR.makeSearchable(document, pages: wanted, file: source, language: language) { report($0, total) }
            if added == 0, wanted.count == count {
                // Pages with real text gain nothing from reading. That's good news, not a failure.
                let reader = try PDFSource.document(source)
                var alreadyReadable = false
                for i in 0..<count where !alreadyReadable {
                    if let p = reader.pageIfAny(at: i) { alreadyReadable = PageText.isReadable(p, in: document, index: i) }
                }
                if alreadyReadable {
                    let url = job.output("\(file.name) searchable", "pdf")
                    try document.write(to: url)
                    return Made(url: url, added: 0, had: count, empty: 0, notes: notes)
                }
                throw ToolError("No text found", "The pages may be blank, or the scan isn't sharp enough to read.")
            }
            if added < wanted.count { notes.append("\(Saved.pages(wanted.count - added)) in \(file.name) had no text to read.") }
            let url = job.output("\(file.name) searchable", "pdf")
            try document.write(to: url)
            return Made(url: url, added: added, had: count - wanted.count, empty: wanted.count - added, notes: notes)
        }
        let added = batch.done.map(\.value.added).reduce(0, +), had = batch.done.map(\.value.had).reduce(0, +)
        var notes = batch.done.flatMap(\.value.notes) + batch.notes
        if had > 0, added > 0 { notes.append("\(Saved.pages(had)) already had text and stayed as \(had == 1 ? "it was" : "they were").") }
        let empty = batch.done.map(\.value.empty).reduce(0, +)
        let message = added == 0 ? (empty > 0 ? "No more text was found." : "Every page already has text you can search.") : "You can now search and copy text on \(Saved.pages(added))."
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: notes)
    }

    private func removeHiddenText(_ document: QPDFDocument, _ index: Int) -> Bool {
        let page = document.page(index)
        guard let content = page.pageContent else { return false }
        let out = ContentFilter(document: document, mode: .withoutHiddenText).run(content, resources: page.inherited("/Resources"))
        guard out.changed else { return false }
        page["/Contents"] = document.newStream(out.data)
        if let r = out.resources { page["/Resources"] = r }
        return true
    }

    // MARK: Text

    /// The pictures in a file one by one, like `ImageCodec.frames`, for work that suspends in between.
    private struct Frames {
        let source: CGImageSource, count: Int, name: String
        init(_ url: URL) throws {
            name = url.lastPathComponent
            guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(s) > 0 else { throw ToolError.unreadable(name) }
            source = s; count = CGImageSourceGetCount(s)
        }
        func image(_ i: Int) throws -> CGImage {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 6000, kCGImageSourceShouldCacheImmediately: true,
            ]
            return try autoreleasepool {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, i, options as CFDictionary) else { throw ToolError.unreadable(name) }
                return image
            }
        }
    }

    private struct Words { var text: String; var weak: Int }

    private func text(_ job: ToolJob) async throws -> ToolResult {
        let language = job.options.string("language")
        let batch = try await Batch<Words>.run(job) { file, report in
            var pages: [String] = [], weak = 0
            func read(_ image: CGImage) async throws -> String {
                let lines = try await OCR.recognize(image, language: language)
                let letters = lines.reduce(0) { $0 + $1.text.count }
                let sure = lines.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) }
                if letters > 0, sure < Double(letters) * 0.45 { weak += 1 }
                return Self.flow(lines, width: Double(image.width), height: Double(image.height))
            }
            if file.kind == .pdf {
                let document = try PDFSource.document(file), structure = try PDFSource.structure(file)
                let chosen = try PDFSource.selection(job, count: document.pageCount)
                for (n, i) in chosen.enumerated() {
                    try Task.checkCancellation()
                    if let page = document.page(at: i) {
                        let ready = autoreleasepool { PageText.isReadable(page, in: structure, index: i) ? Self.existing(page) : nil }
                        if let ready { pages.append(ready) } else { pages.append(try await read(autoreleasepool { try PageImage.render(page, dpi: 300) })) }
                    }
                    report(n + 1, chosen.count)
                    await Task.yield()
                }
            } else {
                let frames = try Frames(file.url)
                for i in 0..<frames.count {
                    try Task.checkCancellation()
                    pages.append(try await read(frames.image(i)))
                    report(i + 1, frames.count)
                }
            }
            let text = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard !text.isEmpty else { throw ToolError("No text found", "The pages may be blank, or the picture isn't sharp enough to read.") }
            return Words(text: text, weak: weak)
        }
        let parts = batch.done
        let all = parts.count == 1 ? parts[0].value.text : parts.map { "\($0.file.name)\n\n\($0.value.text)" }.joined(separator: "\n\n\n")
        let url = job.output(parts.count == 1 ? parts[0].file.name : "Text from \(parts.count) files", "txt")
        try Data(all.utf8).write(to: url, options: .atomic)
        var notes = batch.notes
        let weak = parts.map(\.value.weak).reduce(0, +)
        if weak > 0 { notes.append("\(Saved.pages(weak)) \(weak == 1 ? "was" : "were") hard to read, so check the words.") }
        let words = all.split(whereSeparator: \.isWhitespace).count
        return ToolResult(files: [url], message: words == 1 ? "Found 1 word." : "Found \(words) words.", notes: notes, text: all)
    }

    static func flow(_ lines: [OCRLine], width: Double, height: Double) -> String {
        func length(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
        // On a tilted photo the upright box of a long line is much taller than that of a short one. So everything is turned level first.
        let sides = lines.map { (x: Double($0.quad.bottomRight.x - $0.quad.bottomLeft.x) * width, y: Double($0.quad.bottomLeft.y - $0.quad.bottomRight.y) * height) }
        // Short lines hardly show the tilt.
        let longest = sides.map { length($0.x, $0.y) }.max() ?? 0
        let tilts = sides.filter { length($0.x, $0.y) >= longest / 2 }.map { atan2($0.y, $0.x) }.sorted()
        let tilt = tilts.isEmpty ? 0 : tilts[tilts.count / 2]
        return TextFlow.text(lines.map { l in
            let corners = [l.quad.topLeft, l.quad.bottomLeft, l.quad.topRight, l.quad.bottomRight].map { p in
                let x = Double(p.x) * width, y = (1 - Double(p.y)) * height
                return (x: x * cos(tilt) + y * sin(tilt), y: y * cos(tilt) - x * sin(tilt))
            }
            let left = corners.map(\.x).min() ?? 0, right = corners.map(\.x).max() ?? 0
            let middle = corners.map(\.y).reduce(0, +) / 4, tall = length(corners[0].x - corners[1].x, corners[0].y - corners[1].y)
            return TextFlow.Line(text: l.text, left: left, top: middle - tall / 2, width: right - left, height: tall)
        })
    }

    /// Text the page already has, in reading order.
    static func existing(_ page: PDFPage) -> String { CJKRadicals.fold(raw(page)) }
    private static func raw(_ page: PDFPage) -> String {
        let g = page.uprightGeometry
        guard let all = page.selection(for: page.bounds(for: .cropBox)) else { return page.string ?? "" }
        var lines: [TextFlow.Line] = []
        for s in all.selectionsByLine() {
            let b = s.bounds(for: page)
            guard let text = s.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let r = g.fromTop([Double(b.minX), Double(b.minY), Double(b.maxX), Double(b.maxY)])
            lines.append(TextFlow.Line(text: text, left: r.left, top: r.top, width: r.width, height: r.height))
        }
        let text = TextFlow.text(lines)
        return text.isEmpty ? page.string ?? "" : text
    }
}
