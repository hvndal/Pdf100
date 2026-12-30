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
                let slides: [SlideContent]
                if job.options.string("mode") == "exact" { slides = try exact(file, job, batch) } else { slides = try editable(file, job, &batch) }
                let url = job.output(file.name, "pptx")
                try PptxWriter.write(slides, title: file.name).write(to: url)
                batch.add(url)
                if let size = slides.first, slides.contains(where: { abs($0.width - size.width) > 1 || abs($0.height - size.height) > 1 }) {
                    batch.note("A presentation has one slide size, so pages of another size were scaled to fit the first one.", file)
                }
                count += slides.count
            } catch { try batch.fail(file, error) }
        }
        return try batch.result("Made \(count == 1 ? "1 slide" : "\(count) slides")\(batch.urls.count > 1 ? " in \(batch.urls.count) files" : "").")
    }

    private func exact(_ file: InputFile, _ job: ToolJob, _ progress: ExportBatch) throws -> [SlideContent] {
        let pdf = try PDFSource.document(file)
        let indices = try PDFSource.selection(job, count: pdf.pageCount)
        return try indices.enumerated().map { n, index in
            let slide = try picture(pdf, index, quality: 0.88)
            progress.report(n + 1, of: indices.count)
            return slide
        }
    }

    private func picture(_ pdf: PDFDocument, _ index: Int, quality: Double) throws -> SlideContent {
        try Task.checkCancellation()
        guard let page = pdf.page(at: index) else { throw ToolError.damaged }
        let size = page.displaySize
        return try autoreleasepool {
            // Slides fill a screen of at most about 3000 pixels, whatever the page size on paper.
            let dpi = min(300, max(48, 2400 / max(1, max(size.width, size.height)) * 72))
            let data = try ImageCodec.encode(PageImage.render(page, dpi: dpi), as: .jpg, quality: quality)
            return SlideContent(width: Double(size.width), height: Double(size.height), background: data)
        }
    }

    private func editable(_ file: InputFile, _ job: ToolJob, _ batch: inout ExportBatch) throws -> [SlideContent] {
        let source = try ExportSource(file)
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
        return try indices.enumerated().map { n, index in
            var slide = try picture(quiet, index, quality: 0.85)
            slide.boxes = n < boxes.count ? boxes[n] : []
            progress.report(n + 1, of: indices.count, from: 0.4)
            return slide
        }
    }
}
