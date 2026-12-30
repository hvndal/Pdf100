import CoreGraphics
import Foundation
import ImageIO
import QPDFKit
import ToolModel

/// Pages photographed with the camera, already cropped and straightened, to one PDF.
struct CameraToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-camera"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard !job.files.isEmpty else { throw ToolError("Nothing to save", "Scan at least one page first.") }
        let look = job.options.string("look"), searchable = job.options.bool("searchable")
        var making = Making(job)
        let builder = try PageBuilder()
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            do { try autoreleasepool { try add(file.url, look: look, to: builder) } } catch { try making.fail("Page \(n + 1)", error) }
            let share = Double(n + 1) / Double(job.files.count)
            job.report(ToolProgress(searchable ? share * 0.4 : share, "Page \(n + 1) of \(job.files.count)"))
        }
        guard builder.count > 0 else { return try making.result() }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let name = "Scan " + day.string(from: Date())
        var document = try builder.finish(title: name)
        if searchable {
            // The text reader needs the pages as a file.
            let work = job.directory.appendingPathComponent("work-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: work) }
            try document.write(to: work)
            let total = document.pageCount
            do {
                let found = try await OCR.makeSearchable(document, pages: Array(0..<total), file: InputFile(url: work, name: name), language: "auto") { done in
                    job.report(ToolProgress(0.4 + 0.6 * Double(done) / Double(total), "Reading page \(done) of \(total)"))
                }
                if found == 0 { making.note("No text was found, so there is nothing to search for in this scan.") }
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                // A half finished text layer is worse than none.
                document = try QPDFDocument(url: work)
                making.note("The text couldn't be read, so this scan can't be searched. You can try again with Make searchable.")
            }
        }
        try making.save(document, name: name)
        return try making.result()
    }

    private func add(_ url: URL, look: String, to builder: PageBuilder) throws {
        let data = try Data(contentsOf: url)
        guard look != "color" else {
            _ = try PictureReader.add(data, name: url.lastPathComponent, to: builder, page: .fit, margin: 0)
            return
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = PictureReader.thumbnail(source, 0, 6000),
              let context = PageImage.bitmap(width: image.width, height: image.height, gray: true) else { throw ToolError.unreadable(url.lastPathComponent) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let layout = ImageLayout(pixelWidth: image.width, pixelHeight: image.height, dpi: nil, page: .fit, margin: 0)
        if look == "mono", let pixels = context.data {
            let bits = ScanThreshold.blackAndWhite(UnsafePointer(pixels.assumingMemoryBound(to: UInt8.self)), width: image.width, height: image.height, stride: context.bytesPerRow)
            try builder.add(bits: bits, width: image.width, height: image.height, layout: layout)
            return
        }
        guard let gray = context.makeImage() else { throw ToolError.unreadable(url.lastPathComponent) }
        let jpeg = try ImageCodec.encode(gray, as: .jpg, quality: 0.8)
        guard let info = JPEGInfo(jpeg), info.canEmbed else { throw ToolError.unreadable(url.lastPathComponent) }
        try builder.add(jpeg: jpeg, info, layout: layout)
    }
}
