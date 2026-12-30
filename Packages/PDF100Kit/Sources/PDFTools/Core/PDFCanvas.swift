import CoreGraphics
import CoreText
import Foundation
import QPDFKit
import ToolModel

/// Writes a new PDF page by page with Core Graphics.
public final class PDFCanvas {
    public let context: CGContext
    private let data = NSMutableData()
    public init(info: [CFString: Any] = [:]) throws {
        var dictionary = info
        dictionary[kCGPDFContextCreator] = "PDF 100"
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: nil, dictionary as CFDictionary) else {
            throw ToolError("The PDF couldn't be created", "Free up some space and try again.")
        }
        context = c
    }
    /// Draws one page. The context has its origin at the bottom left and is measured in points.
    public func page(_ size: CGSize, _ draw: (CGContext) throws -> Void) rethrows {
        var box = CGRect(origin: .zero, size: size)
        let info = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
        context.beginPDFPage(info)
        context.saveGState()
        defer { context.restoreGState(); context.endPDFPage() }
        try draw(context)
    }
    public func finish() -> Data { context.closePDF(); return data as Data }
}

/// Adds drawings to existing pages while keeping their text, links and forms.
public enum Overlay {
    /// Calls `draw` for each page with a context as large as the page looks on screen, then stamps the result onto the page.
    public static func apply(to document: QPDFDocument, pages: [Int], under: Bool = false, report: ((Int) -> Void)? = nil,
                             draw: (CGContext, CGSize, Int) throws -> Void) throws {
        guard !pages.isEmpty else { return }
        let canvas = try PDFCanvas()
        for index in pages {
            try Task.checkCancellation()
            let g = document.geometry(ofPage: index)
            let size = CGSize(width: g.displayWidth, height: g.displayHeight)
            try canvas.page(size) { try draw($0, size, index) }
        }
        let overlay = try QPDFDocument(data: canvas.finish())
        for (n, index) in pages.enumerated() {
            try Task.checkCancellation()
            try document.stamp(page: index, with: overlay, overlayPage: n, under: under)
            report?(n + 1)
        }
    }
}

/// One line of text with Core Text.
public struct TextLine {
    public let line: CTLine
    public let width, ascent, descent: CGFloat
    public init(_ text: String, font: CTFont, color: CGColor) {
        let s = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        line = CTLineCreateWithAttributedString(s)
        var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l)); ascent = a; descent = d
    }
    /// Draws with the baseline starting at `point`.
    public func draw(in c: CGContext, at point: CGPoint) { c.textMatrix = .identity; c.textPosition = point; CTLineDraw(line, c) }
    /// The standard sans font. Name "serif" and "mono" are also understood; anything else is looked up by name.
    public static func font(_ size: CGFloat, bold: Bool = false, name: String = "sans") -> CTFont {
        let base = switch name { case "sans", "": bold ? "Helvetica-Bold" : "Helvetica"; case "serif": bold ? "TimesNewRomanPS-BoldMT" : "TimesNewRomanPSMT"; case "mono": bold ? "Menlo-Bold" : "Menlo-Regular"; default: name }
        return CTFontCreateWithName(base as CFString, size, nil)
    }
}

extension CGColor {
    /// From "#RRGGBB". Falls back to near black.
    public static func hex(_ s: String, alpha: CGFloat = 1) -> CGColor {
        let v = UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x1B1A1C
        return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
    }
}

public enum Paper {
    /// Size in points, portrait. Keys match the catalog's paper choices.
    public static func size(_ id: String) -> CGSize {
        switch id {
        case "letter": CGSize(width: 612, height: 792)
        case "legal": CGSize(width: 612, height: 1008)
        case "a3": CGSize(width: 841.89, height: 1190.55)
        case "a5": CGSize(width: 419.53, height: 595.28)
        case "tabloid": CGSize(width: 792, height: 1224)
        default: CGSize(width: 595.28, height: 841.89)
        }
    }
}
