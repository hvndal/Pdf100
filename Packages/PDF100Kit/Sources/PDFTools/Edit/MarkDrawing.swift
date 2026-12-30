import CoreGraphics
import CoreText
import Foundation
import QPDFKit
import ToolModel

/// Draws marks as page content, exactly where and how the editor shows them.
enum MarkDrawing {
    static let lineHeight = 1.2

    /// `context` has its origin at the bottom left of the upright page, `height` points tall.
    static func draw(_ mark: PageMark, in c: CGContext, height: CGFloat) throws {
        c.saveGState()
        defer { c.restoreGState() }
        // Marks measure from the top left.
        c.translateBy(x: 0, y: height)
        c.scaleBy(x: 1, y: -1)
        let r = mark.rect.cgRect
        if mark.rotation != 0 {
            c.translateBy(x: r.midX, y: r.midY)
            c.rotate(by: CGFloat(mark.rotation) * .pi / 180)
            c.translateBy(x: -r.midX, y: -r.midY)
        }
        c.setAlpha(CGFloat(min(1, max(0, mark.opacity))))
        let color = CGColor.hex(mark.color)
        c.setFillColor(color)
        c.setStrokeColor(color)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch mark.kind {
        case let .text(text, size, bold, font):
            let f = TextLine.font(CGFloat(size), bold: bold, name: font)
            for (i, line) in wrap(text, font: f, width: r.width).enumerated() where !line.isEmpty {
                let l = TextLine(line, font: f, color: color)
                let top = r.minY + CGFloat(Double(i) * size * lineHeight)
                upright(c, at: CGPoint(x: r.minX, y: top + l.ascent)) { l.draw(in: c, at: .zero) }
            }
        case let .image(data):
            guard let image = EditSupport.picture(data) else { throw ToolError("A picture couldn't be read", "Remove it and add it again.") }
            self.image(image, in: r, c)
        case let .ink(strokes):
            for s in strokes { ink(s, c) }
        case let .highlight(rects):
            c.setBlendMode(.multiply)
            for h in rects { c.fill(h.cgRect) }
        case let .underline(rects):
            for u in rects { bar(u, at: 0.94, c) }
        case let .strikethrough(rects):
            for s in rects { bar(s, at: 0.54, c) }
        case let .shape(shape, width, filled):
            self.shape(shape, r, width: CGFloat(width), filled: filled, c)
        case .check:
            c.setLineWidth(min(r.width, r.height) * 0.13)
            c.beginPath()
            c.move(to: CGPoint(x: r.minX + r.width * 0.14, y: r.minY + r.height * 0.54))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.4, y: r.minY + r.height * 0.8))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.86, y: r.minY + r.height * 0.2))
            c.strokePath()
        case .cross:
            c.setLineWidth(min(r.width, r.height) * 0.13)
            let b = r.insetBy(dx: r.width * 0.18, dy: r.height * 0.18)
            c.beginPath()
            c.move(to: CGPoint(x: b.minX, y: b.minY)); c.addLine(to: CGPoint(x: b.maxX, y: b.maxY))
            c.move(to: CGPoint(x: b.maxX, y: b.minY)); c.addLine(to: CGPoint(x: b.minX, y: b.maxY))
            c.strokePath()
        case .note, .redact, .replaceText, .replaceImage, .crop:
            break
        }
    }

    /// Core Text draws with y pointing up, so the context is flipped around the baseline.
    private static func upright(_ c: CGContext, at p: CGPoint, _ body: () -> Void) {
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.scaleBy(x: 1, y: -1)
        body()
        c.restoreGState()
    }
    static func image(_ image: CGImage, in r: CGRect, _ c: CGContext) {
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: r.minX, y: r.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        c.restoreGState()
    }
    private static func ink(_ s: PageMark.Stroke, _ c: CGContext) {
        guard let first = s.points.first else { return }
        let outline = InkPath.outline(s.points.map { ContentPoint($0.x, $0.y) }, width: s.width)
        guard s.points.count > 1, outline.count > 2 else {
            c.fillEllipse(in: CGRect(x: first.x - s.width / 2, y: first.y - s.width / 2, width: s.width, height: s.width))
            return
        }
        c.beginPath()
        c.move(to: CGPoint(x: outline[0].x, y: outline[0].y))
        for p in outline.dropFirst() { c.addLine(to: CGPoint(x: p.x, y: p.y)) }
        c.closePath()
        c.fillPath()
    }
    private static func bar(_ r: PageMark.Rect, at part: Double, _ c: CGContext) {
        let thick = max(0.8, r.height * 0.07)
        c.fill(CGRect(x: r.x, y: r.y + r.height * part - thick / 2, width: r.width, height: thick))
    }
    private static func shape(_ s: PageMark.Shape, _ r: CGRect, width: CGFloat, filled: Bool, _ c: CGContext) {
        c.setLineWidth(width)
        let box = r.insetBy(dx: min(width, r.width) / 2, dy: min(width, r.height) / 2)
        switch s {
        case .rectangle:
            if filled { c.fill(r) } else { c.setLineJoin(.miter); c.stroke(box) }
        case .ellipse:
            if filled { c.fillEllipse(in: r) } else { c.strokeEllipse(in: box) }
        case .line, .arrow:
            let head = min(6 + width * 3, r.width * 0.6)
            let end = s == .arrow ? r.maxX - head * 0.6 : r.maxX
            c.beginPath()
            c.move(to: CGPoint(x: r.minX, y: r.midY))
            c.addLine(to: CGPoint(x: end, y: r.midY))
            c.strokePath()
            guard s == .arrow else { return }
            c.beginPath()
            c.move(to: CGPoint(x: r.maxX, y: r.midY))
            c.addLine(to: CGPoint(x: r.maxX - head, y: r.midY - head * 0.45))
            c.addLine(to: CGPoint(x: r.maxX - head, y: r.midY + head * 0.45))
            c.closePath()
            c.fillPath()
        }
    }

    /// Breaks text where it no longer fits. Words that are too long are broken inside.
    static func wrap(_ text: String, font: CTFont, width: CGFloat) -> [String] {
        var out: [String] = []
        for paragraph in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            guard !paragraph.isEmpty else { out.append(""); continue }
            let string = paragraph as NSString
            let styled = NSAttributedString(string: paragraph, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let setter = CTTypesetterCreateWithAttributedString(styled)
            var at = 0
            while at < string.length {
                // Half a point of slack, so rounding never moves the last word down.
                let n = max(1, CTTypesetterSuggestLineBreak(setter, at, Double(max(1, width)) + 0.5))
                var line = string.substring(with: NSRange(location: at, length: min(n, string.length - at)))
                while line.hasSuffix(" ") { line.removeLast() }
                out.append(line)
                at += n
            }
        }
        return out
    }
}
