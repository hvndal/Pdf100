import CoreGraphics
import CoreText
import FormatKit
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// PDF to PDF/A-2b, PDF/X-4 or PDF/UA-1.
struct ArchiveRunner: ToolRunner {
    static let tools: [ToolID] = ["to-archive"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError("Nothing to convert", "Pick a PDF first.") }
        let standard = ExportArchive.Standard(rawValue: job.options.string("standard")) ?? .archive
        let document = try PDFSource.structure(file)
        let count = document.pageCount
        guard count > 0 else { throw ToolError.damaged }
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data? else { throw ToolError("The colors couldn't be described", "Restart the app and try again.") }
        let cmyk = CGColorSpace(name: CGColorSpace.genericCMYK)?.copyICCData() as Data?
        if standard == .print, cmyk == nil { throw ToolError("The colors couldn't be described", "Restart the app and try again.") }

        // Pages are drawn from the original, before anything is taken out.
        let original = try PDFSource.document(file)
        let plain = try PDFSource.structure(file)
        try ExportPrepare.flatten(plain)
        let reader = ExportReader(plain)
        var archive = ExportArchive(document: document, standard: standard, title: file.name, language: language(original), rgbProfile: rgb, cmykProfile: cmyk, redraw: { index in
            guard let page = original.page(at: index) else { throw ToolError.damaged }
            return try autoreleasepool { try Self.redraw(page, text: reader.read(index).layout) }
        })
        archive.progress = { part in job.report(ToolProgress(part, "Page \(min(count, Int(part * Double(count)) + 1)) of \(count)")) }
        let report: ExportArchive.Report
        do { report = try archive.run() } catch let e as QPDFError { throw e.code == .wrongPassword ? ToolError.locked : ToolError.damaged }
        try Task.checkCancellation()
        let name = standard == .archive ? "PDF-A" : standard == .print ? "PDF-X" : "PDF-UA"
        let url = job.output("\(file.name) \(name)", "pdf")
        try archive.write().write(to: url)
        job.report(ToolProgress(1, "Page \(count) of \(count)"))
        return ToolResult(files: [url], message: message(standard, count), notes: notes(report, standard) + (document.isEncrypted ? [EditSupport.unlockedNote] : []))
    }

    private func message(_ standard: ExportArchive.Standard, _ pages: Int) -> String {
        switch standard {
        case .archive: return "Rebuilt \(ExportWords.pages(pages)) to follow PDF/A-2b."
        case .print: return "Rebuilt \(ExportWords.pages(pages)) to follow PDF/X-4."
        case .accessible: return "Tagged \(ExportWords.pages(pages)) to follow PDF/UA-1."
        }
    }

    private func language(_ pdf: PDFDocument) -> String {
        var sample = ""
        for n in 0..<min(5, pdf.pageCount) where sample.count < 3000 { sample += String((pdf.page(at: n)?.string ?? "").prefix(3000)) + "\n" }
        return ExportLanguage.guess(sample)
    }

    private func notes(_ r: ExportArchive.Report, _ standard: ExportArchive.Standard) -> [String] {
        var out: [String] = []
        if !r.redrawn.isEmpty { out.append("\(ExportWords.list(r.redrawn)) used fonts that aren't in the file, so \(r.redrawn.count == 1 ? "it is" : "they are") now a picture with searchable text behind it.") }
        if r.flattened { out.append("Notes and form fields are now part of the page.") }
        if let letters = EditSupport.missingLetters(r.missingLetters) { out.append(letters) }
        if r.lostLinks { out.append("Links were removed, because PDF/X doesn't allow them.") }
        if r.removedScripts || r.removedActions { out.append("Scripts and automatic actions were removed.") }
        if r.removedAttachments { out.append("Attached files were removed.") }
        if r.removedMedia { out.append("Sound, video and 3D parts were removed.") }
        if r.removedHidden { out.append("Hidden notes were removed.") }
        if r.removedSignature { out.append("Signatures no longer count, because the file changed.") }
        if r.specialInks { out.append("The file uses special inks that it doesn't fully describe. A strict check may point that out.") }
        if let t = r.tagging {
            if t.alreadyTagged { out.append("The file already had tags. They were kept, and missing descriptions were filled in.") } else {
                out.append("Headings, lists and tables were found by how the pages look. Check the reading order if it matters.")
            }
            if t.pictures > 0 || t.alreadyTagged { out.append("Pictures without a description got a general one, such as \"Picture 1\". Only a person can describe what they show.") }
            if !t.pagesWithoutText.isEmpty { out.append("\(ExportWords.list(t.pagesWithoutText)) \(t.pagesWithoutText.count == 1 ? "has" : "have") no text for a screen reader. Make the PDF searchable first.") }
            if !t.unreadable.isEmpty { out.append("Some letters on \(ExportWords.list(t.unreadable, capital: false)) have no known meaning, so a screen reader may skip them.") }
            if !t.openFonts.isEmpty { out.append("Some fonts aren't in the file, which PDF/UA asks for: \(t.openFonts.sorted().prefix(4).joined(separator: ", ")).") }
            if !t.failed.isEmpty { out.append("\(ExportWords.list(t.failed)) couldn't be tagged and \(t.failed.count == 1 ? "stays as it was" : "stay as they were").") }
        }
        if standard == .print { out.append("Colors are described for general CMYK printing. If your print shop names a profile, ask them to convert the file.") }
        out.append("This is not a certified check. If someone requires proof, use a validator.")
        return out
    }

    /// The page as a picture, with its text behind it in a font that becomes part of the file.
    private static func redraw(_ page: PDFPage, text: LayoutPage) throws -> Data {
        let size = page.displaySize
        let jpeg = try ImageCodec.encode(PageImage.render(page, dpi: 200), as: .jpg, quality: 0.88)
        guard let provider = CGDataProvider(data: jpeg as CFData),
              let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw ToolError("Not enough memory", "Try a smaller PDF.") }
        let result = LayoutAnalyzer.analyze([text], options: .init(removeFurniture: false))
        let canvas = try PDFCanvas()
        canvas.page(size) { c in
            c.draw(image, in: CGRect(origin: .zero, size: size))
            c.setTextDrawingMode(.invisible)
            let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            for line in result.pages.first?.readingLines ?? [] {
                for (n, word) in line.words.enumerated() where word.angle == 0 && !word.text.contains("\u{FFFD}") && word.rect.width > 0 {
                    let spaced = n + 1 < line.words.count && line.words[n + 1].spaceBefore
                    let drawn = TextLine(word.text, font: TextLine.font(CGFloat(max(1, word.style.size))), color: black)
                    guard drawn.width > 0 else { continue }
                    c.saveGState()
                    // Every word is stretched to lie exactly over its picture.
                    c.translateBy(x: CGFloat(word.rect.x), y: size.height - CGFloat(word.baseline))
                    c.scaleBy(x: CGFloat(word.rect.width) / drawn.width, y: 1)
                    let whole = spaced ? TextLine(word.text + " ", font: TextLine.font(CGFloat(max(1, word.style.size))), color: black) : drawn
                    whole.draw(in: c, at: .zero)
                    c.restoreGState()
                }
            }
        }
        return canvas.finish()
    }
}
