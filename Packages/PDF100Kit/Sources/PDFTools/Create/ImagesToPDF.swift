import CoreGraphics
import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// JPG, PNG, HEIC, WebP, TIFF, BMP and GIF pictures to PDF pages.
struct ImagesToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-jpg", "from-png", "from-heic", "from-webp", "from-tiff", "from-bmp", "from-gif"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let firstFile = job.files.first else { throw ToolError("Nothing to convert", "Pick a picture first.") }
        let size = job.options.string("size")
        let paper = Paper.size(size)
        let page: ImageLayout.Page = size == "a4" || size == "letter" ? .paper(width: Double(paper.width), height: Double(paper.height)) : .fit
        let margin = ImageLayout.margin(job.options.string("margin"))
        let combine = job.options.bool("combine")
        var making = Making(job)
        var builder = try PageBuilder()
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            if !combine { builder = try PageBuilder() }
            do {
                let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                let notes = try PictureReader.add(data, name: file.url.lastPathComponent, to: builder, page: page, margin: margin)
                notes.forEach { making.note($0) }
                if !combine { try making.save(builder.finish(title: file.name), name: file.name) }
            } catch { try making.fail(file.url.lastPathComponent, error) }
            job.report(ToolProgress(Double(n + 1) / Double(job.files.count), "Picture \(n + 1) of \(job.files.count)"))
        }
        if combine, builder.count > 0 {
            let name = job.files.count == 1 ? firstFile.name : "\(firstFile.name) and \(job.files.count - 1) more"
            try making.save(builder.finish(title: name), name: name)
        }
        return try making.result()
    }
}

/// SVG drawings to PDF pages of the same size. Lines and shapes stay sharp at any zoom.
struct DrawingsToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-svg"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let firstFile = job.files.first else { throw ToolError("Nothing to convert", "Pick a drawing first.") }
        let combine = job.options.bool("combine")
        var making = Making(job)
        let builder = try PageBuilder()
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            let name = file.url.lastPathComponent
            do {
                let data = try Data(contentsOf: file.url)
                let text = TextDecoding.string(data)
                guard let size = PageSource.drawingSize(text) else { throw ToolError.unreadable(name) }
                let printer = await WebPrinter()
                let pdf = try await printer.pdf(drawing: data, width: size.width, height: size.height)
                if PageSource.needsInternet(text) { making.note("\(name) shows pictures from the internet. They were left out, because files are converted offline.") }
                if combine { try builder.add(pdf: pdf) } else { try making.save(pdf, name: file.name, title: file.name) }
            } catch { try making.fail(name, error) }
            job.report(.page(n + 1, of: job.files.count))
        }
        if combine, builder.count > 0 {
            let name = job.files.count == 1 ? firstFile.name : "\(firstFile.name) and \(job.files.count - 1) more"
            try making.save(builder.finish(title: name), name: name)
        }
        return try making.result()
    }
}
