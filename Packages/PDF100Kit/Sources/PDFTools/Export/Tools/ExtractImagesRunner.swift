import CoreGraphics
import Foundation
import QPDFKit
import ToolModel

/// Saves the pictures inside a PDF, as the original files where possible.
struct ExtractImagesRunner: ToolRunner {
    static let tools: [ToolID] = ["extract-images"]
    /// Icons, bullets and lines are smaller than this on one side.
    private static let small = 50

    func run(_ job: ToolJob) async throws -> ToolResult {
        var batch = ExportBatch(job)
        var count = 0, skipped = 0, zipped = 0
        let zips = job.options.bool("zip")
        let zipURL = job.output(job.files.count == 1 ? "\(job.files[0].name) images" : "Images", "zip")
        let zip: ExportZip? = try zips ? ExportZip(zipURL) : nil
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            batch.start(n)
            do {
                let source = try ExportSource(file)
                let total = source.document.pageCount
                let reader = ExportReader(source.document, options: .init(keepStreams: true))
                var seen: Set<Int> = []
                var broken: [Int] = []
                var number = 0, left = 0, at = 0
                do {
                    for index in 0..<total {
                        try Task.checkCancellation()
                        at = index + 1
                        try autoreleasepool {
                            let page = try reader.read(index)
                            for picture in page.pictures {
                                try Task.checkCancellation()
                                // The same picture on many pages, such as a logo, is saved once.
                                if let id = picture.object?.objectID, id != 0, !seen.insert(id).inserted { continue }
                                let size = ExportImages.size(picture)
                                if job.options.bool("skipSmall"), min(size.width, size.height) < Self.small { left += 1; continue }
                                guard let made = try pictureFile(picture, page, source.document) else { broken.append(index); continue }
                                number += 1
                                let name = "\(file.name) image \(number)"
                                if let zip { try zip.add("\(job.files.count > 1 ? "\(n + 1) " : "")\(name).\(made.ext)", made.data); zipped += 1 } else {
                                    let url = job.output(name, made.ext)
                                    try made.data.write(to: url)
                                    batch.add(url)
                                }
                            }
                        }
                        batch.report(index + 1, of: total)
                    }
                } catch {
                    // The pictures of the pages before are saved already, so they count.
                    guard number > 0, !(error is CancellationError), !Task.isCancelled, (error as NSError).domain != NSCocoaErrorDomain else { throw error }
                    batch.note("Page \(at) couldn't be read, so pictures from there on may be missing.", file)
                }
                if !broken.isEmpty { batch.note("Some pictures on \(ExportWords.list(Array(Set(broken)), capital: false)) are damaged and were left out.", file) }
                if number == 0 {
                    throw left > 0 ? ToolError("Only tiny pictures found", "Turn off \"Skip icons and tiny images\" to save them.")
                        : ToolError("No pictures found", "Drawings made of lines and shapes aren't pictures. To save those, export the pages as images.")
                }
                count += number
                skipped += left
            } catch { try batch.fail(file, error) }
        }
        if let zip {
            try zip.finish()
            if zipped > 0 { batch.add(zipURL) } else { try? FileManager.default.removeItem(at: zipURL) }
        }
        let extra = skipped > 0 ? " Skipped \(skipped == 1 ? "1 tiny one" : "\(skipped) tiny ones")." : ""
        return try batch.result("Found \(count == 1 ? "1 picture" : "\(count) pictures").\(extra)")
    }

    private func pictureFile(_ picture: ExportPicture, _ page: ExportPage, _ document: QPDFDocument) throws -> (data: Data, ext: String)? {
        if let object = picture.object, let original = ExportImages.original(object) { return (original.data, original.ext) }
        guard let sheet = try ExportImages.sheet(picture, page: page, in: document) else { return nil }
        guard let image = try ExportDrawing.picture(sheet.data, unit: sheet.unit, clear: ExportImages.isClear(picture)) else { return nil }
        return (try ImageCodec.encode(image, as: .png), "png")
    }
}
