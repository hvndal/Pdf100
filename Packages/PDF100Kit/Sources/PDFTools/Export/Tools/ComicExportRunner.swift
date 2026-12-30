import CoreGraphics
import Foundation
import PDFKit
import ToolModel

/// Pages as a comic book file.
struct ComicExportRunner: ToolRunner {
    static let tools: [ToolID] = ["to-cbz"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var batch = ExportBatch(job)
        var count = 0
        let dpi = CGFloat(Double(job.options.string("dpi")) ?? 150)
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            batch.start(n)
            do {
                let pdf = try PDFSource.document(file)
                let total = pdf.pageCount, digits = max(3, String(pdf.pageCount).count)
                let url = job.output(file.name, "cbz")
                let zip = try ExportZip(url)
                for index in 0..<total {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let page = pdf.page(at: index) else { throw ToolError.damaged }
                        let data = try ImageCodec.encode(PageImage.render(page, dpi: dpi), as: .jpg, quality: 0.85, dpi: Double(dpi))
                        try zip.add(String(format: "%0\(digits)d.jpg", index + 1), data)
                    }
                    batch.report(index + 1, of: total)
                }
                let title = ExportMetadata.escape(file.name)
                let info = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<ComicInfo xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\">\n  <Title>\(title)</Title>\n  <PageCount>\(total)</PageCount>\n</ComicInfo>\n"
                try zip.add("ComicInfo.xml", Data(info.utf8))
                try zip.finish()
                batch.add(url)
                count += total
            } catch { try batch.fail(file, error) }
        }
        return try batch.result(batch.urls.count == 1 ? "Made a comic with \(ExportWords.pages(count))." : "Made \(batch.urls.count) comics with \(ExportWords.pages(count)) in total.")
    }
}
