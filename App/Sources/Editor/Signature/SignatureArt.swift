import CoreText
import ImageIO
import PDFTools
import UIKit

/// Turns drawn, typed and photographed signatures into sharp pictures with a see-through background.
enum SignatureArt {
    static let black = "#1B1A1C", blue = "#1F4FBF"
    /// Handwriting fonts that come with iOS.
    static let fonts: [(name: String, title: String)] = [("SnellRoundhand", "Classic"), ("SavoyeLetPlain", "Elegant"), ("BradleyHandITCTT-Bold", "Casual"), ("Noteworthy-Light", "Simple")]

    /// Draws strokes that change width along the way.
    static func draw(_ strokes: [[InkBrush.Dab]], color: CGColor, in c: CGContext) {
        c.setStrokeColor(color); c.setFillColor(color); c.setLineCap(.round)
        for s in strokes {
            guard let first = s.first else { continue }
            if s.count == 1 { c.fillEllipse(in: CGRect(x: first.x - first.width / 2, y: first.y - first.width / 2, width: first.width, height: first.width)); continue }
            for i in 1..<s.count {
                let a = s[i - 1], b = s[i]
                c.setLineWidth(CGFloat((a.width + b.width) / 2))
                c.beginPath(); c.move(to: CGPoint(x: a.x, y: a.y)); c.addLine(to: CGPoint(x: b.x, y: b.y)); c.strokePath()
            }
        }
    }
    @MainActor static func drawn(_ strokes: [[InkBrush.Dab]], color: String, kind: SavedSignature.Kind) -> SavedSignature? {
        guard let ink = InkBrush.bounds(strokes) else { return nil }
        let box = ink.grown(2)
        guard max(box.width, box.height) > 6 else { return nil }
        let size = CGSize(width: box.width, height: box.height)
        // Large enough to stay sharp when it is signed big or zoomed in.
        let data = render(size, scale: min(8, 1800 / max(size.width, size.height))) { c in
            c.translateBy(x: -CGFloat(box.x), y: -CGFloat(box.y))
            draw(strokes, color: CGColor.hex(color), in: c)
        }
        return SavedSignature(kind: kind, picture: data, width: box.width, height: box.height)
    }
    @MainActor static func typed(_ text: String, font name: String, color: String, kind: SavedSignature.Kind) -> SavedSignature? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        let line = TextLine(words, font: TextLine.font(60, name: name), color: CGColor.hex(color))
        // Swashes reach far outside the usual box of a letter, so the ink itself is measured.
        let ink = CTLineGetBoundsWithOptions(line.line, .useGlyphPathBounds).insetBy(dx: -3, dy: -3)
        guard ink.width > 6, ink.height > 6, ink.width.isFinite, ink.height.isFinite else { return nil }
        let data = render(ink.size, scale: min(8, 1800 / max(ink.width, ink.height))) { c in
            c.translateBy(x: -ink.minX, y: ink.maxY)
            c.scaleBy(x: 1, y: -1)
            line.draw(in: c, at: .zero)
        }
        return SavedSignature(kind: kind, picture: data, width: ink.width, height: ink.height)
    }
    /// Keeps only the ink of a photo of a signature on paper. Nil if there is none.
    static func scanned(_ data: Data, color: String, kind: SavedSignature.Kind) -> SavedSignature? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let gray = Pixels.gray(image, width: image.width, height: image.height),
              let mask = InkMask.extract(gray: gray, width: image.width, height: image.height) else { return nil }
        let v = UInt32(color.dropFirst(), radix: 16) ?? 0x1B1A1C
        guard let ink = Pixels.ink(mask, color: (r: UInt8(v >> 16 & 255), g: UInt8(v >> 8 & 255), b: UInt8(v & 255))), let png = try? ImageCodec.encode(ink, as: .png) else { return nil }
        return SavedSignature(kind: kind, picture: png, width: Double(mask.width) / 6, height: Double(mask.height) / 6)
    }
    @MainActor private static func render(_ size: CGSize, scale: CGFloat, _ body: (CGContext) -> Void) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = max(1, scale)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { body($0.cgContext) }
    }
}
