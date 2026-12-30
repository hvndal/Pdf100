import Foundation

/// Adds a signature to a file without touching a byte of what is there, so earlier signatures stay valid.
public struct SignatureSlot {
    public enum Problem: Error, Equatable {
        /// An earlier signature forbids changes.
        case notAllowed
        /// The file's structure is damaged or unusual, so nothing can be appended to it.
        case cantAppend
        case encrypted
        case tooLarge
    }
    /// The whole file, with room left for the signature.
    public private(set) var file: Data
    public let byteRange: [Int]
    private let hole: Range<Int>

    /// The bytes the signature covers: everything but the hole.
    public var signedBytes: Data { file[0..<byteRange[1]] + file[byteRange[2]..<(byteRange[2] + byteRange[3])] }

    /// - Parameters:
    ///   - document: The same file, opened and not changed yet. It is changed in memory and must not be used afterwards.
    ///   - room: Bytes to keep free for the signature.
    public init(original: Data, document: QPDFDocument, name: String, reason: String, date: Date = Date(), room: Int) throws {
        guard !document.isEncrypted else { throw Problem.encrypted }
        if let p = document.root["/Perms"]?["/DocMDP"]?["/Reference"]?.array?.first?["/TransformParams"], p["/P"]?.int == 1 { throw Problem.notAllowed }
        guard original.starts(with: Array("%PDF-".utf8)), document.takeWarnings().isEmpty, document.root.isIndirect, document.pageCount > 0, document.page(0).isIndirect,
              let previous = SignatureSlot.lastTable(original), let size = document.trailer["/Size"]?.int else { throw Problem.cantAppend }

        let page = document.page(0), root = document.root
        let field = size, signature = size + 1
        var objects: [(id: Int, generation: Int, body: String)] = []
        let names = Set(PDFForm(document).fields.map(\.name))
        var n = 1
        while names.contains("Signature\(n)") { n += 1 }

        func text(_ s: String) -> String { document.newString(s).syntax }
        /// An array's items as references, or as they are if they are written in place.
        func items(_ a: PDFObject?) -> [String] { (a?.array ?? []).map { $0.isIndirect ? "\($0.objectID) \($0.generation) R" : $0.syntax } }
        func dictionary(_ d: PDFObject?, _ changes: [String: String]) -> String {
            var out = "<<"
            for key in d?.keys ?? [] where changes[key] == nil {
                guard let v = d?[key] else { continue }
                out += " \(ContentValue.escape(name: key)) " + (v.isIndirect ? "\(v.objectID) \(v.generation) R" : v.syntax)
            }
            for (k, v) in changes.sorted(by: { $0.key < $1.key }) { out += " \(k) \(v)" }
            return out + " >>"
        }
        let pageReference = "\(page.objectID) \(page.generation) R"
        objects.append((page.objectID, page.generation, dictionary(page, ["/Annots": "[" + (items(page["/Annots"]) + ["\(field) 0 R"]).joined(separator: " ") + "]"])))
        let form = root["/AcroForm"]
        let formText = dictionary(form, ["/Fields": "[" + (items(form?["/Fields"]) + ["\(field) 0 R"]).joined(separator: " ") + "]", "/SigFlags": "3"])
        if let form, form.isIndirect { objects.append((form.objectID, form.generation, formText)) } else { objects.append((root.objectID, root.generation, dictionary(root, ["/AcroForm": formText]))) }
        objects.append((field, 0, "<< /Type /Annot /Subtype /Widget /FT /Sig /T \(text("Signature\(n)")) /F 132 /Rect [0 0 0 0] /P \(pageReference) /V \(signature) 0 R >>"))
        let range = String(repeating: " ", count: 44)
        var sig = "<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /ETSI.CAdES.detached /ByteRange [\(range)] /Contents <\(String(repeating: "0", count: room * 2))> /M \(text(PDFDate.text(date)))"
        if !name.isEmpty { sig += " /Name \(text(name))" }
        if !reason.isEmpty { sig += " /Reason \(text(reason))" }
        objects.append((signature, 0, sig + " >>"))

        var out = original
        if out.last != 10 { out.append(10) }
        var places: [(id: Int, generation: Int, offset: Int)] = [], start = 0
        for o in objects {
            places.append((o.id, o.generation, out.count))
            if o.id == signature { start = out.count }
            out.append(contentsOf: Array("\(o.id) \(o.generation) obj\n\(o.body)\nendobj\n".utf8))
        }
        try document.check()
        // The new table has the same form as the last one; readers don't accept a mix.
        var keep = ""
        for key in ["/Info", "/ID"] { if let v = document.trailer[key] { keep += " \(key) " + (v.isIndirect ? "\(v.objectID) \(v.generation) R" : v.syntax) } }
        let common = "/Root \(root.objectID) \(root.generation) R /Prev \(previous.offset)" + keep
        let table = out.count
        if previous.isStream {
            places.append((size + 2, 0, table))
            places.sort { $0.id < $1.id }
            var rows: [UInt8] = []
            for p in places { rows += [1] + (0..<5).reversed().map { UInt8(p.offset >> (8 * $0) & 255) } + [UInt8(p.generation >> 8 & 255), UInt8(p.generation & 255)] }
            let index = places.map { "\($0.id) 1" }.joined(separator: " ")
            out.append(contentsOf: Array("\(size + 2) 0 obj\n<< /Type /XRef /Size \(size + 3) /W [1 5 2] /Index [\(index)] /Length \(rows.count) \(common) >>\nstream\n".utf8))
            out.append(contentsOf: rows)
            out.append(contentsOf: Array("\nendstream\nendobj\n".utf8))
        } else {
            places.sort { $0.id < $1.id }
            func pad(_ v: Int, _ n: Int) -> String { let s = String(v); return String(repeating: "0", count: max(0, n - s.count)) + s }
            var text = "xref\n0 0\n"
            for p in places { text += "\(p.id) 1\n\(pad(p.offset, 10)) \(pad(p.generation, 5)) n \n" }
            out.append(contentsOf: Array((text + "trailer\n<< /Size \(size + 2) \(common) >>\n").utf8))
        }
        out.append(contentsOf: Array("startxref\n\(table)\n%%EOF\n".utf8))

        // Fill in where the hole is, now that everything has its place.
        let bytes = [UInt8](out[start..<min(out.count, start + 4096)])
        guard let c = FontProgram.find("/Contents <", in: bytes, from: 0), let r = FontProgram.find("/ByteRange [", in: bytes, from: 0) else { throw Problem.cantAppend }
        let open = start + c + 10, close = open + room * 2 + 2
        byteRange = [0, open, close, out.count - close]
        let written = Array(byteRange.map(String.init).joined(separator: " ").utf8)
        guard written.count <= 44 else { throw Problem.tooLarge }
        out.replaceSubrange((start + r + 12)..<(start + r + 12 + written.count), with: written)
        hole = (open + 1)..<(close - 1)
        file = out
    }

    /// Puts the finished signature in its place.
    public mutating func insert(_ signature: Data) throws {
        guard signature.count * 2 <= hole.count else { throw Problem.tooLarge }
        let digits = Array("0123456789ABCDEF".utf8)
        let hex = signature.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }
        file.replaceSubrange(hole.lowerBound..<(hole.lowerBound + hex.count), with: hex)
    }

    /// Where the newest cross-reference table is and which kind it is.
    static func lastTable(_ data: Data) -> (offset: Int, isStream: Bool)? {
        let tail = [UInt8](data.suffix(2048))
        var found: Int?, from = 0
        while let k = FontProgram.find("startxref", in: tail, from: from) { found = k; from = k + 9 }
        guard var i = found.map({ $0 + 9 }) else { return nil }
        while i < tail.count, ContentLexer.isSpace(tail[i]) { i += 1 }
        var v = 0, digits = 0
        while i < tail.count, tail[i] >= 48, tail[i] <= 57, digits < 12 { v = v * 10 + Int(tail[i] - 48); i += 1; digits += 1 }
        guard digits > 0, v >= 0, v < data.count else { return nil }
        let head = data[(data.startIndex + v)...].prefix(4)
        if head.elementsEqual(Array("xref".utf8)) { return (v, false) }
        return head.first.map { $0 >= 48 && $0 <= 57 } == true ? (v, true) : nil
    }
}

/// A signature found in a file.
public struct StoredSignature: Sendable {
    public let field: String
    public let byteRange: [Int]
    /// The signature itself, without padding.
    public let contents: Data
    public let format: String
    public let name, reason, location, contact: String?
    public let date: Date?
    /// True if the ranges start at the first byte and leave out nothing but the signature.
    public let isWellFormed: Bool
    /// The file's length when this was signed.
    public var end: Int { byteRange.count >= 4 ? byteRange[byteRange.count - 2] + byteRange[byteRange.count - 1] : 0 }
    public func signedBytes(of file: Data) -> Data {
        var out = Data()
        for i in stride(from: 0, to: byteRange.count - 1, by: 2) { out += file[(file.startIndex + byteRange[i])..<(file.startIndex + byteRange[i] + byteRange[i + 1])] }
        return out
    }

    /// All signatures, oldest first.
    public static func all(in doc: QPDFDocument, file: Data) -> [StoredSignature] {
        var out: [StoredSignature] = [], seen: Set<Int> = []
        var stack = doc.root["/AcroForm"]?["/Fields"]?.array ?? []
        for p in 0..<doc.pageCount { stack += (doc.page(p)["/Annots"]?.array ?? []).filter { $0["/FT"]?.name == "/Sig" } }
        while let f = stack.popLast(), seen.count < 100_000 {
            guard f.isDictionary, !f.isIndirect || seen.insert(f.objectID).inserted else { continue }
            stack += f["/Kids"]?.array ?? []
            guard f.inherited("/FT")?.name == "/Sig", let v = f["/V"], v.isDictionary, let numbers = v["/ByteRange"]?.numbers, numbers.count >= 4, numbers.count % 2 == 0 else { continue }
            let range = numbers.compactMap(\.whole)
            guard range.count == numbers.count else { continue }
            let inside = range.enumerated().allSatisfy { i, n in n >= 0 && n <= file.count && (i % 2 == 0 || range[i - 1] <= file.count - n) }
            guard inside else { continue }
            var well = range.count == 4 && range[0] == 0 && range[2] > range[1]
            var bytes = v["/Contents"]?.bytes ?? Data()
            if well {
                // What the ranges leave out must be exactly the signature, or something could hide there.
                let gap = file[(file.startIndex + range[1])..<(file.startIndex + range[2])]
                well = gap.first == 60 && gap.last == 62 && gap.dropFirst().dropLast().allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 | 32 >= 97 && $0 | 32 <= 102) || ContentLexer.isSpace($0) }
                if well { var l = ContentLexer(Array(gap) + Array(" x".utf8)); if case let .string(s)? = l.next()?.operands.first { bytes = Data(s) } }
            }
            out.append(StoredSignature(field: PDFForm.name(f), byteRange: range, contents: trimmed(bytes), format: String(v["/SubFilter"]?.name?.dropFirst() ?? ""), name: v["/Name"]?.string, reason: v["/Reason"]?.string,
                                       location: v["/Location"]?.string, contact: v["/ContactInfo"]?.string, date: v["/M"]?.string.flatMap(PDFDate.date), isWellFormed: well))
        }
        return out.sorted { $0.end < $1.end }
    }
    /// Cuts the zeros that fill the reserved room.
    private static func trimmed(_ d: Data) -> Data {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0x30, b[1] > 128, b[1] < 133 else { return d }
        let n = Int(b[1]) - 128
        guard b.count >= 2 + n else { return d }
        let length = b[2..<(2 + n)].reduce(0) { $0 << 8 | Int($1) }
        return 2 + n + length <= b.count ? Data(b[0..<(2 + n + length)]) : d
    }
}
