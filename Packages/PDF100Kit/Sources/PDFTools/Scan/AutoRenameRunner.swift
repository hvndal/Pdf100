import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tool 76: name files after what is in them.
struct AutoRenameRunner: ToolRunner {
    static let tools: [ToolID] = ["auto-rename"]
    init() {}
    private struct Named { var url: URL; var changed: Bool; var notes: [String] }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let pattern = job.options.string("pattern")
        let batch = try await Batch<Named>.run(job) { file, report in
            let document = try PDFSource.structure(file)
            let page = try await Self.firstPage(file, document)
            var notes: [String] = []
            let title = pattern == "date" ? nil : TitleGuess.stored(document.info("Title")) ?? TitleGuess.fromPage(page.lines, pageHeight: page.height)
            var day = pattern == "title" ? nil : Self.day(in: page.text)
            if day == nil, pattern != "title" {
                day = TitleGuess.day(pdfDate: document.info("CreationDate"))
                if day != nil { notes.append("No date is written in \(file.name), so the day it was made is used.") }
            }
            let name = TitleGuess.name(pattern: pattern, title: title, day: day)
            if name == nil { notes.append("Nothing in \(file.name) could be used as a name, so it keeps its own.") } else if pattern == "dateTitle" {
                if title == nil { notes.append("No title was found in \(file.name), so the name has only the date.") }
                if day == nil { notes.append("No date was found in \(file.name), so the name has only the title.") }
            }
            let url = job.output(name ?? file.name, "pdf")
            try FileManager.default.copyItem(at: file.url, to: url)
            report(1, 1)
            return Named(url: url, changed: name != nil && name != file.name, notes: notes)
        }
        let n = batch.done.filter(\.value.changed).count
        let rows = batch.done.map { ReportRow($0.file.name, $0.value.url.deletingPathExtension().lastPathComponent) }
        let message: String
        if n == 0 { message = "No better names were found." } else if n == 1, let only = batch.done.first(where: { $0.value.changed }) { message = "Named it \(only.value.url.deletingPathExtension().lastPathComponent)." } else { message = "Named \(n) files." }
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: batch.done.flatMap(\.value.notes) + batch.notes, report: [ReportSection(rows.count == 1 ? "New name" : "New names", rows)])
    }

    private static func firstPage(_ file: InputFile, _ structure: QPDFDocument) async throws -> (lines: [TitleGuess.Line], text: String, height: Double) {
        // A page doesn't keep its document alive, and is useless without it.
        let document = try PDFSource.document(file)
        defer { withExtendedLifetime(document) {} }
        guard let page = document.page(at: 0) else { return ([], "", 1) }
        return try await read(page, structure)
    }
    private static func read(_ page: PDFPage, _ structure: QPDFDocument) async throws -> (lines: [TitleGuess.Line], text: String, height: Double) {
        let g = page.uprightGeometry
        if PageText.isReadable(page, in: structure, index: 0), let all = page.selection(for: page.bounds(for: .cropBox)) {
            let lines: [TitleGuess.Line] = all.selectionsByLine().compactMap { s in
                let b = s.bounds(for: page)
                guard let text = s.string, b.height > 0 else { return nil }
                let r = g.fromTop([Double(b.minX), Double(b.minY), Double(b.maxX), Double(b.maxY)])
                return TitleGuess.Line(text: CJKRadicals.fold(text), height: r.height, top: r.top)
            }
            return (lines, CJKRadicals.fold(page.string ?? ""), g.displayHeight)
        }
        let image = try autoreleasepool { try PageImage.render(page, dpi: 200) }
        let found = try await OCR.recognize(image, language: "auto")
        let lines = found.map { l -> TitleGuess.Line in
            let b = l.quad.box
            return TitleGuess.Line(text: l.text, height: Double(b.height) * g.displayHeight, top: (1 - Double(b.maxY)) * g.displayHeight)
        }
        return (lines, found.map(\.text).joined(separator: "\n"), g.displayHeight)
    }

    /// The first full date in a text, as year, month and day.
    static func day(in text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let part = String(text.prefix(6000))
        let calendar = Calendar(identifier: .gregorian)
        for match in detector.matches(in: part, options: [], range: NSRange(part.startIndex..., in: part)) {
            guard let date = match.date, let range = Range(match.range, in: part) else { continue }
            // "Monday" or "10:30" also count as dates for the detector, but they depend on today. A usable one names the year.
            let words = part[range].split { !$0.isNumber }
            let hasYear = words.contains { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
                || part[range].range(of: "\\d{1,2}[./-]\\d{1,2}[./-]\\d{2}", options: .regularExpression) != nil
            var zoned = calendar
            if let zone = match.timeZone { zoned.timeZone = zone }
            let d = zoned.dateComponents([.year, .month, .day], from: date)
            guard hasYear, let y = d.year, let m = d.month, let day = d.day, (1950...2100).contains(y) else { continue }
            return String(format: "%04d-%02d-%02d", y, m, day)
        }
        return nil
    }
}
