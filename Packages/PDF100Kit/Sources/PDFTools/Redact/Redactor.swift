import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import QPDFKit
import ToolModel

/// Takes content out of pages for good, draws the black boxes, and checks the finished file before anyone gets it.
final class Redactor {
    let document: QPDFDocument
    /// Boxes in page space for each page.
    private(set) var boxes: [Int: [ContentRect]] = [:]
    /// Pages that had to become pictures.
    private(set) var pictures: Set<Int> = []
    private var removed: [String] = [], searched: [String] = []
    private(set) var counts = DocumentRedaction.Counts()

    init(_ document: QPDFDocument) { self.document = document }

    // MARK: Removing

    /// Clears the boxes on one page. Can be called again for the same page.
    /// - Parameter quotes: Text in the boxes that only a person or text recognition can read, such as words of a scan.
    func clear(_ areas: [ContentRect], page index: Int, quotes: [String] = []) throws {
        let areas = areas.filter { $0.area > 0 }
        guard !areas.isEmpty else { return }
        boxes[index, default: []] += areas
        forget(quotes)
        let content = try PageContent(document: document, page: index)
        let work = PageRedactor(content, boxes: areas)
        if try work.run(decoder: { try Self.clearPicture($0, $1, in: self.document) }) == .edited {
            try content.commit()
            removed += work.removedText
        } else {
            // The words are still needed, to find other places that repeat them.
            var hits: [String] = []
            for line in content.lines() where line.glyphs.contains(where: { PageRedactor.isHit(content.glyphs[$0], areas) }) {
                let letters = line.glyphs.filter { PageRedactor.isHit(content.glyphs[$0], areas) }.compactMap { content.glyphs[$0].text }
                hits.append(letters.joined())
            }
            removed += hits
            try turnIntoPicture(index)
        }
        let (c, words) = DocumentRedaction.annotations(document, page: index, boxes: areas)
        removed += words
        counts.annotations += c.annotations; counts.fields += c.fields; counts.links += c.links
        cover(areas, page: index)
    }

    /// Notes text that has to go wherever the file repeats it: in comments, links, form values, chapter titles and file details.
    func forget(_ texts: [String]) { removed += texts; searched += texts }

    private func cover(_ areas: [ContentRect], page index: Int) {
        let shapes = areas.map { "\(PDFNumber.text($0.left)) \(PDFNumber.text($0.bottom)) \(PDFNumber.text($0.width)) \(PDFNumber.text($0.height)) re" }
        document.appendContent(Data("0 g \(shapes.joined(separator: " ")) f".utf8), toPage: document.page(index))
    }

    /// Replaces everything a page draws with a picture of it, black boxes included. Notes and fields outside the boxes stay what they are.
    private func turnIntoPicture(_ index: Int) throws {
        let g = document.geometry(ofPage: index), areas = boxes[index] ?? []
        let single = QPDFDocument()
        try single.insertPage(from: document, index: index, at: 0)
        single.page(0)["/Annots"] = nil
        // Without this, layers that are switched off would show up in the picture.
        if let layers = document.root["/OCProperties"] { single.root["/OCProperties"] = single.copyForeign(layers.isIndirect ? layers : document.makeIndirect(layers)) }
        let data = try single.write()
        let jpeg: Data = try autoreleasepool {
            guard let page = try PDFSource.document(data).page(at: 0) else { throw Self.unsafe(index) }
            let image = try PageImage.render(page, dpi: 200)
            guard let c = PageImage.bitmap(width: image.width, height: image.height) else { throw Self.memory }
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            c.setFillColor(gray: 0, alpha: 1)
            let sx = CGFloat(image.width) / CGFloat(g.displayWidth), sy = CGFloat(image.height) / CGFloat(g.displayHeight)
            for a in areas {
                let r = a.mapped(g.toDisplay)
                // One pixel more on every side, because edges are blended.
                c.fill(CGRect(x: CGFloat(r.left) * sx, y: CGFloat(r.bottom) * sy, width: CGFloat(r.width) * sx, height: CGFloat(r.height) * sy).insetBy(dx: -1, dy: -1))
            }
            guard let done = c.makeImage() else { throw Self.memory }
            return try ImageCodec.encode(done, as: .jpg, quality: 0.85, dpi: 200)
        }
        guard let size = Self.size(jpeg) else { throw Self.unsafe(index) }
        let picture = document.newStream(jpeg)
        picture.setStream(jpeg, filter: "/DCTDecode")
        picture["/Type"] = document.newName("XObject")
        picture["/Subtype"] = document.newName("Image")
        picture["/Width"] = document.newInt(size.width)
        picture["/Height"] = document.newInt(size.height)
        picture["/ColorSpace"] = document.newName("DeviceRGB")
        picture["/BitsPerComponent"] = document.newInt(8)
        let page = document.page(index)
        let place = PDFMatrix(g.displayWidth, 0, 0, g.displayHeight, 0, 0).then(g.toPage)
        page["/Contents"] = document.newStream(Data("q \(place.operatorText) /Page Do Q".utf8))
        page["/Resources"] = document.newDictionary(["/XObject": document.newDictionary(["/Page": document.makeIndirect(picture)])])
        page["/Group"] = nil
        pictures.insert(index)
    }

    // MARK: Pictures

    /// Decodes a picture in any format the system knows, blackens parts of it and stores it again. Masks are handled by the caller.
    private static func clearPicture(_ image: PDFObject, _ regions: [PixelRegion], in document: QPDFDocument) throws -> PDFObject? {
        guard let width = image["/Width"]?.int, let height = image["/Height"]?.int, width > 0, height > 0, width * height <= 60_000_000, image["/SMaskInData"]?.int ?? 0 == 0 else { return nil }
        let isStencil = image["/ImageMask"]?.bool == true
        let isBits = isStencil || (image["/BitsPerComponent"]?.int ?? 8) == 1 && image.filters.contains { ["/CCITTFaxDecode", "/CCF", "/JBIG2Decode"].contains($0) }
        // The system draws the picture alone on a page of its own size, so every filter, color space and decode table is understood.
        let data = try ImageRedaction.page(of: image, width: width, height: height)
        return try autoreleasepool { () -> PDFObject? in
            guard let drawn = try PDFSource.document(data).page(at: 0), let c = PageImage.bitmap(width: width, height: height, gray: isBits) else { return nil }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            c.interpolationQuality = .none
            drawn.drawUpright(in: c, rect: CGRect(x: 0, y: 0, width: width, height: height))
            guard let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let row = c.bytesPerRow, step = isBits ? 1 : 4
            for r in regions {
                for y in r.rows {
                    guard let columns = r.columns(row: y) else { continue }
                    for x in (columns.lowerBound * step)..<(columns.upperBound * step) { bytes[y * row + x] = 0 }
                }
            }
            let out: PDFObject
            if isBits {
                var packed = [UInt8](repeating: 0, count: (width + 7) / 8 * height)
                for y in 0..<height {
                    let from = y * row, to = y * ((width + 7) / 8)
                    for x in 0..<width where bytes[from + x] >= 128 { packed[to + x / 8] |= 128 >> UInt8(x % 8) }
                }
                out = document.newStream(Data(packed))
                out["/BitsPerComponent"] = document.newInt(1)
                if isStencil { out["/ImageMask"] = document.newBool(true) } else { out["/ColorSpace"] = document.newName("DeviceGray") }
            } else {
                guard let made = c.makeImage() else { return nil }
                let jpeg = try ImageCodec.encode(made, as: .jpg, quality: 0.92)
                guard let size = Self.size(jpeg), size.width == width, size.height == height else { return nil }
                out = document.newStream(jpeg)
                out.setStream(jpeg, filter: "/DCTDecode")
                out["/BitsPerComponent"] = document.newInt(8)
                out["/ColorSpace"] = document.newName("DeviceRGB")
            }
            out["/Type"] = document.newName("XObject")
            out["/Subtype"] = document.newName("Image")
            out["/Width"] = document.newInt(width)
            out["/Height"] = document.newInt(height)
            for key in ["/Interpolate", "/OC", "/Intent"] { if let v = image[key] { out[key] = v } }
            return out
        }
    }
    private static func size(_ jpeg: Data) -> (width: Int, height: Int)? {
        guard let s = CGImageSourceCreateWithData(jpeg as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        return (w, h)
    }

    // MARK: Finishing

    /// Cleans everything outside the pages that repeats the removed text, writes the file, and checks it. Never returns a file that fails.
    func finish(report: ((Int, Int) -> Void)? = nil) throws -> Data {
        let pages = Set(boxes.keys)
        let c = DocumentRedaction.document(document, pages: pages, removed: RemovedText(removed, exact: searched))
        counts.annotations += c.annotations; counts.fields += c.fields; counts.links += c.links
        counts.bookmarks += c.bookmarks; counts.properties += c.properties; counts.descriptions += c.descriptions
        try DocumentRedaction.separatePages(document)
        try document.check()
        var data = try document.write()
        var failed = try problems(data, pages: pages.sorted(), report: report)
        if !failed.isEmpty {
            for p in failed.sorted() {
                try Task.checkCancellation()
                try turnIntoPicture(p)
                cover(boxes[p] ?? [], page: p)
            }
            try DocumentRedaction.separatePages(document)
            data = try document.write()
            failed = try problems(data, pages: failed.sorted(), report: nil)
            if let p = failed.min() { throw Self.unsafe(p) }
        }
        return data
    }

    /// Pages that still have something under a box, checked with this app's own reader, with the system's text search, and by looking at the page.
    private func problems(_ data: Data, pages: [Int], report: ((Int, Int) -> Void)?) throws -> Set<Int> {
        let again = try QPDFDocument(data: data), system = try PDFSource.document(data)
        guard again.pageCount == document.pageCount, system.pageCount == document.pageCount else { return Set(pages) }
        var out: Set<Int> = []
        for (n, p) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let areas = boxes[p] ?? []
                let content = try PageContent(document: again, page: p, paths: false)
                if content.glyphs.contains(where: { PageRedactor.isHit($0, areas) }) { out.insert(p); return }
                guard let page = system.page(at: p) else { out.insert(p); return }
                if Self.hasText(page, areas) { out.insert(p); return }
                if try !Self.isBlack(page, areas, again.geometry(ofPage: p)) { out.insert(p) }
            }
            report?(n + 1, pages.count)
        }
        return out
    }
    private static func hasText(_ page: PDFPage, _ areas: [ContentRect]) -> Bool {
        guard let string = page.string else { return false }
        let text = string as NSString
        let blank = CharacterSet.whitespacesAndNewlines
        for i in 0..<min(text.length, page.numberOfCharacters) {
            if let u = Unicode.Scalar(text.character(at: i)), blank.contains(u) { continue }
            let b = page.characterBounds(at: i)
            guard b.width > 0, b.height > 0 else { continue }
            let middle = ContentPoint(Double(b.midX), Double(b.midY))
            if areas.contains(where: { $0.inset(min(0.5, $0.height * 0.1)).contains(middle) }) { return true }
        }
        return false
    }
    private static func isBlack(_ page: PDFPage, _ areas: [ContentRect], _ g: PageGeometry) throws -> Bool {
        let image = try PageImage.render(page, dpi: 144, gray: true)
        let width = image.width, height = image.height
        guard let c = PageImage.bitmap(width: width, height: height, gray: true) else { throw memory }
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { throw memory }
        let row = c.bytesPerRow, sx = Double(width) / g.displayWidth, sy = Double(height) / g.displayHeight
        for a in areas {
            let r = a.mapped(g.toDisplay)
            // Edge pixels are half covered, so they are left out.
            let x0 = max(0, Int((r.left * sx).rounded(.up)) + 1), x1 = min(width, Int((r.right * sx).rounded(.down)) - 1)
            let y0 = max(0, Int(((g.displayHeight - r.top) * sy).rounded(.up)) + 1), y1 = min(height, Int(((g.displayHeight - r.bottom) * sy).rounded(.down)) - 1)
            guard x0 < x1, y0 < y1 else { continue }
            for y in y0..<y1 { for x in x0..<x1 where bytes[y * row + x] > 40 { return false } }
        }
        return true
    }

    static let memory = ToolError("Not enough memory", "Close other apps and try again.")
    static func unsafe(_ page: Int) -> ToolError {
        ToolError("Page \(page + 1) couldn't be redacted safely", "No copy was made, so nothing can leak. Turn its pages into images first, then redact those.", fix: "to-jpg")
    }

    // MARK: Words for the result

    /// What was removed besides the boxes, and what to check.
    var notes: [String] {
        var out: [String] = []
        if !pictures.isEmpty {
            let list = pictures.sorted().map { String($0 + 1) }.joined(separator: ", ")
            out.append(pictures.count == 1 ? "Page \(list) was too complex to edit safely, so it is now a picture. Its text can't be selected or searched anymore."
                : "Pages \(list) were too complex to edit safely, so they are now pictures. Their text can't be selected or searched anymore.")
        }
        let extra = [(counts.annotations, "note", "notes"), (counts.fields, "form field", "form fields"), (counts.links, "link", "links"), (counts.bookmarks, "chapter title", "chapter titles"), (counts.properties, "file detail", "file details")]
            .filter { $0.0 > 0 }.map { EditSupport.count($0.0, $0.1, $0.2) }
        if !extra.isEmpty { out.append("Also cleared because they were under a box or repeated the removed text: \(extra.joined(separator: ", ")).") }
        if DocumentRedaction.hasAttachments(document) { out.append("This file has other files attached to it. Those weren't changed, so check them before you share it.") }
        return out
    }
}
