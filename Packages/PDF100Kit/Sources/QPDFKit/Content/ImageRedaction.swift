import Foundation

/// The pixels of an image that lie under a box, row by row.
public struct PixelRegion {
    public let width, height: Int
    private let polygon: [ContentPoint]

    /// - Parameters:
    ///   - box: In page space.
    ///   - matrix: Where the image sits on the page, from the unit square.
    public init?(box: ContentRect, matrix: PDFMatrix, width: Int, height: Int) {
        guard width > 0, height > 0, let back = matrix.reversed else { return nil }
        self.width = width; self.height = height
        polygon = box.corners.map { p in
            let u = back.point(p)
            return ContentPoint(u.x * Double(width), (1 - u.y) * Double(height))
        }
    }
    /// Columns to clear in a row, with one pixel to spare on every side because viewers blend neighbors.
    public func columns(row: Int) -> Range<Int>? {
        let band = ContentRect(left: -.greatestFiniteMagnitude, bottom: Double(row) - 1, right: .greatestFiniteMagnitude, top: Double(row) + 2)
        let part = ContentShapes.clip(ContentShapes.clip(polygon, vertical: false, at: band.bottom, keepBelow: false), vertical: false, at: band.top, keepBelow: true)
        guard let a = part.map(\.x).min(), let b = part.map(\.x).max() else { return nil }
        let from = Int(max(0, min(Double(width), (a - 1).rounded(.down)))), to = Int(max(0, min(Double(width), (b + 1).rounded(.up))))
        return from < to ? from..<to : nil
    }
    public var rows: Range<Int> {
        let a = polygon.map(\.y).min() ?? 0, b = polygon.map(\.y).max() ?? 0
        let from = Int(max(0, min(Double(height), (a - 1).rounded(.down)))), to = Int(max(0, min(Double(height), (b + 1).rounded(.up))))
        return from..<max(from, to)
    }
}

/// Clears parts of pictures for good.
public enum ImageRedaction {
    /// Decodes a picture whose format this module can't read (JPEG, JPEG 2000, fax), clears the regions and returns it as a new image without masks.
    /// Nil if it can't be done.
    public typealias Decoder = (_ image: PDFObject, _ regions: [PixelRegion]) throws -> PDFObject?

    /// A PDF with one page that shows nothing but the picture, one point per pixel and without its masks. Made for decoding it with a full PDF reader.
    public static func page(of image: PDFObject, width: Int, height: Int) throws -> Data {
        let d = QPDFDocument()
        guard let pages = d.root["/Pages"] else { throw QPDFError(.other, "No page tree.") }
        let copy = d.copyForeign(image)
        for key in ["/SMask", "/Mask", "/OC"] { copy[key] = nil }
        let page = d.newDictionary(["/Type": d.newName("Page"), "/Parent": pages, "/MediaBox": d.newArray(numbers: [0, 0, Double(width), Double(height)])])
        page["/Resources"] = d.newDictionary(["/XObject": d.newDictionary(["/I": copy])])
        page["/Contents"] = d.newStream(Data("0 g q \(width) 0 0 \(height) 0 0 cm /I Do Q".utf8))
        pages["/Kids"] = d.newArray([d.makeIndirect(page)])
        pages["/Count"] = d.newInt(1)
        return try d.write()
    }

    /// Returns a changed copy, or nil if the picture can't be read safely.
    static func clear(_ image: PDFObject, boxes: [ContentRect], matrix: PDFMatrix, resources: PDFObject?, document: QPDFDocument, decoder: Decoder) throws -> PDFObject? {
        guard let width = image["/Width"]?.int, let height = image["/Height"]?.int, (1...1_000_000).contains(width), (1...1_000_000).contains(height) else { return nil }
        let regions = boxes.compactMap { PixelRegion(box: $0, matrix: matrix, width: width, height: height) }.filter { !$0.rows.isEmpty }
        guard !regions.isEmpty else { return image }
        let result: PDFObject
        if let copy = try raw(image, regions: regions, resources: resources, document: document) { result = copy } else if let copy = try decoder(image, regions) { result = copy } else { return nil }
        for key in ["/SMask", "/Mask"] {
            guard let mask = image[key], mask.isStream else { continue }
            guard let copy = try clear(mask, boxes: boxes, matrix: matrix, resources: nil, document: document, decoder: decoder) else { return nil }
            result[key] = copy
        }
        if let mask = image["/Mask"], mask.isArray, !result.has("/Mask"), image["/ColorSpace"]?.syntax == result["/ColorSpace"]?.syntax { result["/Mask"] = mask }
        return result
    }

    private static func raw(_ image: PDFObject, regions: [PixelRegion], resources: PDFObject?, document: QPDFDocument) throws -> PDFObject? {
        let lossless: Set<String> = ["/FlateDecode", "/LZWDecode", "/RunLengthDecode", "/ASCIIHexDecode", "/ASCII85Decode", "/Fl", "/LZW", "/RL", "/AHx", "/A85"]
        guard image.filters.allSatisfy(lossless.contains), let width = image["/Width"]?.int, let height = image["/Height"]?.int else { return nil }
        let isMask = image["/ImageMask"]?.bool == true
        let bits = isMask ? 1 : image["/BitsPerComponent"]?.int ?? 8
        guard let parts = isMask ? 1 : components(image["/ColorSpace"], resources), (1...64).contains(parts), [1, 2, 4, 8, 16].contains(bits), let data = image.streamData() else { return nil }
        var bytes = [UInt8](data)
        let row = (width * parts * bits + 7) / 8
        // A short or oddly laid out image could keep pixels where they aren't expected.
        guard bytes.count >= row * height, bytes.count <= row * height + 64 else { return nil }
        for r in regions {
            for y in r.rows {
                guard let c = r.columns(row: y) else { continue }
                let from = c.lowerBound * parts * bits, to = c.upperBound * parts * bits, start = y * row
                if bits >= 8 { for i in (start + from / 8)..<(start + to / 8) { bytes[i] = 0 }; continue }
                var bit = from
                while bit < to {
                    if bit % 8 == 0, bit + 8 <= to { bytes[start + bit / 8] = 0; bit += 8 } else { bytes[start + bit / 8] &= ~(UInt8(128) >> UInt8(bit % 8)); bit += 1 }
                }
            }
        }
        let copy = document.newStream(Data(bytes.prefix(row * height)))
        copyProperties(from: image, to: copy)
        return copy
    }
    /// Everything that describes the picture, and nothing that could hold another copy of it.
    static func copyProperties(from image: PDFObject, to copy: PDFObject) {
        for key in ["/Type", "/Subtype", "/Width", "/Height", "/ColorSpace", "/BitsPerComponent", "/ImageMask", "/Decode", "/Interpolate", "/Intent", "/OC", "/StructParent"] {
            if let v = image[key] { copy[key] = v }
        }
    }
    static func components(_ space: PDFObject?, _ resources: PDFObject?, depth: Int = 0) -> Int? {
        guard let space, depth < 6 else { return nil }
        if let n = space.name {
            switch n {
            case "/DeviceGray", "/CalGray", "/G", "/Indexed", "/I": return 1
            case "/DeviceRGB", "/CalRGB", "/RGB": return 3
            case "/DeviceCMYK", "/CMYK": return 4
            default: return components(resources?["/ColorSpace"]?[n], nil, depth: depth + 1)
            }
        }
        guard space.isArray, space.count > 0, let kind = space[0].name else { return nil }
        switch kind {
        case "/ICCBased": return space.count > 1 ? space[1]["/N"]?.int : nil
        case "/Lab", "/CalRGB": return 3
        case "/Separation", "/Indexed", "/I", "/CalGray": return 1
        case "/DeviceN": return space.count > 1 ? space[1].count : nil
        default: return space.count == 1 ? components(space[0], resources, depth: depth + 1) : nil
        }
    }

    /// Turns a picture stored inside a content stream into a normal image object.
    static func object(_ image: ContentOperator, bytes: [UInt8], resources: PDFObject?, document: QPDFDocument) throws -> PDFObject? {
        guard let i = image.inlineImage else { return nil }
        let keys = ["/W": "/Width", "/H": "/Height", "/BPC": "/BitsPerComponent", "/CS": "/ColorSpace", "/F": "/Filter", "/DP": "/DecodeParms", "/D": "/Decode", "/IM": "/ImageMask", "/I": "/Interpolate"]
        let spaces = ["/G": "/DeviceGray", "/RGB": "/DeviceRGB", "/CMYK": "/DeviceCMYK"]
        let filters = ["/AHx": "/ASCIIHexDecode", "/A85": "/ASCII85Decode", "/LZW": "/LZWDecode", "/Fl": "/FlateDecode", "/RL": "/RunLengthDecode", "/CCF": "/CCITTFaxDecode", "/DCT": "/DCTDecode"]
        let stream = document.newStream(Data(bytes[i.data]))
        for (k, v) in i.dictionary {
            let key = keys[k] ?? k
            var value = v
            if key == "/ColorSpace" {
                if let n = v.name {
                    if let full = spaces[n] { value = .name(full) } else if let found = resources?["/ColorSpace"]?[n] { stream[key] = found; continue }
                } else if case var .array(items) = v, items.count > 1 {
                    if items[0].name == "/I" { items[0] = .name("/Indexed") }
                    if let n = items[1].name, let full = spaces[n] { items[1] = .name(full) }
                    value = .array(items)
                }
            }
            if key == "/Filter" {
                if let n = v.name { value = .name(filters[n] ?? n) } else if let a = v.array { value = .array(a.map { $0.name.map { .name(filters[$0] ?? $0) } ?? $0 }) }
            }
            stream[key] = try document.parse(value.syntax)
        }
        stream["/Type"] = document.newName("XObject")
        stream["/Subtype"] = document.newName("Image")
        return stream
    }
}
