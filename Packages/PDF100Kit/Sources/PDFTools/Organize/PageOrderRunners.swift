import Foundation
import QPDFKit
import ToolModel
#if os(iOS)
import os
#endif

/// Joins files, with a bookmark for each.
struct MergeRunner: ToolRunner {
    static let tools: [ToolID] = ["merge"]
    /// Every input stays in memory until the result is written, and the result is there twice while it is handed over. That takes three times the size of the files, and a little more.
    static var sizeLimit: Int {
        let most = 1_500_000_000
        #if os(iOS)
        // What the system still allows this app. Simulators answer 0.
        let free = os_proc_available_memory()
        return free > 0 ? min(most, free / 4) : most
        #else
        return most
        #endif
    }
    static func checkSize(_ job: ToolJob, _ advice: String) throws {
        let bytes = job.files.reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1.url.path))?[.size] as? NSNumber)?.intValue ?? 0) }
        guard bytes < sizeLimit else { throw ToolError("These files are too big to join at once", advice, fix: "compress") }
    }

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard job.files.count > 1 else { throw ToolError("Add another PDF", "Merging needs at least two files.") }
        try Self.checkSize(job, "Merge a few at a time, or compress them first.")
        let sources = try job.files.map { file in
            do { return try AssemblySource(file) } catch let e as ToolError { throw ToolError("\(file.name): \(e.title)", e.message, fix: e.fix) }
        }
        let total = sources.reduce(0) { $0 + $1.pageCount }
        let builder = PageAssembler(keepsAttachments: true), nest = job.options.bool("bookmarks")
        for s in sources {
            for i in 0..<s.pageCount {
                try Task.checkCancellation()
                try builder.add(s, page: i)
                job.report(.page(builder.pageCount, of: total))
            }
            if nest { builder.nestBookmarks(of: s, under: s.name) }
        }
        let url = try job.save(builder.finish(), "\(sources[0].name) merged")
        return ToolResult(files: [url], message: "\(sources.count) files are now one PDF with \(PageWords.pages(total)).", notes: builder.facts.notes)
    }
}

/// Weaves the fronts and backs of a two-sided scan together.
struct InterleaveRunner: ToolRunner {
    static let tools: [ToolID] = ["interleave"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard job.files.count == 2 else { throw ToolError("Pick two PDFs", "One with the fronts, one with the backs.") }
        try MergeRunner.checkSize(job, "Compress them first.")
        let a = try AssemblySource(job.files[0]), b = try AssemblySource(job.files[1])
        let backs = job.options.bool("reverseSecond") ? Array((0..<b.pageCount).reversed()) : Array(0..<b.pageCount)
        let builder = PageAssembler(keepsAttachments: true), total = a.pageCount + b.pageCount
        for i in 0..<max(a.pageCount, b.pageCount) {
            try Task.checkCancellation()
            if i < a.pageCount { try builder.add(a, page: i) }
            if i < b.pageCount { try builder.add(b, page: backs[i]) }
            job.report(.page(builder.pageCount, of: total))
        }
        var notes: [String] = []
        if a.pageCount != b.pageCount {
            let extra = abs(a.pageCount - b.pageCount), name = a.pageCount > b.pageCount ? a.name : b.name
            // Backs in reverse order end with their first pages.
            let which = a.pageCount < b.pageCount && job.options.bool("reverseSecond") ? "first" : "last"
            notes.append("The files don't have the same number of pages. The \(which) \(extra == 1 ? "page" : "\(extra) pages") of \(name) \(extra == 1 ? "is" : "are") at the end. Check that no sheet is missing.")
        }
        let url = try job.save(builder.finish(), "\(a.name) mixed")
        return ToolResult(files: [url], message: "The two files are now one PDF with \(PageWords.pages(total)).", notes: notes + builder.facts.notes)
    }
}

/// Extract, delete, duplicate, reorder, rotate and reverse: the same pages in another order.
struct PageOrderRunner: ToolRunner {
    static let tools: [ToolID] = ["extract", "delete-pages", "reorder", "duplicate-pages", "reverse", "rotate"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        if job.tool == "reverse" { return try reverse(job) }
        let file = try job.firstFile(), source = try AssemblySource(file), count = source.pageCount
        switch job.tool {
        case "extract":
            let pages = try job.selectedPages(count: count)
            let made = try Self.build(source, pages.map { PageSlot(source: $0) }, whole: false, job.report)
            return ToolResult(files: [try job.save(made.data, "\(file.name) \(pages.count == 1 ? "page \(pages[0] + 1)" : "extract")")],
                              message: "Made a new PDF with \(PageWords.pages(pages.count)).", notes: made.notes)
        case "delete-pages":
            let gone = Set(try job.selectedPages(count: count))
            guard gone.count < count else { throw ToolError("You can't delete every page", "Leave at least one page.") }
            let made = try Self.build(source, (0..<count).filter { !gone.contains($0) }.map { PageSlot(source: $0) }, whole: true, job.report)
            return ToolResult(files: [try job.save(made.data, "\(file.name) edited")],
                              message: "Removed \(PageWords.pages(gone.count)). \(PageWords.pages(count - gone.count)) left.", notes: made.notes)
        case "duplicate-pages":
            let chosen = Set(try job.selectedPages(count: count)), copies = min(50, max(1, job.options.int("copies", 1)))
            let slots = (0..<count).flatMap { i in Array(repeating: PageSlot(source: i), count: chosen.contains(i) ? copies + 1 : 1) }
            let made = try Self.build(source, slots, whole: true, job.report)
            return ToolResult(files: [try job.save(made.data, "\(file.name) edited")],
                              message: "Added \(copies == 1 ? "a copy" : "\(copies) copies") of \(PageWords.pages(chosen.count)). The file has \(PageWords.pages(slots.count)) now.", notes: made.notes)
        default:
            guard case let .pages(all) = job.payload else { throw ToolError("Nothing changed", "Turn or move a page first.") }
            let slots = all.filter { (0..<count).contains($0.source) }
            guard !slots.isEmpty else { throw ToolError("You can't delete every page", "Leave at least one page.") }
            let moved = slots.map(\.source) != Array(0..<count), turned = slots.filter { $0.rotation % 360 != 0 }.count
            guard moved || turned > 0 else { throw ToolError("Nothing changed", "Turn or move a page first.") }
            if !moved { return try rotate(job, file, source, slots, turned) }
            let made = try Self.build(source, slots, whole: true, job.report)
            let removed = count - Set(slots.map(\.source)).count
            var message = "Put \(PageWords.pages(slots.count)) in the new order."
            if removed > 0 { message += " \(PageWords.pages(removed)) left out." }
            return ToolResult(files: [try job.save(made.data, "\(file.name) \(job.tool == "rotate" ? "rotated" : "reordered")")], message: message, notes: made.notes)
        }
    }

    /// Turning pages changes one number per page, so everything else in the file stays exactly as it was.
    private func rotate(_ job: ToolJob, _ file: InputFile, _ source: AssemblySource, _ slots: [PageSlot], _ turned: Int) throws -> ToolResult {
        for (i, slot) in slots.enumerated() {
            try Task.checkCancellation()
            job.report(.page(i + 1, of: slots.count))
            guard slot.rotation % 360 != 0 else { continue }
            let g = source.doc.geometry(ofPage: i)
            source.doc.page(i)["/Rotate"] = source.doc.newInt((((g.rotation + slot.rotation) % 360) + 360) % 360)
        }
        let url = try job.save(source.doc.write(), "\(file.name) rotated")
        return ToolResult(files: [url], message: turned == slots.count && turned > 1 ? "Turned all \(turned) pages." : "Turned \(PageWords.pages(turned)).",
                          notes: source.notes)
    }

    private func reverse(_ job: ToolJob) throws -> ToolResult {
        var urls: [URL] = [], notes: [String] = []
        try job.eachFile { file, progress in
            let source = try AssemblySource(file)
            let slots = (0..<source.pageCount).reversed().map { PageSlot(source: $0) }
            let made = try Self.build(source, slots, whole: true) { progress($0.fraction ?? 0, $0.step) }
            urls.append(try job.save(made.data, "\(file.name) reversed"))
            notes += made.notes
        }
        return ToolResult(files: urls, message: urls.count == 1 ? "The last page is first now." : "Reversed \(PageWords.files(urls.count)).", notes: uniqueNotes(notes))
    }

    static func build(_ source: AssemblySource, _ slots: [PageSlot], whole: Bool, _ report: (ToolProgress) -> Void) throws -> (data: Data, notes: [String]) {
        let builder = PageAssembler(keepsAttachments: whole)
        for (n, slot) in slots.enumerated() {
            try Task.checkCancellation()
            try builder.add(source, page: slot.source, rotation: slot.rotation)
            report(.page(n + 1, of: slots.count))
        }
        let data = try builder.finish()
        return (data, builder.facts.notes)
    }
}

/// Blank, lined, grid or dotted pages between the others.
struct InsertPagesRunner: ToolRunner {
    static let tools: [ToolID] = ["insert-pages"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile(), source = try AssemblySource(file), count = source.pageCount
        let style = job.options.string("style"), each = min(100, max(1, job.options.int("count", 1))), place = job.options.string("where")
        let after = job.options.int("page", 1)
        if place == "after", !(1...count).contains(after) {
            throw ToolError("Check the page number", count == 1 ? "This file has only 1 page." : "This file has pages 1 to \(count).")
        }
        let builder = PageAssembler(keepsAttachments: true)
        func blanks(like i: Int) {
            let g = source.doc.geometry(ofPage: i)
            let content = PaperPattern.content(style, width: g.displayWidth, height: g.displayHeight)
            for _ in 0..<each { builder.addBlank(width: g.displayWidth, height: g.displayHeight, content: content) }
        }
        if place == "start" { blanks(like: 0) }
        for i in 0..<count {
            try Task.checkCancellation()
            try builder.add(source, page: i)
            if place == "every" || place == "after" && i == after - 1 || place != "start" && place != "after" && i == count - 1 { blanks(like: i) }
            job.report(.page(i + 1, of: count))
        }
        let url = try job.save(builder.finish(), "\(file.name) with pages")
        return ToolResult(files: [url], message: "Added \(PageWords.pages(builder.pageCount - count)). The file has \(PageWords.pages(builder.pageCount)) now.", notes: builder.facts.notes)
    }
}

/// Lines, squares and dots drawn as vectors.
enum PaperPattern {
    static func content(_ style: String, width w: Double, height h: Double) -> String {
        let f = PDFNumber.text, short = min(w, h)
        guard short > 40 else { return "" }
        var s = "0.72 0.76 0.82 RG 0.5 w\n"
        switch style {
        case "lined":
            // 7.1 mm between lines, as in a college notebook.
            let step = 20.1, side = min(36, short * 0.07), top = min(72, h * 0.12)
            var y = h - top
            while y > min(40, h * 0.06) { s += "\(f(side)) \(f(y)) m \(f(w - side)) \(f(y)) l S\n"; y -= step }
        case "grid", "dots":
            // 5 mm squares, centered so the edges match.
            let step = 72 / 25.4 * 5, inset = 18.0
            let columns = Int((w - 2 * inset) / step), rows = Int((h - 2 * inset) / step)
            guard columns > 0, rows > 0 else { return "" }
            let x0 = (w - Double(columns) * step) / 2, y0 = (h - Double(rows) * step) / 2
            let x1 = x0 + Double(columns) * step, y1 = y0 + Double(rows) * step
            if style == "grid" {
                for i in 0...columns { let x = f(x0 + Double(i) * step); s += "\(x) \(f(y0)) m \(x) \(f(y1)) l S\n" }
                for i in 0...rows { let y = f(y0 + Double(i) * step); s += "\(f(x0)) \(y) m \(f(x1)) \(y) l S\n" }
            } else {
                // Each row is one line of zero-length dashes with round ends, which draws dots.
                s += "1.4 w 1 J [0 \(f(step))] 0 d\n"
                for i in 0...rows { let y = f(y0 + Double(i) * step); s += "\(f(x0)) \(y) m \(f(x1 + 0.01)) \(y) l S\n" }
            }
        default: return ""
        }
        return s
    }
}
