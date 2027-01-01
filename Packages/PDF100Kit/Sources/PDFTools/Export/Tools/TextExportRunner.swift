import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// PDF to ebook, Markdown, text, RTF, web page, XML and Word.
struct TextExportRunner: ToolRunner {
    static let tools: [ToolID] = ["to-epub", "to-markdown", "to-text", "to-rtf", "to-html", "to-xml", "to-word"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var batch = ExportBatch(job)
        var pages = 0
        var text: String?
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            batch.start(n)
            do {
                let made = try convert(file, job, &batch)
                pages += made.pages
                // Only a text of a size that is comfortable to scroll is also shown on screen.
                if job.files.count == 1, let t = made.text, t.count <= 100_000 { text = t }
            } catch { try batch.fail(file, error) }
        }
        return try batch.result(message(job.tool, pages: pages, files: batch.urls.count), text: text)
    }

    private func message(_ tool: ToolID, pages: Int, files: Int) -> String {
        let what: String
        switch tool {
        case "to-epub": what = "an ebook"
        case "to-markdown": what = "Markdown"
        case "to-text": what = "plain text"
        case "to-rtf": what = "RTF"
        case "to-html": what = files == 1 ? "a web page" : "web pages"
        case "to-xml": what = "XML"
        default: what = files == 1 ? "a Word document" : "Word documents"
        }
        return "Turned \(ExportWords.pages(pages)) into \(what)."
    }

    private func convert(_ file: InputFile, _ job: ToolJob, _ batch: inout ExportBatch) throws -> (pages: Int, text: String?) {
        let source = try ExportSource(file)
        let indices = try PDFSource.selection(job, count: source.document.pageCount)
        let layout = job.options.string("layout")
        let exact = job.tool == "to-html" && layout == "exact", keep = job.tool == "to-text" && layout == "keep"
        let flows = !exact && !keep && job.tool != "to-xml"
        let wantsImages: Bool
        switch job.tool {
        case "to-epub", "to-word": wantsImages = job.options.bool("images")
        case "to-markdown", "to-rtf", "to-html": wantsImages = !exact
        default: wantsImages = false
        }
        let progress = batch
        let middle = exact || wantsImages ? 0.5 : 0.95
        let content = try source.read(indices, furniture: flows, figures: wantsImages) { progress.report($0, of: indices.count, to: middle) }
        if !exact {
            guard content.hasText else {
                if !content.unreadable.isEmpty { throw ToolError("The text couldn't be read", "The fonts in this PDF don't say which letters they show. Make it searchable first, then convert it.", fix: "ocr") }
                throw ExportSource.noText
            }
        }
        for note in content.notes + [source.fieldNote].compactMap({ $0 }) { batch.note(note, file) }
        if flows, content.result.removedFurniture { batch.note("Headers, footers and page numbers that repeat were left out.", file) }
        if !exact, let note = content.pictureNote(kept: wantsImages) { batch.note(note, file) }

        if exact {
            batch.add(try exactPage(source, content, job, progress))
            return (indices.count, nil)
        }
        if keep {
            let text = content.result.pages.map { LayoutText.grid($0) }.joined(separator: "\n\n")
            batch.add(try save(Data(text.utf8), job, file, "txt"))
            return (indices.count, text)
        }
        if job.tool == "to-xml" {
            let data = LayoutXML.write(content.result, title: file.name, pageCount: source.document.pageCount)
            batch.add(try save(data, job, file, "xml"))
            return (indices.count, nil)
        }

        var images: [String: Data] = [:]
        if wantsImages { images = try source.images(content) { progress.report($0, of: indices.count, from: middle, to: 0.95) } }
        try Task.checkCancellation()
        var title = file.name, author = source.document.info("Author")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if job.tool == "to-epub" {
            let typed = job.options.string("title").trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty { title = typed }
            let name = job.options.string("author").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { author = name }
        }
        let styled = job.tool == "to-word" || job.tool == "to-rtf"
        let document = content.result.document(title: title, author: author, language: source.language(content.result), images: images, detail: .init(styled: styled, pageBreaks: styled))
        switch job.tool {
        case "to-epub": batch.add(try save(EpubWriter.write(document), job, file, "epub"))
        case "to-markdown": batch.add(try save(MarkdownWriter.write(document), job, file, "md"))
        case "to-rtf": batch.add(try save(RTFWriter.write(document), job, file, "rtf"))
        case "to-html": batch.add(try save(HTMLWriter.write(document), job, file, "html"))
        case "to-word": batch.add(try save(DocxWriter.write(document), job, file, "docx"))
        default:
            let data = try TextWriter.write(document)
            batch.add(try save(data, job, file, "txt"))
            return (indices.count, String(decoding: data, as: UTF8.self))
        }
        return (indices.count, nil)
    }

    private func save(_ data: Data, _ job: ToolJob, _ file: InputFile, _ ext: String) throws -> URL {
        let url = job.output(file.name, ext)
        try data.write(to: url)
        return url
    }

    /// Writes page by page, so the pictures of a long document are never in memory together.
    private func exactPage(_ source: ExportSource, _ content: ExportContent, _ job: ToolJob, _ progress: ExportBatch) throws -> URL {
        let url = job.output(source.file.name, "html")
        try Data(ExactHTML.head(title: source.file.name, language: source.language(content.result)).utf8).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        _ = try handle.seekToEnd()
        for (n, page) in content.result.pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try PageImage.render(source.page(page.index), dpi: 144)
                let picture = try ImageCodec.encode(image, as: .jpg, quality: 0.8)
                let links = n < content.pages.count ? content.pages[n].layout.links : []
                try handle.write(contentsOf: Data(ExactHTML.page(page, picture: picture, mime: "image/jpeg", links: links).utf8))
            }
            progress.report(n + 1, of: content.result.pages.count, from: 0.5)
        }
        try handle.write(contentsOf: Data(ExactHTML.tail.utf8))
        return url
    }
}
