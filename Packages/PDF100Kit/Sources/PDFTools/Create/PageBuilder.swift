import Foundation
import QPDFKit

/// Collects pages into one new PDF: pictures embedded as they are, and pages from other PDFs.
final class PageBuilder {
    private let document: QPDFDocument
    private(set) var count = 0

    init() throws { document = try QPDFDocument(data: Self.blankPage) }

    /// One empty page. It is the pattern every picture page is copied from, and is removed at the end.
    private static let blankPage: Data = {
        var text = "%PDF-1.7\n"
        var offsets: [Int] = []
        for body in ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> >>"] {
            offsets.append(text.utf8.count)
            text += "\(offsets.count) 0 obj\n\(body)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 4\n0000000000 65535 f \n"
        for o in offsets { text += String(repeating: "0", count: 10 - String(o).count) + "\(o) 00000 n \n" }
        text += "trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }()

    /// Adds a page that shows the JPEG exactly as stored. Turned photos are turned back by the page, not by recompressing them.
    func add(jpeg: Data, _ info: JPEGInfo, layout: ImageLayout) throws {
        let image = document.newStream(jpeg, filter: "/DCTDecode", parameters: info.isPlainRGB && !info.hasAdobeMarker ? document.newDictionary(["/ColorTransform": document.newInt(0)]) : nil)
        describe(image, width: info.width, height: info.height, bits: 8)
        let device = info.components == 1 ? "/DeviceGray" : info.components == 4 ? "/DeviceCMYK" : "/DeviceRGB"
        if let profile = info.profile {
            let stream = document.newStream(profile)
            stream["/N"] = document.newInt(info.components)
            stream["/Alternate"] = document.newName(device)
            image["/ColorSpace"] = document.newArray([document.newName("/ICCBased"), document.makeIndirect(stream)])
        } else {
            image["/ColorSpace"] = document.newName(device)
        }
        // Adobe programs store CMYK JPEGs upside down: 0 means full ink.
        if info.components == 4, info.hasAdobeMarker { image["/Decode"] = document.newArray([1, 0, 1, 0, 1, 0, 1, 0].map { document.newInt($0) }) }
        try addPage(image, layout: layout, orientation: info.orientation)
    }

    /// Adds a black and white page. Rows are packed eight pixels to a byte, 1 is white.
    func add(bits: Data, width: Int, height: Int, layout: ImageLayout) throws {
        let image = document.newStream(bits)
        describe(image, width: width, height: height, bits: 1)
        image["/ColorSpace"] = document.newName("/DeviceGray")
        try addPage(image, layout: layout, orientation: 1)
    }

    /// Adds every page of a finished PDF.
    func add(pdf: Data) throws {
        let other = try QPDFDocument(data: pdf)
        for n in 0..<other.pageCount { try document.insertPage(from: other, index: n) }
        count += other.pageCount
    }

    private func describe(_ image: PDFObject, width: Int, height: Int, bits: Int) {
        image["/Type"] = document.newName("/XObject")
        image["/Subtype"] = document.newName("/Image")
        image["/Width"] = document.newInt(width)
        image["/Height"] = document.newInt(height)
        image["/BitsPerComponent"] = document.newInt(bits)
    }

    private func addPage(_ image: PDFObject, layout: ImageLayout, orientation: Int) throws {
        try document.insertPage(from: document, index: 0)
        count += 1
        let page = document.page(count)
        page["/MediaBox"] = document.newArray(numbers: [0, 0, layout.pageWidth, layout.pageHeight])
        page["/Resources"] = document.newDictionary(["/XObject": document.newDictionary(["/Im0": document.makeIndirect(image)])])
        let place = Self.upright(orientation).then(PDFMatrix(layout.width, 0, 0, layout.height, layout.x, layout.y))
        page["/Contents"] = document.makeIndirect(document.newStream(Data("q\n\(place.operatorText)\n/Im0 Do\nQ\n".utf8)))
        try document.check()
    }

    /// Turns a picture stored with this EXIF orientation upright, inside the unit square.
    static func upright(_ orientation: Int) -> PDFMatrix {
        switch orientation {
        case 2: PDFMatrix(-1, 0, 0, 1, 1, 0)
        case 3: PDFMatrix(-1, 0, 0, -1, 1, 1)
        case 4: PDFMatrix(1, 0, 0, -1, 0, 1)
        case 5: PDFMatrix(0, -1, -1, 0, 1, 1)
        case 6: PDFMatrix(0, -1, 1, 0, 0, 1)
        case 7: PDFMatrix(0, 1, 1, 0, 0, 0)
        case 8: PDFMatrix(0, 1, -1, 0, 1, 0)
        default: .identity
        }
    }

    /// The finished document. Call once, after the last page.
    func finish(title: String) throws -> QPDFDocument {
        try document.removePage(0)
        document.setInfo("Title", title)
        document.setInfo("Creator", "PDF 100")
        return document
    }
}

/// Files stored inside a PDF, as mail programs do with attachments.
enum EmbeddedFiles {
    static func add(_ files: [(name: String, data: Data)], to document: QPDFDocument) throws {
        guard !files.isEmpty else { return }
        var used: Set<String> = []
        var entries: [(key: PDFObject, spec: PDFObject)] = []
        for file in files {
            let name = unique(file.name, &used)
            let stream = document.newStream(file.data)
            stream["/Type"] = document.newName("/EmbeddedFile")
            stream["/Params"] = document.newDictionary(["/Size": document.newInt(file.data.count)])
            let embedded = document.makeIndirect(stream)
            let spec = document.newDictionary([
                "/Type": document.newName("/Filespec"), "/F": document.newString(name), "/UF": document.newString(name),
                "/EF": document.newDictionary(["/F": embedded, "/UF": embedded]),
            ])
            entries.append((document.newString(name), document.makeIndirect(spec)))
        }
        // Readers look names up by their stored bytes, so that is the order the list has to have.
        entries.sort { ($0.key.bytes ?? Data()).lexicographicallyPrecedes($1.key.bytes ?? Data()) }
        let names = entries.flatMap { [$0.key, $0.spec] }
        let root = document.root
        let tree = root["/Names"] ?? document.newDictionary()
        tree["/EmbeddedFiles"] = document.makeIndirect(document.newDictionary(["/Names": document.newArray(names)]))
        root["/Names"] = tree
        root["/PageMode"] = document.newName("/UseAttachments")
        try document.check()
    }

    private static func unique(_ name: String, _ used: inout Set<String>) -> String {
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let first = clean.isEmpty ? "Attachment" : clean
        var candidate = first
        var n = 2
        while !used.insert(candidate.lowercased()).inserted {
            let ext = (first as NSString).pathExtension, base = (first as NSString).deletingPathExtension
            candidate = ext.isEmpty ? "\(first) \(n)" : "\(base) \(n).\(ext)"
            n += 1
        }
        return candidate
    }
}
