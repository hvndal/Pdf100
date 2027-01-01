import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import ToolModel
import UniformTypeIdentifiers

/// Pages as PNG, JPG, WebP, HEIC, TIFF, BMP and GIF pictures.
struct ImageExportRunner: ToolRunner {
    static let tools: [ToolID] = ["to-png", "to-jpg", "to-webp", "to-heic", "to-tiff", "to-bmp-gif"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError("Nothing to convert", "Pick a PDF first.") }
        let pdf = try PDFSource.document(file)
        let indices = try PDFSource.selection(job, count: pdf.pageCount)
        let kind = job.options.string("format")
        let format: ImageCodec.Format
        switch job.tool {
        case "to-png": format = .png
        case "to-webp": format = .webp
        case "to-heic": format = .heic
        case "to-tiff": format = .tiff
        case "to-bmp-gif": format = kind == "bmp" ? .bmp : .gif
        default: format = .jpg
        }
        let dpi = CGFloat(Double(job.options.string("dpi")) ?? (format == .tiff ? 300 : 150))
        let joined = (format == .tiff && job.options.bool("multipage")) || (format == .gif && kind == "animated")
        let clear = format == .png && job.options.bool("transparent")
        let quality = ImageCodec.factor(job.options.string("quality"))
        // A ZIP around a single file only gets in the way when everything is in one file already.
        let zips = !joined && job.options.bool("zip")

        let work = job.directory.appendingPathComponent("work-" + UUID().uuidString)
        if joined { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true) }
        defer { if joined { try? FileManager.default.removeItem(at: work) } }

        var urls: [URL] = [], parts: [URL] = [], reduced: [Int] = []
        let zipURL = job.output("\(file.name) images", "zip")
        let zip: ExportZip? = try zips ? ExportZip(zipURL) : nil
        let digits = String(pdf.pageCount).count
        for (n, index) in indices.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = pdf.page(at: index) else { throw ToolError.damaged }
                var sharp = dpi
                if format == .webp {
                    // WebP pictures can't be longer than 16383 pixels.
                    let longest = max(page.displaySize.width, page.displaySize.height)
                    sharp = min(sharp, 16_380 * 72 / max(1, longest))
                }
                if sharp < dpi || ExportDrawing.isReduced(page, dpi: sharp) { reduced.append(index) }
                let image = try PageImage.render(page, dpi: sharp, transparent: clear)
                let data = try ImageCodec.encode(image, as: format, quality: quality, dpi: Double(sharp))
                if joined {
                    let part = work.appendingPathComponent("\(n).\(format.rawValue)")
                    try data.write(to: part)
                    parts.append(part)
                } else {
                    let name = pdf.pageCount == 1 ? file.name : "\(file.name) page \(String(format: "%0\(digits)d", index + 1))"
                    if let zip { try zip.add("\(name).\(format.rawValue)", data) } else {
                        let url = job.output(name, format.rawValue)
                        try data.write(to: url)
                        urls.append(url)
                    }
                }
            }
            job.report(.page(n + 1, of: indices.count))
        }
        if let zip { try zip.finish(); urls = [zipURL] }
        if joined {
            let url = job.output(file.name, format.rawValue)
            try join(parts, to: url, format: format, seconds: format == .gif ? job.options.double("seconds", 1) : nil)
            urls = [url]
        }
        var notes: [String] = []
        if !reduced.isEmpty { notes.append("\(ExportWords.list(reduced)) \(reduced.count == 1 ? "is" : "are") too large for this sharpness, so \(reduced.count == 1 ? "it" : "they") came out a little less sharp.") }
        if format == .gif { notes.append("GIF only has 256 colors, so photos can look grainy.") }
        let name = format == .gif || format == .bmp || format == .jpg || format == .png || format == .heic || format == .tiff ? format.rawValue.uppercased() : "WebP"
        // Nothing is saved yet when this shows. That happens when the person picks a place for the files.
        let message = joined ? "Put \(ExportWords.pages(indices.count)) into one \(name) file." : "Made \(indices.count) \(name) \(indices.count == 1 ? "picture" : "pictures")."
        return ToolResult(files: urls, message: message, notes: notes)
    }

    /// Puts finished single pictures into one file. They are read from storage one at a time.
    private func join(_ parts: [URL], to url: URL, format: ImageCodec.Format, seconds: Double?) throws {
        let failed = ToolError("The image couldn't be saved", "Try a lower sharpness, or fewer pages.")
        let type: UTType = format == .gif ? .gif : .tiff
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, parts.count, nil) else { throw failed }
        var properties: [CFString: Any] = [:]
        if let seconds {
            CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            properties[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFDelayTime: seconds, kCGImagePropertyGIFUnclampedDelayTime: seconds]
        } else {
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5]
        }
        let light = [kCGImageSourceShouldCache: false] as CFDictionary
        for part in parts {
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(part as CFURL, light), CGImageSourceGetCount(source) > 0 else { throw failed }
            CGImageDestinationAddImageFromSource(out, source, 0, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(out) else { throw failed }
    }
}
