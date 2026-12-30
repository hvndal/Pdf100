import CoreGraphics
import CoreText
import Foundation
import ImageIO
import QPDFKit
import ToolModel

/// Small things the editing, redaction and signing tools share.
enum EditSupport {
    static let signedNote = "This file was digitally signed. The changes make that signature invalid in the new copy. Your original stays as it is."
    static let unlockedNote = "The new copy has no password. Add one again if you need it."

    /// Things to say about every changed copy of a file.
    static func notes(_ document: QPDFDocument) -> [String] {
        var out: [String] = []
        if isSigned(document) { out.append(signedNote) }
        if document.isEncrypted { out.append(unlockedNote) }
        return out
    }
    static func isSigned(_ document: QPDFDocument) -> Bool {
        PDFForm(document).fields.contains { $0.kind == .signature && ($0.object.inherited("/V")?.isDictionary ?? false) }
    }

    /// Finds system fonts for letters that the fonts at hand don't have, and embeds the letters used.
    static func donor(into document: QPDFDocument) -> TextEditor.Donor {
        return { text, style in
            let size: CGFloat = 100
            let line = TextLine(text, font: font(size, style), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            let canvas = try PDFCanvas()
            canvas.page(CGSize(width: line.width + 4 * size, height: 4 * size)) { c in
                line.draw(in: c, at: CGPoint(x: size, y: 2 * size))
            }
            let made = try QPDFDocument(data: canvas.finish())
            if let runs = try FontRun.runs(of: made, into: document) { return runs }
            // The font every reader has covers Western European text. Emoji and unknown letters stay impossible.
            return try StandardFont(document, style).run(text).map { [$0] }
        }
    }
    static func font(_ size: CGFloat, _ style: ContentStyle) -> CTFont {
        let name: String
        switch (style.isFixedPitch, style.isSerif, style.isBold, style.isItalic) {
        case (true, _, false, false): name = "CourierNewPSMT"
        case (true, _, true, false): name = "CourierNewPS-BoldMT"
        case (true, _, false, true): name = "CourierNewPS-ItalicMT"
        case (true, _, true, true): name = "CourierNewPS-BoldItalicMT"
        case (false, true, false, false): name = "TimesNewRomanPSMT"
        case (false, true, true, false): name = "TimesNewRomanPS-BoldMT"
        case (false, true, false, true): name = "TimesNewRomanPS-ItalicMT"
        case (false, true, true, true): name = "TimesNewRomanPS-BoldItalicMT"
        case (false, false, false, false): name = "Helvetica"
        case (false, false, true, false): name = "Helvetica-Bold"
        case (false, false, false, true): name = "Helvetica-Oblique"
        case (false, false, true, true): name = "Helvetica-BoldOblique"
        }
        return TextLine.font(size, name: name)
    }
    static func setter(_ document: QPDFDocument) -> TextSetter { TextSetter(document, donor: donor(into: document)) }
    /// Gives every form field a picture of its value, so nothing filled in is lost when fields become part of the page. Returns letters that couldn't be drawn.
    static func drawFields(_ document: QPDFDocument) throws -> String {
        let form = PDFForm(document), setter = setter(document)
        try form.completePictures(setter: setter)
        return setter.missing
    }

    /// "#RRGGBB" as three numbers from 0 to 1.
    static func rgb(_ hex: String) -> [Double] {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x1B1A1C
        return [Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255]
    }

    /// The marks on pages that exist, in page order. Within a page the order they were placed in stays.
    static func marks(_ job: ToolJob, pageCount: Int) -> [(page: Int, marks: [PageMark])] {
        guard case let .marks(all) = job.payload else { return [] }
        let known = all.filter { $0.page >= 0 && $0.page < pageCount }
        return Set(known.map(\.page)).sorted().map { p in (page: p, marks: known.filter { $0.page == p }) }
    }

    /// Decodes a picture upright. JPEG data keeps its own compression when it is drawn into a PDF.
    static func picture(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        if orientation == 1, max(width, height) <= 5000 { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 5000]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
    static func missingLetters(_ setter: TextSetter) -> String? { missingLetters(setter.missing) }
    static func missingLetters(_ letters: String) -> String? {
        guard !letters.isEmpty else { return nil }
        var seen: Set<Character> = []
        let list = letters.filter { seen.insert($0).inserted }.prefix(12)
        return "These characters have no matching letters on this device and were left out: \(list.map(String.init).joined(separator: " "))"
    }
}

extension PageGeometry {
    /// A mark's box in page space.
    func box(_ r: PageMark.Rect) -> ContentRect {
        ContentRect(pageRect(left: r.x, top: r.y, width: r.width, height: r.height)) ?? .none
    }
    func point(_ p: PageMark.Point) -> ContentPoint { toPage.point(ContentPoint(p.x, displayHeight - p.y)) }
    /// A page space box as a mark sees it.
    func rect(_ b: ContentRect) -> PageMark.Rect {
        let r = fromTop(b.numbers)
        return PageMark.Rect(x: r.left, y: r.top, width: r.width, height: r.height)
    }
    /// The visible part of the page, in page space.
    var visible: ContentRect { ContentRect(left: x, bottom: y, right: x + width, top: y + height) }
}

extension PageMark.Rect {
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
