import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

extension InkMap {
    /// Looks at a page at `dpi`. Returns the map and its pixels per point.
    static func of(_ page: PDFPage, dpi: CGFloat, contrast: Int = 40) throws -> (map: InkMap, scale: Double) {
        let image = try PageImage.render(page, dpi: dpi, gray: true)
        guard let c = PageImage.bitmap(width: image.width, height: image.height, gray: true) else { throw ToolError("Not enough memory", "Close other apps and try again.") }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = c.data else { throw ToolError("Not enough memory", "Close other apps and try again.") }
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * c.height)
        let map = InkMap(bytes, width: c.width, height: c.height, rowBytes: c.bytesPerRow, contrast: contrast)
        return (map, Double(c.width) / max(1, Double(page.displaySize.width)))
    }
}

/// Drops empty pages. Text and notes always count as content, even where they can't be seen.
struct RemoveBlankRunner: ToolRunner {
    static let tools: [ToolID] = ["remove-blank"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let sensitivity = job.options.string("sensitivity")
        var urls: [URL] = [], notes: [String] = [], removed = 0, untouched: [String] = [], empty: [String] = []
        try job.eachFile { file, progress in
            // A damaged file can list more pages than it admits to. Those have to stay, so the count comes from the source that is copied.
            let view = try PDFSource.document(file), source = try AssemblySource(file), count = source.pageCount
            var keep: [Int] = [], gone: [Int] = []
            for i in 0..<count {
                try Task.checkCancellation()
                let blank: Bool = try autoreleasepool {
                    guard let page = view.pageIfAny(at: i) else { return false }
                    return try Self.isBlank(page, sensitivity)
                }
                if blank { gone.append(i) } else { keep.append(i) }
                progress(Double(i + 1) / Double(count) * 0.8, "Page \(i + 1) of \(count)")
            }
            if gone.isEmpty { untouched.append(file.name); return }
            if keep.isEmpty { empty.append(file.name); return }
            let made = try PageOrderRunner.build(source, keep.map { PageSlot(source: $0) }, whole: true) { progress(0.8 + 0.2 * ($0.fraction ?? 0), $0.step) }
            urls.append(try job.save(made.data, "\(file.name) without blanks"))
            removed += gone.count
            let which = "\(gone.count == 1 ? "page" : "pages") \(PageSelection.format(gone))"
            notes.append(job.files.count == 1 ? "Removed \(which). Check that nothing is missing." : "\(file.name): removed \(which).")
            notes += made.notes
        }
        if urls.isEmpty {
            if !empty.isEmpty {
                throw ToolError(empty.count == 1 ? "Every page looks blank" : "Every page in these files looks blank", "Nothing would be left. If the pages have faint content, choose Only empty.")
            }
            throw ToolError("No blank pages found", sensitivity == "loose" ? "Every page has something on it." : "If a page has only specks on it, choose Nearly empty.")
        }
        if !untouched.isEmpty { notes.append("No blank pages in \(untouched.joined(separator: ", ")), so there's no new copy.") }
        if !empty.isEmpty { notes.append("Every page of \(empty.joined(separator: ", ")) looks blank, so it was skipped.") }
        return ToolResult(files: urls, message: "Removed \(removed == 1 ? "1 blank page" : "\(removed) blank pages").", notes: uniqueNotes(notes))
    }

    static func isBlank(_ page: PDFPage, _ sensitivity: String) throws -> Bool {
        let characters = (page.string ?? "").unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0.value != 0xFFFC }.count
        // Nearly empty lets a lone page number go.
        guard characters <= (sensitivity == "loose" ? 8 : 0) else { return false }
        guard !page.annotations.contains(where: { a in a.type != "Link" && a.type != "Popup" && a.shouldDisplay }) else { return false }
        // Only empty has to notice pale things too, such as pencil or light gray.
        let ink = try InkMap.of(page, dpi: 72, contrast: sensitivity == "strict" ? 14 : 40)
        return ink.map.isBlank(sensitivity, scale: ink.scale)
    }
}
