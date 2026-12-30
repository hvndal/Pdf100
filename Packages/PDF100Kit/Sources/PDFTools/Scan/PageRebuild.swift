import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Facts about a page that may be a scan.
struct ScanPage {
    /// True if pictures cover most of the page and there is hardly any real text on it.
    var isScan: Bool
    /// The sharpness of its pictures as placed on the page, in dots per inch. 0 without pictures.
    var dpi: Double
    /// True if every picture is pure black and white.
    var isMono: Bool
    /// An invisible text layer, as text recognition adds, is already there.
    var hasTextLayer: Bool

    static func facts(_ document: QPDFDocument, _ index: Int) -> ScanPage {
        let page = document.page(index)
        let survey = PageSurvey(page), g = PageGeometry(page: page)
        var covered = 0.0, dpi = 0.0, mono = true
        for p in survey.pictures {
            let b = p.bounds
            let w = min(b[2], g.x + g.width) - max(b[0], g.x), h = min(b[3], g.y + g.height) - max(b[1], g.y)
            guard w > 0, h > 0 else { continue }
            let part = w * h / max(1, g.width * g.height)
            covered += part
            guard part > 0.02 else { continue }
            dpi = max(dpi, Double(p.pixelWidth) / max(1, p.width) * 72, Double(p.pixelHeight) / max(1, p.height) * 72)
            if p.image["/ImageMask"]?.bool != true, p.image["/BitsPerComponent"]?.int != 1 { mono = false }
        }
        return ScanPage(isScan: covered >= 0.5 && survey.visibleText < 300, dpi: dpi, isMono: mono && dpi > 0, hasTextLayer: survey.hiddenText >= 40)
    }
}

/// Puts a new picture in place of what a page shows.
enum PageRebuild {
    /// A picture stream from pixels, stored as JPEG.
    static func stream(_ image: CGImage, quality: Double, in document: QPDFDocument) throws -> PDFObject {
        let data = try ImageCodec.encode(image, as: .jpg, quality: quality)
        guard let header = JPEGFile.header(data) else { throw ImageCodec.failed }
        let stream = document.newStream(data, filter: "/DCTDecode")
        describe(stream, header.width, header.height, 8, header.components == 1 ? "/DeviceGray" : "/DeviceRGB")
        return stream
    }
    /// A black and white picture stream.
    static func stream(_ bits: BitImage, in document: QPDFDocument) throws -> PDFObject {
        let parameters = try document.parse("<< /K -1 /Columns \(bits.width) /Rows \(bits.height) >>")
        let stream = document.newStream(FaxEncoder.encode(bits), filter: "/CCITTFaxDecode", parameters: parameters)
        describe(stream, bits.width, bits.height, 1, "/DeviceGray")
        return stream
    }
    private static func describe(_ s: PDFObject, _ width: Int, _ height: Int, _ bits: Int, _ space: String) {
        let d = s.document
        s["/Type"] = d.newName("/XObject"); s["/Subtype"] = d.newName("/Image")
        s["/Width"] = d.newInt(width); s["/Height"] = d.newInt(height)
        s["/BitsPerComponent"] = d.newInt(bits); s["/ColorSpace"] = d.newName(space)
    }

    /// Shows `picture`, upright, over the whole visible page instead of the old content.
    /// Words stay searchable: they are kept, invisible, below the picture. `turn` moves them along with the picture. Links and form fields aren't touched. Without `keepText` the words and their fonts go.
    static func replace(_ document: QPDFDocument, _ index: Int, with picture: PDFObject, turn: PDFMatrix? = nil, keepText: Bool = true) throws {
        let page = document.page(index), g = document.geometry(ofPage: index)
        let old = page.pageContent ?? Data()
        let kept = ContentFilter(document: document, mode: .onlyText).run(old, resources: page.inherited("/Resources"))
        let resources = document.newDictionary()
        var parts: [PDFObject] = []
        if keepText, kept.hasText, let from = kept.resources {
            for key in ["/Font", "/Properties"] { if let v = from[key] { resources[key] = v } }
            if let objects = from["/XObject"] {
                let forms = document.newDictionary()
                for key in objects.keys where key.hasPrefix("/P100F") { forms[key] = objects[key] }
                resources["/XObject"] = forms
            }
            var text = Data("q\n".utf8)
            if let turn { text.append(Data((turn.operatorText + "\n").utf8)) }
            text.append(kept.data); text.append(Data("Q\n".utf8))
            parts.append(document.newStream(text))
        }
        page["/Resources"] = resources
        page["/Contents"] = document.newArray(parts)
        page["/Group"] = nil
        let name = document.addResource(picture, category: "/XObject", prefix: "P100S", toPage: index)
        let place = PDFMatrix(g.displayWidth, 0, 0, g.displayHeight, 0, 0).then(g.toPage)
        page["/Contents"]?.append(document.newStream(Data("q \(place.operatorText) \(name) Do Q\n".utf8)))
        // Descriptions of the old structure no longer match.
        page["/Thumb"] = nil; page["/PieceInfo"] = nil
        try document.check()
    }
}

extension PageImage {
    /// A bitmap with the page drawn in it, without comments and form fields, so those aren't burned in. `turn` is in radians, counterclockwise.
    static func context(_ page: PDFPage, dpi: Double, gray: Bool = false, turn: Double = 0, paper: (Double, Double, Double) = (1, 1, 1)) throws -> CGContext {
        let size = page.displaySize
        var scale = CGFloat(dpi / 72)
        let pixels = size.width * size.height * scale * scale
        if pixels > pixelLimit { scale *= (pixelLimit / pixels).squareRoot() }
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let c = bitmap(width: w, height: h, gray: gray) else { throw ToolError("Not enough memory", "Try a lower sharpness, or fewer pages at a time.") }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        c.setFillColor(CGColor(srgbRed: CGFloat(paper.0), green: CGFloat(paper.1), blue: CGFloat(paper.2), alpha: 1))
        c.fill(full)
        c.interpolationQuality = .high
        if turn != 0 {
            c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
            c.rotate(by: CGFloat(turn))
            c.translateBy(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2)
        }
        let shown = page.displaysAnnotations
        page.displaysAnnotations = false
        defer { page.displaysAnnotations = shown }
        page.drawUpright(in: c, rect: full)
        return c
    }
    /// A small gray picture of a page for measuring. `side` is the length of the long side in dots.
    static func map(_ page: PDFPage, side: Double) throws -> GrayMap {
        let size = page.displaySize
        let long = Double(max(size.width, size.height, 1))
        return try GrayMap(context(page, dpi: side / long * 72, gray: true))
    }
}

extension GrayMap {
    /// Copies a gray bitmap.
    init(_ c: CGContext) throws {
        guard let data = c.data else { throw ToolError("Not enough memory", "Try fewer pages at a time.") }
        let p = data.assumingMemoryBound(to: UInt8.self)
        var out: [UInt8] = []
        out.reserveCapacity(c.width * c.height)
        for y in 0..<c.height { out.append(contentsOf: UnsafeBufferPointer(start: p + y * c.bytesPerRow, count: c.width)) }
        self.init(width: c.width, height: c.height, pixels: out)
    }
}
