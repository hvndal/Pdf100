import CoreGraphics
import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// Books, notes, web pages, text, Word, Excel, PowerPoint, OpenDocument and iWork files to PDF.
struct DocumentsToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-epub", "from-markdown", "from-html", "from-text", "from-rtf", "from-word", "from-excel", "from-powerpoint", "from-office"]

    /// A finished PDF and what the person should know about it.
    private struct Output {
        var data: Data
        var title = ""
        var notes: [String] = []
    }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let link = job.tool == "from-html" ? job.options.string("url").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard !job.files.isEmpty || !link.isEmpty else {
            throw job.tool == "from-html" ? ToolError("Nothing to convert", "Type a web address or pick a saved HTML file.") : ToolError("Nothing to convert", "Pick a file first.")
        }
        var making = Making(job)
        let total = job.files.count + (link.isEmpty ? 0 : 1)
        if !link.isEmpty {
            guard let url = PageSource.address(link) else { throw ToolError("This isn't a web address", "Type it like example.com or example.com/page.") }
            job.report(ToolProgress(nil, "Loading \(url.host ?? "page")"))
            do {
                let printer = await WebPrinter(onPage: Self.reporter(job, 0, total))
                let data = try await printer.pdf(webAddress: url, paper: Self.paper(job))
                let title = await printer.title
                let name = title.isEmpty ? (url.host ?? "Web page") : title
                try making.save(data, name: name, title: name)
            } catch { try making.fail(url.host ?? link, error) }
        }
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            let index = n + (link.isEmpty ? 0 : 1)
            job.report(ToolProgress(Double(index) / Double(total), total == 1 ? "Reading \(file.name)" : "File \(index + 1) of \(total)"))
            do {
                let output = try await convert(file, job, WebPrinter(onPage: Self.reporter(job, index, total)))
                try making.save(output.data, name: file.name, title: output.title.isEmpty ? file.name : output.title)
                output.notes.forEach { making.note($0) }
            } catch { try making.fail(file.url.lastPathComponent, error) }
        }
        return try making.result()
    }

    private static func reporter(_ job: ToolJob, _ index: Int, _ total: Int) -> @Sendable (Int, Int) -> Void {
        { page, pages in job.report(ToolProgress((Double(index) + Double(page) / Double(max(1, pages))) / Double(max(1, total)), "Page \(page) of \(pages)")) }
    }

    /// The chosen paper, turned if asked.
    static func paper(_ job: ToolJob) -> CGSize {
        let size = Paper.size(job.options.string("paper"))
        return job.options.string("orientation") == "landscape" ? CGSize(width: size.height, height: size.width) : size
    }

    // MARK: One file

    private func convert(_ file: InputFile, _ job: ToolJob, _ printer: WebPrinter) async throws -> Output {
        let paper = Self.paper(job)
        let ext = file.url.pathExtension.lowercased()
        switch job.tool {
        case "from-epub":
            let book = try EpubReader.read(Data(contentsOf: file.url, options: .mappedIfSafe), name: file.url.lastPathComponent)
            return try await lay(book, paper, .normal, printer, textPoints: job.options.double("size", 12))
        case "from-markdown":
            return try await lay(MarkdownReader.read(Data(contentsOf: file.url), name: file.url.lastPathComponent), paper, .normal, printer)
        case "from-html":
            return try await lay(PageSource.savedPage(file.url), paper, .normal, printer)
        case "from-text":
            return try await text(file, job, paper, printer)
        case "from-rtf":
            return try await lay(RTFReader.read(Data(contentsOf: file.url), name: file.url.lastPathComponent), paper, .normal, printer)
        case "from-excel":
            return try await excel(file, paper, printer)
        case "from-powerpoint":
            return try await powerpoint(file, printer)
        case "from-office":
            if ["pages", "numbers", "key"].contains(ext) { return try await iWork(file, paper, printer) }
            let bundle = try ODFReader.read(Data(contentsOf: file.url), name: file.url.lastPathComponent)
            return try await lay(bundle, paper, ext == "ods" ? .narrow : .normal, printer, isSheet: ext == "ods")
        default:
            return try await word(file, paper, printer)
        }
    }

    private func lay(_ bundle: HTMLBundle, _ paper: CGSize, _ margins: WebPrinter.Margins, _ printer: WebPrinter, textPoints: Double? = nil, isSheet: Bool = false) async throws -> Output {
        let data = try await printer.pdf(bundle, paper: paper, margins: margins, textPoints: textPoints, repeatsFirstRow: isSheet)
        var output = Output(data: data, title: bundle.title, notes: bundle.notes)
        let scale = await printer.smallestScale
        if isSheet, scale < 0.5 { output.notes.append("A wide sheet was shrunk to \(Int((scale * 100).rounded()))% to fit. Landscape or larger paper makes it easier to read.") }
        if PageSource.needsInternet(bundle.html) { output.notes.append("Pictures and styles from the internet were left out, because files are converted offline.") }
        if PageSource.missesPictures(bundle) { output.notes.append("Some pictures are kept in other files, so they're not in the PDF.") }
        if PageSource.hasLinks(bundle.html) { output.notes.append("Links show as text and can't be tapped in the PDF.") }
        return output
    }

    private func text(_ file: InputFile, _ job: ToolJob, _ paper: CGSize, _ printer: WebPrinter) async throws -> Output {
        let data = try Data(contentsOf: file.url), notes = [TextDecoding.note(data)].compactMap { $0 }
        let parts = PageSource.text(TextDecoding.string(data), title: file.name, font: job.options.string("font"))
        guard !parts.isEmpty, parts.contains(where: { PageSource.first(#"class="t" dir="auto">\s*([^\s<])"#, in: $0.html) != nil }) else {
            throw ToolError("\(file.url.lastPathComponent) is empty", "Pick a file with text in it.")
        }
        if parts.count == 1 { return Output(data: try await printer.pdf(parts[0], paper: paper), notes: notes) }
        // Very long texts are laid out in pieces, so that the phone doesn't run out of memory.
        let builder = try PageBuilder()
        for (n, part) in parts.enumerated() {
            job.report(ToolProgress(Double(n) / Double(parts.count), "Part \(n + 1) of \(parts.count)"))
            try builder.add(pdf: try await WebPrinter().pdf(part, paper: paper))
        }
        return Output(data: try builder.finish(title: file.name).write(), notes: notes)
    }

    // MARK: Office

    private enum Container { case zip, old, rtf, html, xml, webArchive, other }
    /// Old programs often saved one format under another's name, so the content decides.
    private static func container(_ data: Data) -> Container {
        if data.starts(with: Data("PK".utf8)) { return .zip }
        if CompoundFile.looksLikeOne(data) { return .old }
        let head = TextDecoding.string(Data(data.prefix(1024))).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if head.hasPrefix("{\\rtf") { return .rtf }
        // The web archive comes first, because it has a page inside.
        if head.hasPrefix("mime-version:") || head.contains("\nmime-version:") { return .webArchive }
        if head.contains("<html") || head.hasPrefix("<!doctype html") || head.hasPrefix("<table") { return .html }
        if head.hasPrefix("<?xml") { return .xml }
        return .other
    }
    private static func checkPassword(_ data: Data) throws {
        if CompoundFile(data)?.isProtected == true { throw FormatError(.protected, "The file has a password.") }
    }

    /// Uses the app's own reader, and the system's if that fails. A password is never worked around.
    private func read(_ file: InputFile, _ paper: CGSize, _ margins: WebPrinter.Margins, _ printer: WebPrinter, isSheet: Bool = false, _ reader: () throws -> HTMLBundle) async throws -> Output {
        do { return try await lay(try reader(), paper, margins, printer, isSheet: isSheet) } catch {
            if error is CancellationError || (error as? FormatError)?.reason == .protected { throw error }
            guard let data = try? await WebPrinter().pdf(fileAt: file.url, paper: paper, margins: margins) else { try Task.checkCancellation(); throw error }
            return Output(data: data, notes: ["\(file.url.lastPathComponent) was laid out in a simpler way. Check that everything is there."])
        }
    }

    private func word(_ file: InputFile, _ paper: CGSize, _ printer: WebPrinter) async throws -> Output {
        let data = try Data(contentsOf: file.url, options: .mappedIfSafe), name = file.url.lastPathComponent
        switch Self.container(data) {
        case .zip: return try await read(file, paper, .normal, printer) { try WordReader.read(data, name: name) }
        case .rtf: return try await lay(RTFReader.read(data, name: name), paper, .normal, printer)
        case .html: return try await lay(PageSource.savedPage(file.url), paper, .normal, printer)
        case .old, .xml, .webArchive, .other:
            try Self.checkPassword(data)
            return Output(data: try await printer.pdf(fileAt: file.url, paper: paper), notes: ["\(name) is in the old Word format. Text size, tables, headers and footers can differ from Word. For a better PDF, save it as .docx first."])
        }
    }

    private func excel(_ file: InputFile, _ paper: CGSize, _ printer: WebPrinter) async throws -> Output {
        let data = try Data(contentsOf: file.url, options: .mappedIfSafe), name = file.name
        switch Self.container(data) {
        case .zip: return try await read(file, paper, .narrow, printer, isSheet: true) { try SheetReader.read(data, name: name + ".xlsx") }
        case .old:
            try Self.checkPassword(data)
            var output = try await read(file, paper, .narrow, printer, isSheet: true) { try SheetReader.read(LegacyExcel.xlsx(from: data), name: name + ".xlsx") }
            output.notes.append("\(file.url.lastPathComponent) is in the old Excel format. Its cells are all there, but charts and pictures are left out.")
            return output
        case .html: return try await lay(PageSource.savedPage(file.url), paper, .narrow, printer, isSheet: true)
        // Read as plain text, these would print their own source code.
        case .xml: throw FormatError(.unsupported, "It's saved in Excel's old XML format. Save it as .xlsx first.")
        case .webArchive: throw FormatError(.unsupported, "It's a web archive. Save it as .xlsx first.")
        case .rtf, .other: return try await lay(SheetReader.read(data, name: name + ".csv"), paper, .narrow, printer, isSheet: true)
        }
    }

    private func powerpoint(_ file: InputFile, _ printer: WebPrinter) async throws -> Output {
        let data = try Data(contentsOf: file.url, options: .mappedIfSafe), name = file.url.lastPathComponent
        let slide = CGSize(width: 720, height: 540)
        if Self.container(data) == .zip {
            do { return try await lay(SlidesReader.read(data, name: name), slide, .normal, printer) } catch {
                if error is CancellationError || (error as? FormatError)?.reason == .protected { throw error }
                guard let shown = try? await WebPrinter().pdf(fileAt: file.url, paper: slide, margins: .narrow, asSlides: true) else { try Task.checkCancellation(); throw error }
                return Output(data: shown.data, notes: [Self.slideNote(name, shown.foundSlides)])
            }
        }
        try Self.checkPassword(data)
        let shown = try await printer.pdf(fileAt: file.url, paper: slide, margins: .narrow, asSlides: true)
        return Output(data: shown.data, notes: [Self.slideNote(name, shown.foundSlides)])
    }
    private static func slideNote(_ name: String, _ found: Bool) -> String {
        found ? "\(name) was drawn in a simpler way. Check that every slide looks right." : "The slides in \(name) couldn't be told apart, so they run on from page to page."
    }

    private func iWork(_ file: InputFile, _ paper: CGSize, _ printer: WebPrinter) async throws -> Output {
        let name = file.url.lastPathComponent
        var picture: Data?
        do {
            switch try IWorkReader.preview(file.url) {
            case let .pdf(data): return Output(data: data)
            case let .image(data): picture = data
            }
        } catch { if error is CancellationError || (error as? FormatError)?.reason == .protected { throw error } }
        // Newer files hold only a small picture of the first page. The system can sometimes show more.
        do {
            if name.lowercased().hasSuffix(".key") {
                let shown = try await printer.pdf(fileAt: file.url, paper: CGSize(width: 720, height: 540), margins: .narrow, asSlides: true)
                return Output(data: shown.data, notes: [Self.slideNote(name, shown.foundSlides)])
            }
            return Output(data: try await printer.pdf(fileAt: file.url, paper: paper), notes: ["\(name) was laid out in a simpler way. Check that everything is there."])
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            guard let picture else { throw ToolError("\(name) can't be read on iPhone", "Open it in its own app and choose Export to PDF.") }
            let builder = try PageBuilder()
            _ = try PictureReader.add(picture, name: name, to: builder, page: .paper(width: Double(paper.width), height: Double(paper.height)), margin: 0)
            return Output(data: try builder.finish(title: file.name).write(), notes: ["\(name) holds only a preview, so the PDF has just its first page. For all pages, open it in its own app and choose Export to PDF."])
        }
    }
}
