import CoreGraphics
import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// Saved mails to PDF, with their attachments stored inside.
struct MailToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-email"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let paper = DocumentsToPDF.paper(job), keeps = job.options.bool("attachments")
        var making = Making(job)
        var stored = 0
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            let name = file.url.lastPathComponent
            do {
                let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                let message = try EmailReader.read(data, name: name)
                // The page starts with who wrote to whom, when and about what.
                let page = message.body
                let document = try QPDFDocument(data: try await WebPrinter().pdf(page, paper: paper))
                document.setInfo("Title", message.subject.isEmpty ? file.name : message.subject)
                document.setInfo("Creator", "PDF 100")
                if keeps, !message.attachments.isEmpty {
                    try EmbeddedFiles.add(message.attachments, to: document)
                    stored += message.attachments.count
                }
                try making.save(document, name: file.name)
                if PageSource.needsInternet(page.html) { making.note("Pictures from the internet were left out. Loading them would tell the sender that you opened the mail.") }
                if PageSource.hasLinks(page.html) { making.note("Links show as text and can't be tapped in the PDF.") }
            } catch { try making.fail(name, error) }
            job.report(ToolProgress(Double(n + 1) / Double(job.files.count), "Mail \(n + 1) of \(job.files.count)"))
        }
        return try making.result(extra: stored == 0 ? "" : stored == 1 ? "The attachment is stored inside." : "\(stored) attachments are stored inside.")
    }
}
