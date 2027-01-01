import CoreGraphics
import FormatKit
import Foundation
import NaturalLanguage
import PDFKit
import QPDFKit
import ToolModel

enum ExportLanguage {
    /// The language of a text, or English if it can't be told.
    static func guess(_ text: String) -> String {
        guard let found = NLLanguageRecognizer.dominantLanguage(for: text), found != .undetermined else { return "en" }
        return found.rawValue
    }
}

enum ExportWords {
    static func pages(_ n: Int) -> String { n == 1 ? "1 page" : "\(n) pages" }
    /// "Page 3" or "Pages 2-4, 9", from zero-based pages.
    static func list(_ pages: [Int], capital: Bool = true) -> String {
        let word = pages.count == 1 ? "page" : "pages"
        return (capital ? word.capitalized : word) + " " + PageSelection.format(pages.sorted())
    }
}

/// Collects the results of a job with one or more files, so that one bad file doesn't stop the others.
struct ExportBatch {
    let job: ToolJob
    private(set) var urls: [URL] = []
    private(set) var notes: [String] = []
    private(set) var tips: [String] = []
    private var first: ToolError?
    private var number = 0

    init(_ job: ToolJob) { self.job = job }

    mutating func add(_ url: URL) { urls.append(url) }

    /// With several files, notes say which one they are about.
    mutating func note(_ text: String, _ file: InputFile) {
        let line = job.files.count > 1 ? "\(file.name): \(text)" : text
        if !notes.contains(line) { notes.append(line) }
    }

    /// Good to know, but nothing to check.
    mutating func tip(_ text: String, _ file: InputFile) {
        let line = job.files.count > 1 ? "\(file.name): \(text)" : text
        if !tips.contains(line) { tips.append(line) }
    }

    mutating func start(_ n: Int) { number = n }

    func report(_ done: Int, of total: Int, from low: Double = 0, to high: Double = 1) {
        let part = low + (high - low) * Double(done) / Double(max(1, total))
        job.report(ToolProgress((Double(number) + part) / Double(max(1, job.files.count)), "Page \(min(done, total)) of \(total)"))
    }

    /// Remembers why a file couldn't be used. Cancelling still ends the job.
    mutating func fail(_ file: InputFile, _ error: Error) throws {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
        let known: ToolError
        if let e = error as? ToolError { known = e }
        else if let e = error as? FormatError { known = e.reason == .tooLarge ? ToolError("The result is too large", "Try fewer pages at a time.") : ToolError("This couldn't be saved", e.message) }
        else if error is ExportZip.Problem { known = ToolError("The result is too large", "Try fewer pages at a time.") }
        else if error is QPDFError { known = .damaged }
        else if job.files.count == 1 { throw error }
        else { known = .unreadable(file.name) }
        if job.files.count == 1 { throw known }
        if first == nil { first = known }
        notes.append("\(file.name) was left out. \(known.title).")
    }

    func result(_ message: String, text: String? = nil, report: [ReportSection] = []) throws -> ToolResult {
        guard !urls.isEmpty else { throw first ?? ToolError("Nothing to convert", "Pick a PDF first.") }
        return ToolResult(files: urls, message: message, notes: notes, tips: tips, text: text, report: report)
    }
}

/// What was read from the chosen pages of one PDF.
struct ExportContent {
    var result: LayoutResult
    /// The pages without their letters, which are in `result`.
    var pages: [ExportPage]
    /// Zero-based pages that show something but have no text.
    var scans: [Int] = []
    /// Zero-based pages whose fonts don't say which letters they show.
    var unreadable: [Int] = []
    var hasText: Bool { result.pages.contains { $0.hasText } }

    /// What to say about pictures that are not in the new file, or nil if none is missing.
    func pictureNote(kept: Bool) -> String? {
        let drawings = pages.contains { $0.missingDrawings > 0 }, photos = !kept && pages.contains { !$0.pictures.isEmpty }
        return switch (photos, drawings) {
        case (true, true): "Pictures and drawings were left out."
        case (true, false): "Pictures were left out."
        case (false, true): "Drawings were left out."
        case (false, false): nil
        }
    }

    var notes: [String] {
        var out: [String] = []
        if !scans.isEmpty { out.append("\(ExportWords.list(scans)) \(scans.count == 1 ? "has" : "have") no text, only pictures. If you need the words, make the PDF searchable first.") }
        if !unreadable.isEmpty { out.append("The text on \(ExportWords.list(unreadable, capital: false)) was left out, because its fonts don't say which letters they show. Making the PDF searchable first can fix this.") }
        return out
    }
}

/// One PDF, open for reading its text and drawing its pages.
final class ExportSource {
    let file: InputFile
    let document: QPDFDocument
    private let changed: Bool
    /// What to say about form fields that couldn't be shown in full.
    let fieldNote: String?
    private var drawable: PDFDocument?

    init(_ file: InputFile) throws {
        self.file = file
        document = try PDFSource.structure(file)
        guard document.pageCount > 0 else { throw ToolError.damaged }
        let flat = try ExportPrepare.flatten(document)
        changed = flat.changed
        fieldNote = EditSupport.missingLetters(flat.missingLetters)
    }

    static let noText = ToolError("No text found", "This PDF only has pictures of text. Make it searchable first, then convert it.", fix: "ocr")

    /// The same pages for PDFKit, with notes and form fields where they were flattened.
    func pdf() throws -> PDFDocument {
        if let drawable { return drawable }
        let d: PDFDocument = try changed ? PDFSource.document(document.write()) : PDFSource.document(file)
        drawable = d
        return d
    }
    func page(_ index: Int) throws -> PDFPage {
        guard let p = try pdf().page(at: index) else { throw ToolError.damaged }
        return p
    }

    /// Reads text and layout. `fallback` asks PDFKit where the file's own fonts don't explain their letters.
    func read(_ indices: [Int], furniture: Bool = true, figures: Bool = false, skipInvisible: Bool = false, fallback: Bool = true, report: (Int) -> Void) throws -> ExportContent {
        // Pictures written straight into the content are only kept when their streams are.
        let reader = ExportReader(document, options: .init(figures: figures, skipInvisible: skipInvisible))
        let analyzer = LayoutAnalyzer(.init(removeFurniture: furniture))
        var pages: [ExportPage] = [], unreadable: [Int] = []
        for (n, index) in indices.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                var page = try reader.read(index)
                if fallback, page.glyphs > 0, page.unknown * 10 > page.glyphs {
                    var missing = Double(page.unknown) / Double(page.glyphs)
                    if let other = try kitGlyphs(index), other.missing < missing { page.layout.glyphs = other.glyphs; missing = other.missing }
                    if missing > 0.3 { page.layout.glyphs = []; unreadable.append(index) }
                }
                analyzer.add(page.layout)
                page.layout.glyphs = []
                pages.append(page)
            }
            report(n + 1)
        }
        let result = analyzer.finish()
        let empty = Set(result.pagesWithoutText)
        let scans = pages.filter { empty.contains($0.layout.index) && !unreadable.contains($0.layout.index) && (!$0.pictures.isEmpty || !$0.regions.isEmpty) }.map(\.layout.index)
        return ExportContent(result: result, pages: pages, scans: scans, unreadable: unreadable)
    }

    /// Letters and places as PDFKit sees them, with the share of letters it can't name either.
    private func kitGlyphs(_ index: Int) throws -> (glyphs: [LayoutGlyph], missing: Double)? {
        let page = try self.page(index)
        guard let text = page.string, !text.isEmpty else { return nil }
        let geometry = document.geometry(ofPage: index)
        let whole = text as NSString
        var glyphs: [LayoutGlyph] = []
        var bad = 0, at = 0
        while at < whole.length {
            let range = whole.rangeOfComposedCharacterSequence(at: at)
            defer { at = max(at + 1, range.location + range.length) }
            let letter = ExportReader.clean(whole.substring(with: range))
            guard letter.contains(where: { !$0.isWhitespace }) else { continue }
            let box = page.characterBounds(at: range.location)
            guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { continue }
            let r = geometry.fromTop([Double(box.minX), Double(box.minY), Double(box.maxX), Double(box.maxY)])
            let isBad = letter.unicodeScalars.contains { $0.value == 0xFFFD || (0xE000...0xF8FF).contains($0.value) }
            if isBad { bad += 1 }
            glyphs.append(LayoutGlyph(isBad ? "\u{FFFD}" : letter, x: r.left, y: r.top + 0.8 * r.height, advance: r.width, ascent: 0.8 * r.height, descent: 0.2 * r.height, style: LayoutStyle(size: (r.height * 10).rounded() / 10)))
        }
        guard !glyphs.isEmpty else { return nil }
        return (glyphs, Double(bad) / Double(glyphs.count))
    }

    /// The document's language as the file states it, or as its words suggest.
    func language(_ result: LayoutResult) -> String {
        if let stated = document.root["/Lang"]?.string, stated.count >= 2 { return stated }
        var sample = ""
        for page in result.pages {
            for line in page.allLines where sample.count < 3000 { sample += line.text + "\n" }
            if sample.count >= 3000 { break }
        }
        return ExportLanguage.guess(sample)
    }

    // MARK: Pictures

    /// JPEG or PNG data for every picture the text refers to.
    func images(_ content: ExportContent, report: (Int) -> Void) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for (n, page) in content.result.pages.enumerated() {
            try Task.checkCancellation()
            guard n < content.pages.count else { break }
            let source = content.pages[n]
            for block in page.blocks {
                guard case let .image(id) = block.kind, out[id] == nil else { continue }
                try Task.checkCancellation()
                out[id] = try autoreleasepool { try data(for: id, block.rect, source) }
            }
            report(n + 1)
        }
        return out
    }

    private func data(for id: String, _ rect: LayoutRect, _ source: ExportPage) throws -> Data? {
        if let picture = source.pictures.first(where: { $0.id == id }) {
            if let object = picture.object, let original = ExportImages.original(object), original.ext == "jpg" { return original.data }
            let clear = ExportImages.isClear(picture)
            if let sheet = try ExportImages.sheet(picture, page: source, in: document), let image = try ExportDrawing.picture(sheet.data, unit: sheet.unit, clear: clear, longest: 2400) {
                return try Self.packed(image, clear: clear)
            }
        }
        // Drawings, cut-off pictures and anything that couldn't be taken out on its own are drawn from the page.
        let area = source.regions.first { $0.id == id }?.rect ?? rect
        guard let image = try ExportDrawing.region(page(source.layout.index), area, dpi: 200) else { return nil }
        return try Self.packed(image, clear: false)
    }

    /// Photos become JPEG, small and see-through pictures PNG.
    static func packed(_ image: CGImage, clear: Bool) throws -> Data {
        if clear || image.width * image.height < 200_000 { return try ImageCodec.encode(image, as: .png) }
        return try ImageCodec.encode(image, as: .jpg, quality: 0.88)
    }
}

enum ExportDrawing {
    private static let memory = ToolError("Not enough memory", "Try a lower sharpness, or fewer pages at a time.")

    /// Draws the single picture of a sheet at its own size, or smaller if it would be longer than `longest`.
    static func picture(_ sheet: Data, unit: Double, clear: Bool, longest: Int? = nil) throws -> CGImage? {
        guard let provider = CGDataProvider(data: sheet as CFData), let pdf = CGPDFDocument(provider), let page = pdf.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        var scale = CGFloat(unit)
        if let longest { scale = min(scale, CGFloat(longest) / max(box.width, box.height)) }
        let pixels = box.width * box.height * scale * scale
        if pixels > PageImage.pixelLimit { scale *= (PageImage.pixelLimit / pixels).squareRoot() }
        let width = max(1, Int((box.width * scale).rounded())), height = max(1, Int((box.height * scale).rounded()))
        guard let c = PageImage.bitmap(width: width, height: height, alpha: clear) else { throw memory }
        if !clear { c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        // At its own size every pixel is copied, not mixed with its neighbors.
        c.interpolationQuality = scale == CGFloat(unit) ? .none : .high
        c.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        c.drawPDFPage(page)
        return c.makeImage()
    }

    /// A part of a page, given from the top left as people see it.
    static func region(_ page: PDFPage, _ rect: LayoutRect, dpi: CGFloat) throws -> CGImage? {
        guard rect.width > 0.5, rect.height > 0.5 else { return nil }
        let size = page.displaySize
        var scale = dpi / 72
        let pixels = CGFloat(rect.width * rect.height) * scale * scale
        let limit = PageImage.pixelLimit / 4
        if pixels > limit { scale *= (limit / pixels).squareRoot() }
        let width = max(1, Int((CGFloat(rect.width) * scale).rounded())), height = max(1, Int((CGFloat(rect.height) * scale).rounded()))
        guard let c = PageImage.bitmap(width: width, height: height) else { throw memory }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        c.interpolationQuality = .high
        let bottom = size.height - CGFloat(rect.maxY)
        page.drawUpright(in: c, rect: CGRect(x: -CGFloat(rect.x) * scale, y: -bottom * scale, width: size.width * scale, height: size.height * scale))
        return c.makeImage()
    }

    /// True if a page is so large that it can't be drawn as sharp as asked.
    static func isReduced(_ page: PDFPage, dpi: CGFloat) -> Bool {
        let size = page.displaySize
        return size.width * size.height * dpi * dpi / 5184 > PageImage.pixelLimit
    }
}
