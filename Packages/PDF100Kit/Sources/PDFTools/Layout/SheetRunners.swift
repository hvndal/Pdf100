import Foundation
import QPDFKit
import ToolModel

/// Where pages go on sheets of paper. Everything in points, origin bottom left.
enum SheetPlan {
    struct Cell: Equatable { var x, y, width, height: Double }

    /// The transform that centers a page of this size in a cell, as large as fits.
    static func fit(_ w: Double, _ h: Double, in c: Cell) -> PDFMatrix {
        let s = min(c.width / w, c.height / h)
        return PDFMatrix(s, 0, 0, s, c.x + (c.width - w * s) / 2, c.y + (c.height - h * s) / 2)
    }
    /// Sheet size and cells in reading order for `count` pages of this shape, turned whichever way makes them largest.
    static func grid(_ count: Int, page: (width: Double, height: Double), paper: (width: Double, height: Double), margin: Double = 18, gap: Double = 9) -> (width: Double, height: Double, cells: [Cell]) {
        let shapes: [(Int, Int)] = switch count { case 4: [(2, 2)]; case 6: [(2, 3), (3, 2)]; case 9: [(3, 3)]; default: [(1, 2), (2, 1)] }
        var best: (scale: Double, width: Double, height: Double, columns: Int, rows: Int)?
        for (w, h) in [(paper.width, paper.height), (paper.height, paper.width)] {
            for (c, r) in shapes {
                let cw = (w - 2 * margin - Double(c - 1) * gap) / Double(c), ch = (h - 2 * margin - Double(r - 1) * gap) / Double(r)
                let s = min(cw / page.width, ch / page.height)
                if best.map({ s > $0.scale + 1e-9 }) ?? true { best = (s, w, h, c, r) }
            }
        }
        guard let b = best else { return (paper.width, paper.height, []) }
        let cw = (b.width - 2 * margin - Double(b.columns - 1) * gap) / Double(b.columns), ch = (b.height - 2 * margin - Double(b.rows - 1) * gap) / Double(b.rows)
        var cells: [Cell] = []
        for r in 0..<b.rows { for c in 0..<b.columns { cells.append(Cell(x: margin + Double(c) * (cw + gap), y: b.height - margin - Double(r + 1) * ch - Double(r) * gap, width: cw, height: ch)) } }
        return (b.width, b.height, cells)
    }
    /// Page pairs for a folded and stapled booklet: front and back of each sheet, outermost first. Nil is an empty side.
    static func booklet(_ pages: Int, rightToLeft: Bool) -> [(left: Int?, right: Int?)] {
        let n = (pages + 3) / 4 * 4
        func page(_ i: Int) -> Int? { i < pages ? i : nil }
        var out: [(left: Int?, right: Int?)] = []
        for s in 0..<n / 4 {
            out.append((page(n - 1 - 2 * s), page(2 * s)))
            out.append((page(2 * s + 1), page(n - 2 - 2 * s)))
        }
        return rightToLeft ? out.map { ($0.right, $0.left) } : out
    }
    struct Tile: Equatable { var column, row: Int; var matrix: PDFMatrix }
    /// One page spread over a grid of sheets that overlap. `clip` is the part of a sheet that prints.
    static func poster(page: (width: Double, height: Double), columns: Int, rows: Int, paper: (width: Double, height: Double), overlap: Double, margin: Double = 18)
        -> (width: Double, height: Double, clip: [Double], scale: Double, tiles: [Tile]) {
        var best = (scale: 0.0, width: paper.width, height: paper.height)
        func total(_ side: Double, _ n: Int) -> Double { Double(n) * (side - 2 * margin) - Double(n - 1) * overlap }
        for (w, h) in [(paper.width, paper.height), (paper.height, paper.width)] {
            let s = min(total(w, columns) / page.width, total(h, rows) / page.height)
            if s > best.scale + 1e-9 { best = (s, w, h) }
        }
        let s = best.scale, w = best.width, h = best.height
        let x0 = (total(w, columns) - page.width * s) / 2, y0 = (total(h, rows) - page.height * s) / 2
        var tiles: [Tile] = []
        for r in 0..<rows {
            for c in 0..<columns {
                // Where this sheet's printed corner sits on the finished poster.
                let px = Double(c) * (w - 2 * margin - overlap), py = Double(rows - 1 - r) * (h - 2 * margin - overlap)
                tiles.append(Tile(column: c, row: r, matrix: PDFMatrix(s, 0, 0, s, margin + x0 - px, margin + y0 - py)))
            }
        }
        return (w, h, [margin, margin, w - margin, h - margin], s, tiles)
    }
}

/// Several pages per sheet, booklets and posters. Pages are placed as they are, so text stays text and links keep working.
struct SheetRunner: ToolRunner {
    static let tools: [ToolID] = ["n-up", "booklet", "poster"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        switch job.tool {
        case "booklet": return try booklet(job)
        case "poster": return try poster(job)
        default: return try nUp(job)
        }
    }
    private func display(_ s: AssemblySource, _ i: Int) -> (width: Double, height: Double) { let g = s.doc.geometry(ofPage: i); return (g.displayWidth, g.displayHeight) }

    private func nUp(_ job: ToolJob) throws -> ToolResult {
        let count = Int(job.options.string("count")).flatMap { [2, 4, 6, 9].contains($0) ? $0 : nil } ?? 2
        let paper = SheetSize.points(job.options.string("paper")), borders = job.options.bool("borders")
        var urls: [URL] = [], facts = AssemblyFacts(), pages = 0, sheets = 0
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), builder = PageAssembler(keepsAttachments: true), n = source.pageCount
            try builder.flatten(source)
            let plan = SheetPlan.grid(count, page: display(source, 0), paper: paper)
            for start in stride(from: 0, to: n, by: count) {
                try Task.checkCancellation()
                var places: [PageAssembler.Placement] = [], frames = ""
                for (k, i) in (start..<min(n, start + count)).enumerated() {
                    let size = display(source, i), m = SheetPlan.fit(size.width, size.height, in: plan.cells[k])
                    places.append(.init(source: source, page: i, matrix: m, clip: nil))
                    if borders { frames += "\(PDFNumber.list([m.e, m.f, size.width * m.a, size.height * m.d])) re S\n" }
                }
                try builder.addSheet(width: plan.width, height: plan.height, places, after: borders ? "0.5 w 0.6 G\n\(frames)" : "")
                progress(Double(min(n, start + count)) / Double(n), "Page \(min(n, start + count)) of \(n)")
            }
            pages += n; sheets += builder.pageCount
            urls.append(try job.save(builder.finish(), "\(file.name) \(count) per sheet"))
            facts.add(builder.facts)
        }
        return ToolResult(files: urls, message: "\(PageWords.pages(pages)) on \(sheets == 1 ? "1 sheet" : "\(sheets) sheets").", notes: facts.notes, tips: facts.tips)
    }

    private func booklet(_ job: ToolJob) throws -> ToolResult {
        let file = try job.firstFile(), source = try AssemblySource(file), n = source.pageCount
        let paper = SheetSize.points(job.options.string("paper")), builder = PageAssembler(keepsAttachments: true)
        try builder.flatten(source)
        let w = paper.height, h = paper.width, sides = SheetPlan.booklet(n, rightToLeft: job.options.bool("rtl"))
        for (k, side) in sides.enumerated() {
            try Task.checkCancellation()
            var places: [PageAssembler.Placement] = []
            for (page, x) in [(side.left, 0), (side.right, w / 2)] {
                guard let i = page else { continue }
                let size = display(source, i)
                places.append(.init(source: source, page: i, matrix: SheetPlan.fit(size.width, size.height, in: .init(x: x, y: 0, width: w / 2, height: h)), clip: nil))
            }
            try builder.addSheet(width: w, height: h, places)
            job.report(ToolProgress(Double(k + 1) / Double(sides.count), "Side \(k + 1) of \(sides.count)"))
        }
        let url = try job.save(builder.finish(), "\(file.name) booklet"), empty = sides.count * 2 - n, sheets = sides.count / 2
        var tips = ["Print on both sides and choose \u{201C}flip on short edge\u{201D}. Then stack the sheets, fold them in the middle and staple."]
        if empty > 0 { tips.append("A booklet needs a multiple of 4 pages, so there \(empty == 1 ? "is 1 empty page" : "are \(empty) empty pages") at the end.") }
        return ToolResult(files: [url], message: "\(PageWords.pages(n)) on \(sheets == 1 ? "1 sheet" : "\(sheets) sheets") of paper.", notes: builder.facts.notes, tips: tips + builder.facts.tips)
    }

    private func poster(_ job: ToolJob) throws -> ToolResult {
        let file = try job.firstFile(), source = try AssemblySource(file), n = source.pageCount
        let number = job.options.int("page", 1)
        guard (1...n).contains(number) else { throw ToolError("Check the page number", n == 1 ? "This file has only 1 page." : "This file has pages 1 to \(n).") }
        let columns = min(10, max(1, job.options.int("columns", 2))), rows = min(10, max(1, job.options.int("rows", 2)))
        guard columns * rows > 1 else { throw ToolError("Add more sheets", "A poster needs at least two.") }
        // The option is in millimeters.
        let overlap = min(72, max(0, job.options.double("overlap", 7) * 72 / 25.4)), builder = PageAssembler(keepsAttachments: false)
        try builder.flatten(source)
        let plan = SheetPlan.poster(page: display(source, number - 1), columns: columns, rows: rows, paper: SheetSize.points(job.options.string("paper")), overlap: overlap)
        let c = plan.clip
        for (k, tile) in plan.tiles.enumerated() {
            try Task.checkCancellation()
            // Dashed lines show where to cut. The cut edge meets the printed edge of the next sheet.
            var guides = ""
            if tile.column + 1 < columns { let x = c[2] - overlap; guides += "\(PDFNumber.list([x, c[1] - 12])) m \(PDFNumber.list([x, c[1]])) l S \(PDFNumber.list([x, c[3]])) m \(PDFNumber.list([x, c[3] + 12])) l S\n" }
            if tile.row + 1 < rows { let y = c[1] + overlap; guides += "\(PDFNumber.list([c[0] - 12, y])) m \(PDFNumber.list([c[0], y])) l S \(PDFNumber.list([c[2], y])) m \(PDFNumber.list([c[2] + 12, y])) l S\n" }
            let label = "BT /F1 7 Tf 0.45 g \(PDFNumber.list([c[0] + 16, 6])) Td (Row \(tile.row + 1), sheet \(tile.column + 1)) Tj ET\n"
            try builder.addSheet(width: plan.width, height: plan.height, [.init(source: source, page: number - 1, matrix: tile.matrix, clip: plan.clip)],
                                 after: "0.5 w 0.45 G [3 2] 0 d\n\(guides)\(label)", font: true)
            job.report(ToolProgress(Double(k + 1) / Double(plan.tiles.count), "Sheet \(k + 1) of \(plan.tiles.count)"))
        }
        let url = try job.save(builder.finish(), "\(file.name) poster")
        let size = display(source, number - 1), cm = { (v: Double) in Int((v * plan.scale / 72 * 2.54).rounded()) }
        var tips = ["Print at actual size, not \u{201C}fit to page\u{201D}."]
        if overlap > 0 { tips.append("Cut each sheet at the small dashed lines and glue it over the white edge of the next sheet.") }
        return ToolResult(files: [url], message: "A poster of \(cm(size.width)) by \(cm(size.height)) cm on \(plan.tiles.count) sheets.", notes: builder.facts.notes, tips: tips + builder.facts.tips)
    }
}
