import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tools 75 and 77: halve book spreads, and cut a stack of scans at its blank sheets.
struct ScanSplitRunner: ToolRunner {
    static let tools: [ToolID] = ["split-spreads", "split-blank"]
    init() {}
    func run(_ job: ToolJob) async throws -> ToolResult {
        job.tool == "split-spreads" ? try await spreads(job) : try await blanks(job)
    }

    // MARK: Spreads

    private struct Made { var url: URL; var split: Int; var notes: [String] }

    private func spreads(_ job: ToolJob) async throws -> ToolResult {
        let detect = job.options.bool("detect"), rightFirst = job.options.bool("rtl"), cover = job.options.bool("coverSingle")
        let batch = try await Batch<Made>.run(job) { file, report in
            let document = try PDFSource.structure(file), source = try PDFSource.document(file)
            var notes = Saved.warnings(document, file)
            // Not the smaller of both counts: a damaged file can hold more pages than PDFKit shows, and those must not get lost.
            let count = document.pageCount
            var order: [Int] = [], halves: [Int] = [], cuts: [Int: Double] = [:], guessed: [Int] = []
            for i in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    let g = document.geometry(ofPage: i)
                    guard g.displayWidth > g.displayHeight * 1.1, !(cover && i == 0) else { order.append(i); halves.append(-1); return }
                    var cut = 0.5
                    if detect, let page = source.pageIfAny(at: i) {
                        let found = Gutter.find(try PageImage.map(page, side: 900))
                        cut = found.position
                        if found.reason == .middle { guessed.append(i) }
                    }
                    cuts[i] = cut
                    order += [i, i]
                    halves += rightFirst ? [1, 0] : [0, 1]
                }
                report(i + 1, count)
                await Task.yield()
            }
            guard !cuts.isEmpty else { throw ToolError("No spreads found", "Every page is taller than it is wide, so there's nothing to split.") }
            let hadLabels = document.root["/PageLabels"] != nil
            try document.selectPages(order)
            for (n, half) in halves.enumerated() where half >= 0 { Self.crop(document, n, half, cuts[order[n]] ?? 0.5) }
            if hadLabels { document.root["/PageLabels"] = nil; notes.append("\(file.name) had its own page numbering. It was removed, because the pages changed.") }
            if !guessed.isEmpty { notes.append("\(Saved.list(guessed)) in \(file.name) showed no clear fold, so \(guessed.count == 1 ? "it was" : "they were") split in the middle.") }
            try document.check()
            let url = job.output("\(file.name) split", "pdf")
            try document.write(to: url)
            return Made(url: url, split: cuts.count, notes: notes)
        }
        let n = batch.done.map(\.value.split).reduce(0, +)
        return ToolResult(files: batch.done.map(\.value.url), message: n == 1 ? "Split 1 spread into 2 pages." : "Split \(n) spreads into \(n * 2) pages.", notes: batch.done.flatMap(\.value.notes) + batch.notes)
    }

    /// Shows only one half of a page. The picture itself stays whole, so nothing loses sharpness.
    private static func crop(_ document: QPDFDocument, _ index: Int, _ half: Int, _ cut: Double) {
        let g = document.geometry(ofPage: index), page = document.page(index)
        let at = g.displayWidth * cut
        let box = half == 0 ? g.pageRect(left: 0, top: 0, width: at, height: g.displayHeight) : g.pageRect(left: at, top: 0, width: g.displayWidth - at, height: g.displayHeight)
        for key in ["/TrimBox", "/BleedBox", "/ArtBox", "/Thumb"] { page[key] = nil }
        page["/CropBox"] = document.newArray(numbers: box)
        page["/MediaBox"] = document.newArray(numbers: box)
        guard let items = page["/Annots"]?.array else { return }
        page["/Annots"] = document.newArray(items.filter { item in
            guard let r = item["/Rect"]?.numbers, r.count == 4 else { return true }
            let x = (r[0] + r[2]) / 2, y = (r[1] + r[3]) / 2
            return x >= box[0] && x <= box[2] && y >= box[1] && y <= box[3]
        })
    }

    // MARK: Blank sheets

    private func blanks(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError.noPages }
        let keep = job.options.bool("keepBlank")
        let pages = try AssemblySource(file), source = try PDFSource.document(file)
        let count = pages.pageCount
        var blank: [Bool] = []
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = source.pageIfAny(at: i) else { blank.append(false); return }
                blank.append(BlankTest.isBlank(try PageImage.map(page, side: 800)))
            }
            job.report(.page(i + 1, of: count))
            await Task.yield()
        }
        guard blank.contains(true) else { throw ToolError("No blank sheets found", "Every page has something on it, so there's nowhere to split.") }
        guard blank.contains(false) else { throw ToolError("Every page is blank", "There's nothing to save.") }
        let parts = Self.parts(blank, keep: keep)
        var urls: [URL] = [], facts = AssemblyFacts()
        for (n, part) in parts.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                // Bookmarks, form fields, layers and the title belong to the whole file and have to be brought along.
                let builder = PageAssembler(keepsAttachments: parts.count == 1)
                for p in part { try builder.add(pages, page: p) }
                let data = try builder.finish()
                facts.add(builder.facts)
                let url = job.output(parts.count == 1 ? "\(file.name) without blanks" : "\(file.name) part \(n + 1)", "pdf")
                try data.write(to: url, options: .atomic)
                urls.append(url)
            }
        }
        let sheets = blank.filter { $0 }.count
        let message = parts.count == 1 ? "There were blank sheets only at the edges, so this is still one file." : "Made \(parts.count) files from \(Saved.pages(count))."
        return ToolResult(files: urls, message: message, notes: facts.notes, tips: [keep ? "\(Saved.pages(sheets)) \(sheets == 1 ? "was" : "were") blank and \(sheets == 1 ? "stays" : "stay") at the end of the part before." : "\(Saved.pages(sheets)) \(sheets == 1 ? "was" : "were") blank and left out."])
    }

    /// Groups of page indexes between blank pages. Kept blanks go to the end of the group before them.
    static func parts(_ blank: [Bool], keep: Bool) -> [[Int]] {
        var out: [[Int]] = [], current: [Int] = [], cut = false, leading: [Int] = []
        for (i, b) in blank.enumerated() {
            if b {
                cut = true
                if keep { if current.isEmpty { leading.append(i) } else { current.append(i) } }
            } else {
                if cut, !current.isEmpty { out.append(current); current = [] }
                if !leading.isEmpty { current = leading; leading = [] }
                cut = false
                current.append(i)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
