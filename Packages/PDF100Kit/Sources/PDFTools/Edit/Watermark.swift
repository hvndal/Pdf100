import CoreGraphics
import CoreText
import Foundation
import QPDFKit
import ToolModel

/// Tools 84 and 85: words or a logo across the pages.
struct WatermarkRunner: ToolRunner {
    static let tools: [ToolID] = ["watermark-text", "watermark-image"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let o = job.options
        let alpha = CGFloat(min(100, max(1, o.double("opacity", 25))) / 100)
        let draw: (CGContext, CGSize) -> Void
        if job.tool == "watermark-text" {
            let text = o.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw ToolError("There's no text yet", "Type the words you want on each page.") }
            let mark = TextWatermark(lines: text.components(separatedBy: .newlines), size: CGFloat(max(4, o.double("size", 60))), color: CGColor.hex(o.string("color")), style: o.string("style"))
            draw = { c, size in c.setAlpha(alpha); mark.draw(in: c, page: size) }
        } else {
            guard let url = o.file("image") else { throw ToolError("No picture is chosen", "Pick your logo first.") }
            guard let data = try? Data(contentsOf: url), let image = EditSupport.picture(data) else { throw ToolError.unreadable(url.lastPathComponent) }
            let share = CGFloat(min(100, max(1, o.double("scale", 40))) / 100), place = o.string("place")
            let ratio = CGSize(width: image.width, height: image.height)
            draw = { c, size in
                c.setAlpha(alpha)
                c.interpolationQuality = .high
                for r in PicturePlaces.rects(place, page: size, picture: ratio, share: share) { c.draw(image, in: r) }
            }
        }
        var urls: [URL] = [], notes: [String] = [], total = 0
        try job.eachFile { file, send in
            let doc = try PDFSource.structure(file)
            guard doc.pageCount > 0 else { throw ToolError.damaged }
            notes += EditSupport.notes(doc)
            let pages = try PDFSource.selection(job, count: doc.pageCount)
            try Overlay.apply(to: doc, pages: pages, report: { send(Double($0) / Double(pages.count), "Page \($0) of \(pages.count)") }) { c, size, _ in draw(c, size) }
            total += pages.count
            urls.append(try job.save(doc.write(), "\(file.name) \(job.tool == "watermark-text" ? "watermarked" : "with logo")"))
        }
        let what = job.tool == "watermark-text" ? "Watermark" : "Logo"
        return ToolResult(files: urls, message: "\(what) added to \(EditSupport.count(total, "page", "pages")).", notes: uniqueNotes(notes))
    }
}

struct TextWatermark {
    let lines: [String], size: CGFloat, color: CGColor, style: String

    /// Draws around the middle of a page, smaller than asked if the words wouldn't fit.
    func draw(in c: CGContext, page: CGSize) {
        let wanted = layout(size)
        guard wanted.width > 0 else { return }
        if style == "tiled" { tile(in: c, page: page); return }
        let angle = style == "straight" ? 0 : atan2(page.height, page.width)
        let across = wanted.width * cos(angle) + wanted.height * sin(angle), up = wanted.width * sin(angle) + wanted.height * cos(angle)
        let fit = min(1, page.width * 0.92 / across, page.height * 0.92 / up)
        let text = fit < 1 ? layout(size * fit) : wanted
        c.saveGState()
        c.translateBy(x: page.width / 2, y: page.height / 2)
        c.rotate(by: angle)
        paint(text, in: c)
        c.restoreGState()
    }
    private struct Layout { let lines: [TextLine]; let width, height, step: CGFloat }
    private func layout(_ size: CGFloat) -> Layout {
        let font = TextLine.font(size, bold: true)
        let made = lines.map { TextLine($0, font: font, color: color) }
        return Layout(lines: made, width: made.map(\.width).max() ?? 0, height: size * 1.2 * CGFloat(made.count), step: size * 1.2)
    }
    /// Centered on the origin.
    private func paint(_ t: Layout, in c: CGContext) {
        var y = t.height / 2 - t.step / 2
        for l in t.lines {
            l.draw(in: c, at: CGPoint(x: -l.width / 2, y: y - (l.ascent - l.descent) / 2))
            y -= t.step
        }
    }
    private func tile(in c: CGContext, page: CGSize) {
        let angle = CGFloat.pi / 6, reach = hypot(page.width, page.height) / 2
        var t = layout(size)
        // One copy always fits across the page.
        let fit = min(1, page.width * 0.9 / (t.width * cos(angle) + t.height * sin(angle)))
        if fit < 1 { t = layout(size * fit) }
        let dx = t.width + t.step * 1.5, dy = t.height + t.step * 1.5
        let columns = Int((reach / dx).rounded(.up)) + 1, rows = Int((reach / dy).rounded(.up))
        c.saveGState()
        c.translateBy(x: page.width / 2, y: page.height / 2)
        c.rotate(by: angle)
        let away = hypot(t.width, t.height) / 2
        for row in -rows...rows {
            for column in -columns...columns {
                let x = CGFloat(column) * dx + (row % 2 == 0 ? 0 : dx / 2), y = CGFloat(row) * dy
                // Copies that miss the page would only make the file bigger.
                let px = x * cos(angle) - y * sin(angle), py = x * sin(angle) + y * cos(angle)
                guard abs(px) < page.width / 2 + away, abs(py) < page.height / 2 + away else { continue }
                c.saveGState()
                c.translateBy(x: x, y: y)
                paint(t, in: c)
                c.restoreGState()
            }
        }
        c.restoreGState()
    }
}

enum PicturePlaces {
    /// - Parameters:
    ///   - picture: Only its shape matters.
    ///   - share: How much of the page's width or height the picture may take.
    static func rects(_ place: String, page: CGSize, picture: CGSize, share: CGFloat) -> [CGRect] {
        guard picture.width > 0, picture.height > 0 else { return [] }
        let margin = min(page.width, page.height) * 0.04, corner = place != "center" && place != "tiled"
        let room = CGSize(width: page.width - (corner ? 2 * margin : 0), height: page.height - (corner ? 2 * margin : 0))
        let k = min(page.width * share / picture.width, page.height * share / picture.height, room.width / picture.width, room.height / picture.height)
        let w = picture.width * k, h = picture.height * k
        switch place {
        case "topLeft": return [CGRect(x: margin, y: page.height - margin - h, width: w, height: h)]
        case "topRight": return [CGRect(x: page.width - margin - w, y: page.height - margin - h, width: w, height: h)]
        case "bottomLeft": return [CGRect(x: margin, y: margin, width: w, height: h)]
        case "bottomRight": return [CGRect(x: page.width - margin - w, y: margin, width: w, height: h)]
        case "tiled":
            let gap = min(w, h) * 0.4, columns = max(1, Int((page.width + gap) / (w + gap))), rows = max(1, Int((page.height + gap) / (h + gap)))
            // Spread evenly, so no copy is cut off at the edge.
            let sx = (page.width - CGFloat(columns) * w) / CGFloat(columns + 1), sy = (page.height - CGFloat(rows) * h) / CGFloat(rows + 1)
            var out: [CGRect] = []
            for r in 0..<rows { for c in 0..<columns { out.append(CGRect(x: sx + CGFloat(c) * (w + sx), y: sy + CGFloat(r) * (h + sy), width: w, height: h)) } }
            return out
        default: return [CGRect(x: (page.width - w) / 2, y: (page.height - h) / 2, width: w, height: h)]
        }
    }
}
