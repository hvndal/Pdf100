import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tool 98: make files smaller.
struct CompressRunner: ToolRunner {
    static let tools: [ToolID] = ["compress"]
    init() {}
    private struct Made { var url: URL; var before, after: Int; var notes: [String]; var couldShrink = false }

    static let levels: [String: ShrinkLevel] = ["light": ShrinkLevel(dpi: 200, quality: 0.8), "balanced": ShrinkLevel(dpi: 150, quality: 0.65), "strong": ShrinkLevel(dpi: 96, quality: 0.45)]
    /// From gentle to strong. A size limit is met with the first one that is enough.
    static let ladder: [ShrinkLevel] = [(200, 0.8), (150, 0.7), (150, 0.5), (120, 0.5), (96, 0.45), (72, 0.35), (60, 0.25)].map { ShrinkLevel(dpi: $0.0, quality: $0.1) }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let level = job.options.string("level"), limit = max(1, job.options.int("kilobytes", 2000)) * 1000
        let batch = try await Batch<Made>.run(job) { file, report in
            let original = try Data(contentsOf: file.url)
            /// The original under its own name. "small" would promise something.
            func copy(_ notes: [String], couldShrink: Bool = false) throws -> Made {
                let url = job.output(file.name, "pdf")
                try original.write(to: url, options: .atomic)
                return Made(url: url, before: original.count, after: original.count, notes: notes, couldShrink: couldShrink)
            }
            let document = try QPDFSource.open(original, file)
            var notes = Saved.warnings(document, file)
            var best: Data?
            if level == "target" {
                if original.count <= limit { return try copy(["\(file.name) is already under \(Bytes.text(limit))."]) }
                let result = try await reach(limit, original, file, report)
                best = result.data
                if result.drawn, result.data.count < original.count { notes.append("To get this small, the pages of \(file.name) became pictures. You can still search the text, but zooming in looks soft.") }
                if result.data.count > limit {
                    let smallest = min(result.data.count, original.count)
                    notes.append("\(file.name) can't get below \(Bytes.text(limit)). \(Bytes.text(smallest)) is the smallest this tool can make it.")
                }
            } else {
                best = try Self.shrink(document, Self.levels[level] ?? ShrinkLevel(dpi: 150, quality: 0.65)) { report.step($0 * 0.8, "Making pictures smaller") }
            }
            // Saving less than one percent isn't worth a changed file.
            if let best, Double(best.count) < Double(original.count) * 0.99 {
                let url = job.output("\(file.name) small", "pdf")
                try best.write(to: url, options: .atomic)
                return Made(url: url, before: original.count, after: best.count, notes: notes)
            }
            notes = notes.filter { $0.contains("can't get below") }
            // "As small as it gets" is only true if the strongest level can't do better either.
            if level != "target", level != "strong", let strong = Self.levels["strong"] {
                let size = try Self.shrink(QPDFSource.open(original, file), strong) { report.step(0.8 + $0 * 0.2, "Trying a stronger level") }.count
                if Double(size) < Double(original.count) * 0.99 {
                    // With one file, the message already says that it didn't get smaller.
                    return try copy(notes + ["\(job.files.count > 1 ? "\(file.name) doesn't get smaller at this level. " : "")Strong would make it \(Bytes.text(size))."], couldShrink: true)
                }
            }
            return try copy(notes + ["\(file.name) was already as small as it gets, so the copy is the same as the original."])
        }
        let before = batch.done.map(\.value.before).reduce(0, +), after = batch.done.map(\.value.after).reduce(0, +)
        let rows = batch.done.map { ReportRow($0.file.name, $0.value.before == $0.value.after ? Bytes.text($0.value.after) : "\(Bytes.text($0.value.before)) to \(Bytes.text($0.value.after))") }
        return ToolResult(files: batch.done.map(\.value.url), message: Self.message(before, after, couldShrink: batch.done.contains(where: \.value.couldShrink), files: batch.done.count), notes: batch.done.flatMap(\.value.notes) + batch.notes, report: rows.count > 1 ? [ReportSection("Sizes", rows)] : [])
    }

    static func message(_ before: Int, _ after: Int, couldShrink: Bool = false, files: Int = 1) -> String {
        guard after < before else {
            if couldShrink { return "Nothing got smaller at this level, so the \(files == 1 ? "copy is the same as the original" : "copies are the same as the originals")." }
            return files == 1 ? "It was already small." : "They were already small."
        }
        let percent = max(1, min(99, Int(((1 - Double(after) / Double(before)) * 100).rounded())))
        return "\(Bytes.text(before)) is now \(Bytes.text(after)). That's \(percent)% smaller."
    }

    private static func write(_ document: QPDFDocument) throws -> Data {
        var options = QPDFWriteOptions()
        options.maximumCompression = true
        return try document.write(options)
    }
    /// Nil level: only lossless steps.
    private static func shrink(_ document: QPDFDocument, _ level: ShrinkLevel?, _ report: (Double) -> Void) throws -> Data {
        try DocumentShrinker(document).tidy()
        if let level { _ = try DocumentShrinker(document).shrinkPictures(level, report: report) }
        return try write(document)
    }

    // MARK: A size limit

    private func reach(_ limit: Int, _ original: Data, _ file: InputFile, _ report: Reporter) async throws -> (data: Data, drawn: Bool) {
        var tries = 0.0
        // About five tries are needed. Each fills part of the bar.
        func attempt(_ level: ShrinkLevel?) throws -> Data {
            let from = tries / 6
            tries += 1
            return try Self.shrink(QPDFSource.open(original, file), level) { report.step(from + $0 / 6, "Trying smaller pictures") }
        }
        let lossless = try attempt(nil)
        if lossless.count <= limit { return (lossless, false) }
        var smallest = lossless, fits: Data?
        var low = 0, high = Self.ladder.count - 1
        while low <= high {
            try Task.checkCancellation()
            let middle = (low + high) / 2, data = try attempt(Self.ladder[middle])
            if data.count < smallest.count { smallest = data }
            if data.count <= limit { fits = data; high = middle - 1 } else { low = middle + 1 }
            await Task.yield()
        }
        if let fits { return (fits, false) }
        var drawn = false
        for (dpi, quality) in [(120.0, 0.45), (96.0, 0.35), (72.0, 0.3)] {
            try Task.checkCancellation()
            let data = try await draw(original, file, dpi, quality, report)
            if data.count < smallest.count { smallest = data; drawn = true }
            if data.count <= limit { return (data, true) }
        }
        return (smallest, drawn)
    }

    /// Turns every page into one picture. Words stay searchable below it.
    private func draw(_ original: Data, _ file: InputFile, _ dpi: Double, _ quality: Double, _ report: Reporter) async throws -> Data {
        let document = try QPDFSource.open(original, file), source = try PDFSource.document(file)
        try DocumentShrinker(document).tidy()
        let count = min(document.pageCount, source.pageCount)
        // The fonts would take most of the space that's left, so the words move to a text layer that needs none.
        let layer = try TextLayer(document)
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = source.page(at: i), let image = try PageImage.context(page, dpi: dpi).makeImage() else { return }
                try PageRebuild.replace(document, i, with: PageRebuild.stream(image, quality: quality, in: document), keepText: false)
                try layer.add(Self.words(on: page), toPage: i)
            }
            report.step(0.8 + 0.2 * Double(i + 1) / Double(count), "Redrawing page \(i + 1) of \(count)")
            await Task.yield()
        }
        layer.finish()
        return try Self.write(document)
    }

    /// The text a page has, with the place of every word.
    private static func words(on page: PDFPage) -> [OCRLine] {
        let g = page.uprightGeometry
        guard g.displayWidth > 0, g.displayHeight > 0, let all = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        return all.selectionsByLine().compactMap { line -> OCRLine? in
            let b = line.bounds(for: page)
            guard let text = line.string.map({ CJKRadicals.fold($0.trimmingCharacters(in: .whitespacesAndNewlines)) }), !text.isEmpty, b.width > 0, b.height > 0 else { return nil }
            let r = g.fromTop([Double(b.minX), Double(b.minY), Double(b.maxX), Double(b.maxY)])
            let x = r.left / g.displayWidth, y = 1 - (r.top + r.height) / g.displayHeight, w = r.width / g.displayWidth, h = r.height / g.displayHeight
            // Letters share the line evenly. That's close enough to find a word and mark it.
            let part = w / Double(max(1, text.count))
            var words: [OCRWord] = [], at = 0
            for piece in text.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace) {
                if !piece.isEmpty { words.append(OCRWord(text: String(piece), quad: OCRQuad(CGRect(x: x + Double(at) * part, y: y, width: Double(piece.count) * part, height: h)))) }
                at += piece.count + 1
            }
            return OCRLine(text: text, confidence: 1, quad: OCRQuad(CGRect(x: x, y: y, width: w, height: h)), words: words)
        }
    }
}

/// Opens a file that is already in memory, with the same messages as `PDFSource`.
enum QPDFSource {
    static func open(_ data: Data, _ file: InputFile) throws -> QPDFDocument {
        do { return try QPDFDocument(data: data, password: file.password) } catch let e as QPDFError {
            throw e.code == .wrongPassword ? ToolError.locked : ToolError.damaged
        }
    }
}
