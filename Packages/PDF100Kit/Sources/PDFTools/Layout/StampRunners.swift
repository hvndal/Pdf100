import CoreGraphics
import CoreText
import Foundation
import QPDFKit
import ToolModel

/// Page numbers, Bates numbers, headers and footers.
struct PageTextRunner: ToolRunner {
    static let tools: [ToolID] = ["page-numbers", "bates", "header-footer"]

    /// A text and its place: "topLeft", "bottomCenter" and so on, with the share of the page width it may fill.
    private struct Item { var text: String; var place: String; var share: CGFloat }

    func run(_ job: ToolJob) async throws -> ToolResult {
        switch job.tool {
        case "bates": return try bates(job)
        case "header-footer": return try headers(job)
        default: return try numbers(job)
        }
    }

    private func numbers(_ job: ToolJob) throws -> ToolResult {
        let format = job.options.string("format"), place = job.options.string("position"), start = max(0, job.options.int("start", 1)), skip = job.options.bool("skipFirst") ? 1 : 0
        let size = CGFloat(min(36, max(6, job.options.double("size", 11)))), color = job.options.string("color")
        var urls: [URL] = [], total = 0, notes: [String] = []
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), count = source.pageCount
            guard count > skip else {
                if job.files.count == 1 { throw ToolError("There's nothing to number", "The file has one page, and the first page is skipped.") }
                notes.append("\(file.name) has one page, and the first page is skipped, so there's no new copy.")
                return
            }
            let last = start + count - skip - 1
            try Self.stamp(source.doc, Array(skip..<count), size: size, color: color, progress) { i in
                [Item(text: StampText.number(start + i - skip, last: last, format: format), place: place, share: 1)]
            }
            total += count - skip
            if source.isSigned { notes.append(AssemblySource.signedNote) }
            urls.append(try job.save(source.doc.write(), "\(file.name) numbered"))
        }
        guard !urls.isEmpty else { throw ToolError("There's nothing to number", "Every file has one page, and the first page is skipped.") }
        return ToolResult(files: urls, message: "Numbered \(PageWords.pages(total)).", notes: uniqueNotes(notes))
    }

    private func bates(_ job: ToolJob) throws -> ToolResult {
        let prefix = job.options.string("prefix"), suffix = job.options.string("suffix"), place = job.options.string("position")
        let digits = min(10, max(3, job.options.int("digits", 6))), start = max(0, job.options.int("start", 1))
        func text(_ n: Int) -> String { StampText.bates(n, prefix: prefix, digits: digits, suffix: suffix) }
        var urls: [URL] = [], next = start, notes: [String] = [], rows: [ReportRow] = []
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), count = source.pageCount, first = next
            try Self.stamp(source.doc, Array(0..<count), size: 10, color: "#1B1A1C", progress) { i in [Item(text: text(first + i), place: place, share: 1)] }
            next += count
            if source.isSigned { notes.append(AssemblySource.signedNote) }
            rows.append(ReportRow(file.name, "\(text(first)) to \(text(next - 1))"))
            urls.append(try job.save(source.doc.write(), "\(file.name) \(text(first))"))
        }
        if String(next - 1).count > digits { notes.append("The numbers grew past \(digits) digits. Pick more digits if they should all be the same length.") }
        return ToolResult(files: urls, message: "Numbered \(PageWords.pages(next - start)), \(text(start)) to \(text(next - 1)).", notes: uniqueNotes(notes),
                          report: rows.count > 1 ? [ReportSection("Numbers by file", rows)] : [])
    }

    private func headers(_ job: ToolJob) throws -> ToolResult {
        let fields = [("headerLeft", "topLeft"), ("header", "topCenter"), ("headerRight", "topRight"), ("footerLeft", "bottomLeft"), ("footer", "bottomCenter"), ("footerRight", "bottomRight")]
        let used = fields.map { (text: job.options.string($0.0).trimmingCharacters(in: .whitespacesAndNewlines), place: $0.1) }.filter { !$0.text.isEmpty }
        guard !used.isEmpty else { throw ToolError("There's no text yet", "Type something for the top or the bottom.") }
        /// Texts side by side share the width.
        func share(_ place: String) -> CGFloat {
            let row = used.filter { $0.place.hasPrefix(place.hasPrefix("top") ? "top" : "bottom") }
            return row.count == 1 ? 1 : row.contains { $0.place.hasSuffix("Center") } ? 1 / 3 : 1 / 2
        }
        let size = CGFloat(min(24, max(6, job.options.double("size", 10))))
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        var urls: [URL] = [], total = 0, notes: [String] = []
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), count = source.pageCount, pages = try PDFSource.selection(job, count: count)
            try Self.stamp(source.doc, pages, size: size, color: "#1B1A1C", progress) { i in
                used.map { Item(text: StampText.fill($0.text, page: i + 1, pages: count, date: date, file: file.name), place: $0.place, share: share($0.place)) }
            }
            total += pages.count
            if source.isSigned { notes.append(AssemblySource.signedNote) }
            urls.append(try job.save(source.doc.write(), "\(file.name) with text"))
        }
        return ToolResult(files: urls, message: "Added text to \(PageWords.pages(total)).", notes: uniqueNotes(notes))
    }

    private static func stamp(_ doc: QPDFDocument, _ pages: [Int], size: CGFloat, color: String, _ progress: @escaping (Double, String) -> Void, _ items: (Int) -> [Item]) throws {
        let ink = CGColor.hex(color)
        // Drawing is quick, putting the drawings on the pages takes the time.
        try Overlay.apply(to: doc, pages: pages, report: { n in progress(Double(n) / Double(pages.count), "Page \(n) of \(pages.count)") }) { c, page, i in
            for item in items(i) { draw(item, size, ink, in: c, page) }
        }
    }
    private static func draw(_ item: Item, _ size: CGFloat, _ ink: CGColor, in c: CGContext, _ page: CGSize) {
        let side = min(36, page.width * 0.06), edge = min(24, page.height * 0.04)
        let room = (page.width - 2 * side) * item.share - (item.share < 1 ? 6 : 0)
        guard room > 4 else { return }
        var line = TextLine(item.text, font: TextLine.font(size), color: ink)
        // Long texts shrink a little before they are cut.
        if line.width > room { line = Comparison.fitted(item.text, TextLine.font(max(min(size, 6), size * room / line.width)), ink, room + 0.5) }
        let x = item.place.hasSuffix("Left") ? side : item.place.hasSuffix("Right") ? page.width - side - line.width : (page.width - line.width) / 2
        let y = item.place.hasPrefix("top") ? page.height - edge - line.ascent : edge + line.descent
        line.draw(in: c, at: CGPoint(x: x, y: y))
    }
}
