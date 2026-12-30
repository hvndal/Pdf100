import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Finds the content of each page and crops to it.
struct TrimRunner: ToolRunner {
    static let tools: [ToolID] = ["trim-margins"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let padding = min(72, max(0, job.options.double("padding", 12))), uniform = job.options.bool("uniform")
        var urls: [URL] = [], total = 0, blank = 0, notes: [String] = [], tight: [String] = []
        try job.eachFile { file, progress in
            let view = try PDFSource.document(file), source = try AssemblySource(file), doc = source.doc, count = min(view.pageCount, source.pageCount)
            var found: [TrimPlan.Edges?] = [], sizes: [(width: Double, height: Double)] = []
            for i in 0..<count {
                try Task.checkCancellation()
                let g = doc.geometry(ofPage: i)
                sizes.append((g.displayWidth, g.displayHeight))
                let edges: TrimPlan.Edges? = try autoreleasepool {
                    guard let page = view.page(at: i) else { return nil }
                    // Pale gray counts too. Cutting something off is worse than leaving a little white.
                    let ink = try InkMap.of(page, dpi: 100, contrast: 14)
                    return ink.map.bounds(scale: ink.scale).map { b in
                        TrimPlan.Edges(left: Double(b.left) / ink.scale, top: Double(b.top) / ink.scale, right: Double(b.right) / ink.scale, bottom: Double(b.bottom) / ink.scale)
                    }
                }
                found.append(edges)
                progress(Double(i + 1) / Double(count) * 0.9, "Page \(i + 1) of \(count)")
            }
            let plan = TrimPlan.boxes(found, sizes, padding: padding, uniform: uniform)
            var changed = 0
            for i in 0..<count {
                guard let b = plan[i] else { if found[i] == nil { blank += 1 }; continue }
                CropRunner.setCrop(doc.page(i), doc.geometry(ofPage: i).pageRect(left: b.left, top: b.top, width: b.right - b.left, height: b.bottom - b.top))
                changed += 1
            }
            if changed == 0 { tight.append(file.name); return }
            total += changed
            if source.isSigned { notes.append(AssemblySource.signedNote) }
            urls.append(try job.save(doc.write(), "\(file.name) trimmed"))
        }
        guard !urls.isEmpty else { throw ToolError("There are no margins to trim", padding > 0 ? "The content already reaches the edges. Try keeping less space." : "The content already reaches the edges.") }
        if blank > 0 { notes.append(blank == 1 ? "1 empty page kept its size." : "\(blank) empty pages kept their size.") }
        if !tight.isEmpty { notes.append("There was nothing to trim in \(tight.joined(separator: ", ")), so there's no new copy.") }
        return ToolResult(files: urls, message: "Trimmed \(PageWords.pages(total)).", notes: uniqueNotes(notes))
    }
}
