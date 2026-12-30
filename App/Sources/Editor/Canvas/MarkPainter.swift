import CoreText
import ImageIO
import PDFTools
import ToolModel
import UIKit

/// Text of a mark, laid out the same way on screen and in the finished file.
enum TextBox {
    static let lineHeight = 1.2

    static func font(_ size: Double, bold: Bool, name: String) -> CTFont { TextLine.font(CGFloat(size), bold: bold, name: name) }
    static func width(_ text: String, size: Double, bold: Bool, name: String) -> Double {
        Double(TextLine(text, font: font(size, bold: bold, name: name), color: CGColor(gray: 0, alpha: 1)).width)
    }
    /// Breaks text where it no longer fits. Words that are too long are broken inside.
    static func lines(_ text: String, size: Double, bold: Bool, name: String, width: Double) -> [String] {
        let f = font(size, bold: bold, name: name)
        var out: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            guard !paragraph.isEmpty else { out.append(""); continue }
            let string = paragraph as NSString
            let styled = NSAttributedString(string: paragraph, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f])
            let setter = CTTypesetterCreateWithAttributedString(styled)
            var at = 0
            while at < string.length {
                // Half a point of slack, so rounding never moves the last word down.
                let n = max(1, CTTypesetterSuggestLineBreak(setter, at, width + 0.5))
                var line = string.substring(with: NSRange(location: at, length: min(n, string.length - at)))
                while line.hasSuffix(" ") { line.removeLast() }
                out.append(line)
                at += n
            }
        }
        return out
    }
    /// The box for some text that starts at `origin`: as wide as it needs to be, up to `room`.
    static func rect(_ text: String, size: Double, bold: Bool, name: String, at origin: PageMark.Point, room: Double) -> PageMark.Rect {
        let natural = text.components(separatedBy: "\n").map { width($0, size: size, bold: bold, name: name) }.max() ?? 0
        let w = min(max(size, natural + 1), max(size, room))
        let count = lines(text.isEmpty ? " " : text, size: size, bold: bold, name: name, width: w).count
        return PageMark.Rect(x: origin.x, y: origin.y, width: w, height: Double(max(1, count)) * size * lineHeight)
    }
}

/// What the preview needs to know about something that is replaced: the paper behind it, and how the old line looked.
struct LineLook: Equatable, Sendable { var paper = "#FFFFFF"; var size = 12.0; var isBold = false }

/// Draws marks into a context whose origin is at the top left, in page points. Everything is drawn from shapes and letters, so it is sharp at any zoom.
@MainActor final class MarkPainter {
    /// Decoded pictures. Decoding again for every frame would make dragging stutter.
    private let pictures = NSCache<NSString, UIImage>()

    func picture(_ data: Data, for id: UUID) -> UIImage? {
        let key = "\(id.uuidString)-\(data.count)-\(data.hashValue)" as NSString
        if let hit = pictures.object(forKey: key) { return hit }
        guard let image = UIImage(data: data) else { return nil }
        let ready = image.preparingForDisplay() ?? image
        pictures.setObject(ready, forKey: key)
        return ready
    }

    func draw(_ m: PageMark, stamp: StampDesign?, look: LineLook?, in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        let r = m.rect
        if m.rotation != 0 {
            c.translateBy(x: CGFloat(r.midX), y: CGFloat(r.midY))
            c.rotate(by: CGFloat(m.rotation) * .pi / 180)
            c.translateBy(x: -CGFloat(r.midX), y: -CGFloat(r.midY))
        }
        c.setAlpha(CGFloat(m.opacity))
        let color = CGColor.hex(m.color)
        c.setFillColor(color); c.setStrokeColor(color)
        c.setLineCap(.round); c.setLineJoin(.round)
        if let stamp { StampArt.draw(stamp, in: r.cg, context: c); return }
        switch m.kind {
        case let .text(t, size, bold, font): text(t, size: size, bold: bold, font: font, rect: r, color: color, in: c)
        case let .image(data): image(data, id: m.id, in: r, c)
        case let .ink(strokes): for s in strokes { stroke(s, in: c) }
        case let .highlight(rects): for h in rects { c.fill(h.cg) }
        case let .underline(rects): for u in rects { bar(u, at: u.maxY - u.height * 0.06, c) }
        case let .strikethrough(rects): for s in rects { bar(s, at: s.y + s.height * 0.54, c) }
        case let .shape(shape, width, filled): self.shape(shape, r, width: width, filled: filled, c)
        case .note: note(r, c)
        case .check: tick(r, c)
        case .cross: cross(r, c)
        case .redact: c.setAlpha(1); c.setFillColor(gray: 0, alpha: 1); c.fill(r.cg)
        case let .replaceText(_, new):
            // The letters may stick out a little above and below the box PDFs report for a line.
            c.setAlpha(1); c.setFillColor(CGColor.hex(look?.paper ?? "#FFFFFF")); c.fill(r.cg.insetBy(dx: -1, dy: -CGFloat(r.height) * 0.08))
            replaced(new, r, look, color, c)
        case let .replaceImage(data):
            c.setAlpha(1); c.setFillColor(CGColor.hex(look?.paper ?? "#FFFFFF")); c.fill(r.cg)
            if let data { image(data, id: m.id, in: r, c) }
        case .crop: break
        }
    }

    private func text(_ t: String, size: Double, bold: Bool, font: String, rect: PageMark.Rect, color: CGColor, in c: CGContext) {
        let f = TextBox.font(size, bold: bold, name: font)
        for (i, line) in TextBox.lines(t, size: size, bold: bold, name: font, width: rect.width).enumerated() {
            let l = TextLine(line, font: f, color: color)
            upright(c, at: CGPoint(x: CGFloat(rect.x), y: CGFloat(rect.y + Double(i) * size * TextBox.lineHeight) + l.ascent)) { l.draw(in: c, at: .zero) }
        }
    }
    /// One line in the place of the old one.
    private func replaced(_ t: String, _ r: PageMark.Rect, _ look: LineLook?, _ color: CGColor, _ c: CGContext) {
        guard !t.isEmpty else { return }
        let l = TextLine(t, font: TextBox.font(look?.size ?? r.height / 1.15, bold: look?.isBold ?? false, name: "sans"), color: color)
        let middle = CGFloat(r.midY) + (l.ascent - l.descent) / 2
        upright(c, at: CGPoint(x: CGFloat(r.x), y: middle)) { l.draw(in: c, at: .zero) }
    }

    /// Core Text draws with y pointing up, so the context is flipped around the baseline.
    private func upright(_ c: CGContext, at p: CGPoint, _ body: () -> Void) {
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.scaleBy(x: 1, y: -1)
        body()
        c.restoreGState()
    }
    private func image(_ data: Data, id: UUID, in r: PageMark.Rect, _ c: CGContext) {
        guard let cg = picture(data, for: id)?.cgImage else { return }
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: CGFloat(r.x), y: CGFloat(r.maxY))
        c.scaleBy(x: 1, y: -1)
        c.draw(cg, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        c.restoreGState()
    }
    private func stroke(_ s: PageMark.Stroke, in c: CGContext) {
        guard let first = s.points.first else { return }
        c.setLineWidth(CGFloat(s.width))
        c.beginPath()
        c.move(to: first.cg)
        if s.points.count == 1 { c.addLine(to: first.cg) } else { for p in s.points.dropFirst() { c.addLine(to: p.cg) } }
        c.strokePath()
    }
    private func bar(_ r: PageMark.Rect, at y: Double, _ c: CGContext) {
        c.setLineCap(.butt)
        c.setLineWidth(CGFloat(max(0.8, r.height * 0.07)))
        c.beginPath()
        c.move(to: CGPoint(x: r.x, y: y)); c.addLine(to: CGPoint(x: r.maxX, y: y))
        c.strokePath()
    }
    private func shape(_ s: PageMark.Shape, _ r: PageMark.Rect, width: Double, filled: Bool, _ c: CGContext) {
        c.setLineWidth(CGFloat(width))
        let box = r.cg.insetBy(dx: min(CGFloat(width) / 2, CGFloat(r.width) / 2), dy: min(CGFloat(width) / 2, CGFloat(r.height) / 2))
        switch s {
        case .rectangle: if filled { c.fill(r.cg) } else { c.setLineJoin(.miter); c.stroke(box) }
        case .ellipse: if filled { c.fillEllipse(in: r.cg) } else { c.strokeEllipse(in: box) }
        case .line, .arrow:
            let y = CGFloat(r.midY), a = CGPoint(x: CGFloat(r.x), y: y), b = CGPoint(x: CGFloat(r.maxX), y: y)
            let head = min(CGFloat(6 + width * 3), CGFloat(r.width) * 0.6)
            c.beginPath(); c.move(to: a); c.addLine(to: s == .arrow ? CGPoint(x: b.x - head * 0.6, y: y) : b); c.strokePath()
            guard s == .arrow else { return }
            c.beginPath(); c.move(to: b); c.addLine(to: CGPoint(x: b.x - head, y: y - head * 0.45)); c.addLine(to: CGPoint(x: b.x - head, y: y + head * 0.45)); c.closePath(); c.fillPath()
        }
    }
    private func note(_ r: PageMark.Rect, _ c: CGContext) {
        let box = r.cg
        c.addPath(CGPath(roundedRect: box, cornerWidth: box.width * 0.18, cornerHeight: box.width * 0.18, transform: nil)); c.fillPath()
        c.setStrokeColor(gray: 0.1, alpha: 0.75); c.setLineWidth(box.width * 0.07)
        for f in [CGFloat(0.32), 0.5, 0.68] {
            c.beginPath(); c.move(to: CGPoint(x: box.minX + box.width * 0.24, y: box.minY + box.height * f)); c.addLine(to: CGPoint(x: box.minX + box.width * (f > 0.6 ? 0.56 : 0.76), y: box.minY + box.height * f)); c.strokePath()
        }
    }
    private func tick(_ r: PageMark.Rect, _ c: CGContext) {
        c.setLineWidth(CGFloat(min(r.width, r.height)) * 0.13)
        c.beginPath()
        c.move(to: CGPoint(x: r.x + r.width * 0.14, y: r.y + r.height * 0.54)); c.addLine(to: CGPoint(x: r.x + r.width * 0.4, y: r.y + r.height * 0.8)); c.addLine(to: CGPoint(x: r.x + r.width * 0.86, y: r.y + r.height * 0.2))
        c.strokePath()
    }
    private func cross(_ r: PageMark.Rect, _ c: CGContext) {
        c.setLineWidth(CGFloat(min(r.width, r.height)) * 0.13)
        let b = r.cg.insetBy(dx: CGFloat(r.width) * 0.18, dy: CGFloat(r.height) * 0.18)
        c.beginPath()
        c.move(to: CGPoint(x: b.minX, y: b.minY)); c.addLine(to: CGPoint(x: b.maxX, y: b.maxY)); c.move(to: CGPoint(x: b.maxX, y: b.minY)); c.addLine(to: CGPoint(x: b.minX, y: b.maxY))
        c.strokePath()
    }
}

/// The look of a rubber stamp: a double frame with bold capitals.
enum StampArt {
    private static func line(_ text: String, _ size: CGFloat, _ color: CGColor) -> TextLine { TextLine(text, font: TextLine.font(size, bold: true), color: color) }

    static func aspect(_ d: StampDesign) -> Double {
        let black = CGColor(gray: 0, alpha: 1)
        let text = Double(line(d.text, 100, black).width) / 100, detail = Double(line(d.detail ?? "", 100, black).width) / 100
        return d.aspect(textWidth: text, detailWidth: detail)
    }
    static func draw(_ d: StampDesign, in r: CGRect, context c: CGContext) {
        guard r.width > 0, r.height > 0 else { return }
        let color = CGColor.hex(d.color), unit = r.height / CGFloat(StampDesign.height(d.detail != nil))
        c.saveGState()
        c.setStrokeColor(color)
        let outer = unit * 0.11, inner = unit * 0.035
        c.setLineWidth(outer)
        c.addPath(rounded(r.insetBy(dx: outer / 2, dy: outer / 2), unit * 0.24)); c.strokePath()
        c.setLineWidth(inner)
        c.addPath(rounded(r.insetBy(dx: outer * 1.7, dy: outer * 1.7), unit * 0.14)); c.strokePath()
        let main = line(d.text, unit * CGFloat(StampDesign.textSize), color)
        // Capitals have no descenders, so they are centered by their own height.
        let capital = unit * 0.72
        let baseline = d.detail == nil ? r.midY + capital / 2 : r.minY + unit * 0.38 + capital
        write(main, center: r.midX, baseline: baseline, c)
        if let detail = d.detail { write(line(detail, unit * CGFloat(StampDesign.detailSize), color), center: r.midX, baseline: r.maxY - unit * 0.42, c) }
        c.restoreGState()
    }
    private static func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        let k = max(0, min(radius, min(r.width, r.height) / 2))
        return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)
    }
    private static func write(_ l: TextLine, center: CGFloat, baseline: CGFloat, _ c: CGContext) {
        c.saveGState()
        c.translateBy(x: center - l.width / 2, y: baseline)
        c.scaleBy(x: 1, y: -1)
        l.draw(in: c, at: .zero)
        c.restoreGState()
    }
    /// A sharp picture with a see-through background, for the finished file.
    @MainActor static func png(_ d: StampDesign, size: CGSize) -> Data? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        // About 430 dots per inch, which is still sharp when zoomed in or printed large.
        format.scale = min(6, 3000 / max(size.width, size.height))
        return UIGraphicsImageRenderer(size: size, format: format).pngData { draw(d, in: CGRect(origin: .zero, size: size), context: $0.cgContext) }
    }
}

extension PageMark.Rect { var cg: CGRect { CGRect(x: x, y: y, width: width, height: height) } }
extension PageMark.Point { var cg: CGPoint { CGPoint(x: x, y: y) } }

/// Makes picked pictures fit for a PDF: upright, not larger than useful, as PNG if they are see-through and JPEG if not.
enum PictureData {
    static func prepared(_ data: Data, longest: Int = 2400) -> (data: Data, size: CGSize)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let clear: Bool
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: clear = false; default: clear = true }
        guard let out = try? ImageCodec.encode(image, as: clear ? .png : .jpg, quality: 0.9) else { return nil }
        return (out, CGSize(width: image.width, height: image.height))
    }
}
