import CoreGraphics
import Foundation
import PDFKit
import ToolModel

/// All pages under each other in one tall picture.
struct LongImageRunner: ToolRunner {
    static let tools: [ToolID] = ["to-long-image"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError("Nothing to convert", "Pick a PDF first.") }
        let pdf = try PDFSource.document(file)
        let indices = try PDFSource.selection(job, count: pdf.pageCount)
        let format: ImageCodec.Format = job.options.string("format") == "png" ? .png : .jpg
        let sizes: [CGSize] = try indices.map { index in
            guard let size = pdf.page(at: index)?.displaySize, size.width > 0, size.height > 0 else { throw ToolError.damaged }
            return size
        }
        let plan = ExportStrip.plan(ratios: sizes.map { Double($0.height / $0.width) }, gap: max(0, job.options.int("gap")), widest: Int((sizes.map(\.width).max() ?? 595) * 150 / 72))
        var urls: [URL] = []
        var done = 0
        for (n, part) in plan.parts.enumerated() {
            try Task.checkCancellation()
            guard let c = PageImage.bitmap(width: plan.width, height: part.height) else { throw ToolError("Not enough memory", "Try fewer pages at a time.") }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: plan.width, height: part.height))
            c.interpolationQuality = .high
            for piece in part.pieces {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = pdf.page(at: indices[piece.item]) else { throw ToolError.damaged }
                    let rect = CGRect(x: 0, y: part.height - piece.top - piece.height, width: plan.width, height: piece.height)
                    c.saveGState()
                    c.clip(to: rect)
                    page.drawUpright(in: c, rect: rect)
                    c.restoreGState()
                }
                done += 1
                job.report(.page(min(done, indices.count), of: indices.count))
            }
            guard let image = c.makeImage() else { throw ToolError("Not enough memory", "Try fewer pages at a time.") }
            let url = job.output(plan.parts.count == 1 ? file.name : "\(file.name) part \(n + 1)", format.rawValue)
            try ImageCodec.encode(image, as: format, quality: 0.85, dpi: 150).write(to: url)
            urls.append(url)
        }
        var notes: [String] = []
        if urls.count > 1 { notes.append("One picture can't be long enough for all pages, so there are \(urls.count) parts.") }
        if plan.squeezed { notes.append("A very long page was made narrower to fit into a picture.") }
        let message = urls.count == 1 ? "Joined \(ExportWords.pages(indices.count)) into one picture, \(plan.width) by \(plan.parts.first?.height ?? 0) pixels." : "Joined \(ExportWords.pages(indices.count)) into \(urls.count) long pictures."
        return ToolResult(files: urls, message: message, notes: notes)
    }
}
