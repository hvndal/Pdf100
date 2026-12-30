import FormatKit
import Foundation
import QPDFKit

/// Gets pictures out of a PDF: the original file where there is one, otherwise a small PDF with only that picture, ready to be drawn.
enum ExportImages {
    struct Original { var data: Data; var ext: String }

    /// The JPEG or JPEG 2000 file inside the PDF, if on its own it looks the same as on the page.
    static func original(_ image: PDFObject) -> Original? {
        guard image.isStream, image["/ImageMask"]?.bool != true, image["/SMask"]?.isStream != true, image["/Mask"] == nil || image["/Mask"]?.isNull == true else { return nil }
        let filter = image.filters.last
        guard filter == "/DCTDecode" || filter == "/DCT" || filter == "/JPXDecode", let data = file(image), data.count > 12 else { return nil }
        let head = [UInt8](data.prefix(12))
        if filter == "/JPXDecode" {
            // The transparency of such a file only counts if the PDF says so, and then it needs drawing.
            guard (image["/SMaskInData"]?.int ?? 0) == 0, plain(image["/Decode"], parts: nil), image["/ColorSpace"]?.array?.first?.name != "/Indexed" else { return nil }
            if head.starts(with: [0, 0, 0, 0x0C, 0x6A, 0x50]) { return Original(data: data, ext: "jp2") }
            return head.starts(with: [0xFF, 0x4F]) ? Original(data: data, ext: "j2k") : nil
        }
        guard head.starts(with: [0xFF, 0xD8]), let info = jpeg(data), info.parts == 1 || info.parts == 3, plain(image["/Decode"], parts: info.parts) else { return nil }
        guard parts(of: image["/ColorSpace"]) == info.parts else { return nil }
        // RGB that isn't marked as such would be read with wrong colors outside the PDF.
        let transform = image["/DecodeParms"]?["/ColorTransform"]?.int ?? image["/DecodeParms"]?.array?.last?["/ColorTransform"]?.int
        if info.parts == 3, transform == 0, !info.marked { return nil }
        return Original(data: data, ext: "jpg")
    }
    /// The picture file as it was put in. The engine undoes all of a stream's filters or none, so what is wrapped around the picture comes off on a copy.
    private static func file(_ image: PDFObject) -> Data? {
        guard let raw = image.streamData(.raw) else { return nil }
        let outer = image.filters.dropLast(), d = image.document
        guard !outer.isEmpty else { return raw }
        let copy = d.newStream(raw)
        copy["/Filter"] = d.newArray(outer.map { d.newName($0) })
        if let settings = image["/DecodeParms"]?.array { copy["/DecodeParms"] = d.newArray(Array(settings.prefix(outer.count))) }
        return copy.streamData()
    }

    private static func plain(_ decode: PDFObject?, parts: Int?) -> Bool {
        guard let d = decode?.numbers, !d.isEmpty else { return true }
        return d.enumerated().allSatisfy { $0.element == ($0.offset % 2 == 0 ? 0 : 1) } && (parts == nil || d.count == 2 * (parts ?? 0))
    }
    /// How many values a color has, or nil for spaces a picture file can't express.
    private static func parts(of space: PDFObject?) -> Int? {
        guard let space else { return nil }
        switch space.name ?? space.array?.first?.name {
        case "/DeviceGray", "/CalGray", "/G": return 1
        case "/DeviceRGB", "/CalRGB", "/RGB": return 3
        case "/ICCBased": return space[1]["/N"]?.int
        default: return nil
        }
    }

    /// Reads the size and the number of colors from a JPEG's header.
    static func jpeg(_ data: Data) -> (width: Int, height: Int, parts: Int, marked: Bool)? {
        let b = [UInt8](data.prefix(1 << 20))
        var i = 2, marked = false
        while i + 9 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let m = b[i + 1]
            if m == 0xFF { i += 1; continue }
            if m == 0x01 || (0xD0...0xD8).contains(m) { i += 2; continue }
            if m == 0xDA || m == 0xD9 { return nil }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if m == 0xEE, i + 9 < b.count, b[(i + 4)..<(i + 9)].elementsEqual(Array("Adobe".utf8)) { marked = true }
            if (0xC0...0xCF).contains(m), m != 0xC4, m != 0xC8, m != 0xCC { return (Int(b[i + 7]) << 8 | Int(b[i + 8]), Int(b[i + 5]) << 8 | Int(b[i + 6]), Int(b[i + 9]), marked) }
            i += 2 + max(2, length)
        }
        return nil
    }

    static func size(_ p: ExportPicture) -> (width: Int, height: Int) {
        if let o = p.object { return (o["/Width"]?.int ?? 0, o["/Height"]?.int ?? 0) }
        let d = p.inline?.operands.first
        func n(_ long: String, _ short: String) -> Int { Int(exactly: (d?[long]?.number ?? d?[short]?.number ?? 0).rounded()) ?? 0 }
        return (n("Width", "W"), n("Height", "H"))
    }

    /// True if parts of the picture may be see-through.
    static func isClear(_ p: ExportPicture) -> Bool {
        guard let o = p.object else { return p.isMask }
        return p.isMask || o["/SMask"]?.isStream == true || o["/Mask"]?.isStream == true || o["/Mask"]?.isArray == true || (o["/SMaskInData"]?.int ?? 0) != 0
    }

    /// A one-page PDF that shows only this picture, one point for every `unit` pixels.
    static func sheet(_ p: ExportPicture, page: ExportPage, in document: QPDFDocument) throws -> (data: Data, unit: Double)? {
        let size = size(p)
        guard size.width > 0, size.height > 0 else { return nil }
        // Pages have a largest size, pictures don't.
        let unit = max(1, Double(max(size.width, size.height)) / 14_000)
        let w = Double(size.width) / unit, h = Double(size.height) / unit
        let out = QPDFDocument()
        let resources = out.newDictionary()
        let n = PDFNumber.text
        var content = Data("q ".utf8)
        if p.isMask, let c = p.color, let v = UInt32(c.dropFirst(), radix: 16) {
            content.append(Data([v >> 16 & 255, v >> 8 & 255, v & 255].map { n(Double($0) / 255) }.joined(separator: " ").utf8))
            content.append(Data(" rg ".utf8))
        }
        content.append(Data("\(n(w)) 0 0 \(n(h)) 0 0 cm ".utf8))
        if let object = p.object {
            guard object.isIndirect else { return nil }
            let forms = out.newDictionary()
            forms.put("/Picture", out.copyForeign(object))
            resources.put("/XObject", forms)
            content.append(Data("/Picture Do".utf8))
        } else if let op = p.inline, page.streams.indices.contains(p.source.stream) {
            let stream = page.streams[p.source.stream]
            let start = stream.data.startIndex
            guard op.end <= stream.data.count else { return nil }
            content.append(stream.data[(start + op.start)..<(start + op.end)])
            // Inline pictures can use the color spaces of whatever they stand in.
            let around = stream.form?["/Resources"] ?? document.page(page.layout.index).inherited("/Resources")
            if let spaces = around?["/ColorSpace"], spaces.isDictionary {
                let copy = out.newDictionary()
                for k in spaces.keys {
                    guard let v = spaces[k] else { continue }
                    if v.isIndirect { copy.put(k, out.copyForeign(v)) } else if v.isName { copy.put(k, out.newName(v.name ?? "/DeviceRGB")) } else { copy.put(k, out.copyForeign(document.makeIndirect(v))) }
                }
                resources.put("/ColorSpace", copy)
            }
        } else { return nil }
        content.append(Data("\nQ".utf8))
        guard let pages = out.root["/Pages"] else { return nil }
        let sheet = out.newDictionary()
        sheet.put("/Type", out.newName("/Page"))
        sheet.put("/Parent", pages)
        sheet.put("/MediaBox", out.newArray(numbers: [0, 0, w, h]))
        sheet.put("/Resources", resources)
        sheet.put("/Contents", out.makeIndirect(out.newStream(content)))
        pages.put("/Kids", out.newArray([out.makeIndirect(sheet)]))
        pages.put("/Count", out.newInt(1))
        return (try out.write(), unit)
    }
}

/// Gets a document ready for reading and drawing: notes and form fields become part of the page.
enum ExportPrepare {
    /// Returns whether the pages changed, and letters in form fields that couldn't be drawn.
    @discardableResult static func flatten(_ document: QPDFDocument) throws -> (changed: Bool, missingLetters: String) {
        var any = false
        for n in 0..<document.pageCount {
            guard let list = document.page(n)["/Annots"], list.isArray else { continue }
            for i in (0..<list.count).reversed() {
                let a = list[i], flags = a["/F"]?.int ?? 0
                // Hidden things must stay hidden, and notes that pop up aren't part of the page.
                if !a.isDictionary || flags & (2 | 32) != 0 || a["/Subtype"]?.name == "/Popup" { list.remove(at: i); continue }
                if a["/Subtype"]?.name != "/Link" { any = true; if a["/AP"] == nil { ExportAppearance.add(to: a, in: document) } }
            }
        }
        guard any else { return (false, "") }
        let missing = try EditSupport.drawFields(document)
        try document.flattenAnnotations()
        return (true, missing)
    }
}
