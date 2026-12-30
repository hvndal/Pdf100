import FormatKit
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// PDF to PowerPoint, one slide per page.
struct SlideExportRunner: ToolRunner {
    static let tools: [ToolID] = ["to-powerpoint"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var batch = ExportBatch(job)
        var count = 0
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            batch.start(n)
            do {
                let made = job.options.string("mode") == "exact" ? try exact(file, job) : try editable(file, job, &batch)
                let slides = made.slides, progress = batch
                let url = job.output(file.name, "pptx")
                // Every page is drawn when its slide is written, so the pictures are never in memory together.
                let zip = try ExportZip(url)
                try PptxWriter.write(slides, title: file.name, picture: { n in
                    let data = try picture(made.pdf, made.pages[n], quality: made.quality)
                    progress.report(n + 1, of: slides.count, from: made.start)
                    return data
                }, add: { try zip.add($0, $1) })
                try zip.finish()
                batch.add(url)
                if let size = slides.first, slides.contains(where: { abs($0.width - size.width) > 1 || abs($0.height - size.height) > 1 }) {
                    batch.note("A presentation has one slide size, so pages of another size were scaled to fit the first one.", file)
                }
                count += slides.count
            } catch { try batch.fail(file, error) }
        }
        return try batch.result("Made \(count == 1 ? "1 slide" : "\(count) slides")\(batch.urls.count > 1 ? " in \(batch.urls.count) files" : "").")
    }

    /// Slides without their pictures, and what it takes to draw those.
    private struct Deck { let slides: [SlideContent]; let pdf: PDFDocument; let pages: [Int]; let quality: Double; let start: Double }

    private func exact(_ file: InputFile, _ job: ToolJob) throws -> Deck {
        let pdf = try PDFSource.document(file)
        let indices = try PDFSource.selection(job, count: pdf.pageCount)
        return Deck(slides: try indices.map { try slide(pdf, $0) }, pdf: pdf, pages: indices, quality: 0.88, start: 0)
    }

    private func slide(_ pdf: PDFDocument, _ index: Int, _ boxes: [SlideContent.TextBox] = []) throws -> SlideContent {
        guard let page = pdf.page(at: index) else { throw ToolError.damaged }
        return SlideContent(width: Double(page.displaySize.width), height: Double(page.displaySize.height), boxes: boxes)
    }

    private func picture(_ pdf: PDFDocument, _ index: Int, quality: Double) throws -> Data {
        try Task.checkCancellation()
        guard let page = pdf.page(at: index) else { throw ToolError.damaged }
        let size = page.displaySize
        return try autoreleasepool {
            // Slides fill a screen of at most about 3000 pixels, whatever the page size on paper.
            let dpi = min(300, max(48, 2400 / max(1, max(size.width, size.height)) * 72))
            return try ImageCodec.encode(PageImage.render(page, dpi: dpi), as: .jpg, quality: quality)
        }
    }

    private func editable(_ file: InputFile, _ job: ToolJob, _ batch: inout ExportBatch) throws -> Deck {
        let source = try ExportSource(file)
        if let note = source.fieldNote { batch.note(note, file) }
        let indices = try PDFSource.selection(job, count: source.document.pageCount)
        let progress = batch
        // Text under a scan is invisible and the scan already shows it, so it doesn't become boxes.
        let content = try source.read(indices, furniture: false, skipInvisible: true, fallback: false) { progress.report($0, of: indices.count, to: 0.4) }
        let maker = LayoutSlides(content.result)
        let reader = ExportReader(source.document, options: .init(keepStreams: true))
        var boxes: [[SlideContent.TextBox]] = []
        var plain: [Int] = []
        var done: Set<Int> = []
        for page in content.result.pages {
            try Task.checkCancellation()
            let made = maker.boxes(page)
            boxes.append(made.boxes)
            if made.boxes.isEmpty {
                let read = content.pages.first { $0.layout.index == page.index }
                if page.hasText || !(read?.pictures.isEmpty ?? true) { plain.append(page.index) }
            } else if done.insert(page.index).inserted {
                try autoreleasepool { ExportRewriter.hideText(made.sources, page: page.index, content: try reader.read(page.index), in: source.document) }
            }
        }
        if !plain.isEmpty { batch.note("\(ExportWords.list(plain)) \(plain.count == 1 ? "has" : "have") no text that can be edited, so \(plain.count == 1 ? "it is" : "they are") a picture.", file) }
        batch.note("Fonts that aren't on your device are replaced, so lines may run a little longer or shorter.", file)
        let quiet = try PDFSource.document(source.document.write())
        let slides = try indices.enumerated().map { n, index in try slide(quiet, index, n < boxes.count ? boxes[n] : []) }
        return Deck(slides: slides, pdf: quiet, pages: indices, quality: 0.85, start: 0.4)
    }
}
