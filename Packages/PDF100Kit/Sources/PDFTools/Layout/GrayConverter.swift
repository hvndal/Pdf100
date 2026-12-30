import Foundation
import QPDFKit

/// Turns the colors of a page to gray without turning the page into a picture.
///
/// It only takes pages it fully understands: plain RGB and gray colors, palettes and ordinary pictures. For anything else
/// (press colors, gradients, patterns, blending) it changes nothing and says no, and the page becomes a gray picture instead.
final class GrayConverter {
    private struct Unsupported: Error {}
    private let doc: QPDFDocument
    /// Decodes a color JPEG and returns a gray one, or nil if it can't.
    private let grayJPEG: (Data) -> Data?
    /// Finished drawings by object number. Nil means "can't".
    private var forms: [Int: PDFObject?] = [:], images: [Int: PDFObject?] = [:]
    init(_ doc: QPDFDocument, grayJPEG: @escaping (Data) -> Data?) { self.doc = doc; self.grayJPEG = grayJPEG }

    /// True if the page is gray now.
    func convert(page index: Int) -> Bool {
        let page = doc.page(index)
        do {
            guard let content = page.pageContent else { return false }
            let made = try run(content, page.inherited("/Resources"), 0)
            // Notes and fields have small drawings and colors of their own. All are worked out before anything changes.
            var changes: [() -> Void] = []
            for a in page["/Annots"]?.array ?? [] where a.isDictionary { try annotation(a, &changes) }
            page["/Contents"] = doc.newStream(made.content); page["/Resources"] = made.resources
            if let g = page["/Group"] { page["/Group"] = grayGroup(g) }
            changes.forEach { $0() }
            return true
        } catch { return false }
    }

    private enum Space { case gray, rgb }
    /// What a color space is, if converting it is certain to be right.
    private func space(_ s: PDFObject?) throws -> Space {
        guard let s else { throw Unsupported() }
        switch s.name ?? (s.isArray ? s[0].name : nil) {
        case "/DeviceGray", "/G", "/CalGray": return .gray
        case "/DeviceRGB", "/RGB", "/CalRGB": return .rgb
        case "/ICCBased":
            let profile = s[1]
            if profile["/N"]?.int == 1 { return .gray }
            // Bytes 16 to 19 of a profile name its colors. Three channels could also be Lab.
            guard profile["/N"]?.int == 3, let d = profile.streamData(.full), d.count > 20, [UInt8](d)[16..<20].elementsEqual("RGB ".utf8) else { throw Unsupported() }
            return .rgb
        case "/Separation": if ["/Black", "/All"].contains(s[1].name) { return .gray }; throw Unsupported()
        default: throw Unsupported()
        }
    }
    private static func gray(_ v: [Double]) -> Double { min(1, max(0, v[0] * 0.299 + v[1] * 0.587 + v[2] * 0.114)) }

    private func run(_ data: Data, _ resources: PDFObject?, _ depth: Int) throws -> (content: Data, resources: PDFObject) {
        guard depth < 20 else { throw Unsupported() }
        let ops = PageOperators(data), spaces = resources?["/ColorSpace"]
        if let s = spaces, s.has("/DefaultRGB") || s.has("/DefaultCMYK") || s.has("/DefaultGray") { throw Unsupported() }
        var out = Data(), used: [String: PDFObject] = [:]
        var fill = Space.gray, stroke = Space.gray, stack: [(Space, Space)] = []
        func emit(_ s: String) { out.append(Data(s.utf8)); out.append(10) }
        func copy(_ c: PageOperators.Command) { out.append(contentsOf: ops.bytes[c.range]); out.append(10) }
        func tone(_ c: PageOperators.Command, _ word: String) throws {
            guard let n = ops.numbers(c), n.count == 3 else { throw Unsupported() }
            emit("\(PDFNumber.text(Self.gray(n))) \(word)")
        }
        func ink(_ c: PageOperators.Command, _ word: String) throws {
            // Black ink alone is plain gray. Mixed inks depend on the press.
            guard let n = ops.numbers(c), n.count == 4, n[0] == 0, n[1] == 0, n[2] == 0 else { throw Unsupported() }
            emit("\(PDFNumber.text(1 - min(1, max(0, n[3])))) \(word)")
        }
        func named(_ c: PageOperators.Command) throws -> Space {
            guard let r = c.values.last else { throw Unsupported() }
            let name = ops.text(r)
            return try ["/DeviceGray", "/DeviceRGB", "/G", "/RGB"].contains(name) ? space(doc.newName(name)) : space(spaces?[name])
        }
        try ops.each { c in
            switch c.name {
            case "q": stack.append((fill, stroke)); copy(c)
            case "Q": if let s = stack.popLast() { (fill, stroke) = s }; copy(c)
            case "rg": fill = .gray; try tone(c, "g")
            case "RG": stroke = .gray; try tone(c, "G")
            case "g": fill = .gray; copy(c)
            case "G": stroke = .gray; copy(c)
            case "k": fill = .gray; try ink(c, "g")
            case "K": stroke = .gray; try ink(c, "G")
            case "cs": fill = try named(c); if fill == .rgb { emit("0 g") } else { copy(c) }
            case "CS": stroke = try named(c); if stroke == .rgb { emit("0 G") } else { copy(c) }
            case "sc", "scn": if fill == .rgb { try tone(c, "g") } else { copy(c) }
            case "SC", "SCN": if stroke == .rgb { try tone(c, "G") } else { copy(c) }
            case "sh", "d0": throw Unsupported()
            case "gs":
                guard let r = c.values.last, let s = resources?["/ExtGState"]?[ops.text(r)] else { copy(c); return }
                let mode = s["/BM"].flatMap { $0.name ?? $0.array?.first?.name }
                if let mode, mode != "/Normal", mode != "/Compatible" { throw Unsupported() }
                if s.has("/TR") || s["/TR2"].map({ $0.name != "/Default" }) == true { throw Unsupported() }
                copy(c)
            case "BI":
                // Small pictures inside the content: only masks and gray ones pass.
                let head = String(decoding: ops.bytes[c.range].prefix(400), as: UTF8.self).components(separatedBy: "ID").first ?? ""
                let words = head.replacingOccurrences(of: "/", with: " /").split(whereSeparator: { " \n\r\t".contains($0) }).map(String.init)
                func value(_ keys: [String]) -> String? { words.firstIndex { keys.contains($0) }.flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil } }
                let isMask = value(["/IM", "/ImageMask"]) == "true", isGray = ["/G", "/DeviceGray"].contains(value(["/CS", "/ColorSpace"]) ?? "")
                guard isMask || isGray else { throw Unsupported() }
                copy(c)
            case "Do":
                guard let r = c.values.last, let x = resources?["/XObject"]?[ops.text(r)], x.isStream else { return }
                let name = ops.text(r)
                if used[name] == nil { used[name] = x["/Subtype"]?.name == "/Form" ? try form(x, resources, depth) : try image(x) }
                copy(c)
            default: copy(c)
            }
        }
        // Fonts whose letters are little drawings can bring colors with them.
        for k in resources?["/Font"]?.keys ?? [] {
            guard let f = resources?["/Font"]?[k], f["/Subtype"]?.name == "/Type3" else { continue }
            for g in f["/CharProcs"]?.keys ?? [] {
                guard let d = f["/CharProcs"]?[g]?.streamData(.full), String(decoding: d.prefix(200), as: UTF8.self).contains(" d1") else { throw Unsupported() }
            }
        }
        let kept = doc.newDictionary()
        for k in resources?.keys ?? [] where k != "/XObject" { kept[k] = resources?[k] }
        if !used.isEmpty {
            let x = doc.newDictionary()
            for (k, v) in used { x[k] = v }
            kept["/XObject"] = x
        }
        return (out, kept)
    }
    private func grayGroup(_ g: PDFObject) -> PDFObject {
        let copy = doc.newDictionary()
        for k in g.keys { copy[k] = g[k] }
        if copy.has("/CS") { copy["/CS"] = doc.newName("DeviceGray") }
        return copy
    }
    private func form(_ x: PDFObject, _ outer: PDFObject?, _ depth: Int) throws -> PDFObject {
        if x.objectID != 0, let known = forms[x.objectID] { guard let known else { throw Unsupported() }; return known }
        do {
            guard let data = x.streamData(.full) else { throw Unsupported() }
            let made = try run(data, x["/Resources"] ?? outer, depth + 1), new = doc.newStream(made.content)
            for k in x.keys where !["/Length", "/Filter", "/DecodeParms", "/Resources"].contains(k) { new[k] = x[k] }
            if let g = x["/Group"] { new["/Group"] = grayGroup(g) }
            new["/Resources"] = made.resources
            forms[x.objectID] = .some(new)
            return new
        } catch { forms[x.objectID] = .some(nil); throw error }
    }
    private func image(_ x: PDFObject) throws -> PDFObject {
        if x["/ImageMask"]?.bool == true { return x }
        if x.objectID != 0, let known = images[x.objectID] { guard let known else { throw Unsupported() }; return known }
        do {
            let new = try grayImage(x)
            images[x.objectID] = .some(new)
            return new
        } catch { images[x.objectID] = .some(nil); throw error }
    }
    private func grayImage(_ x: PDFObject) throws -> PDFObject {
        guard let cs = x["/ColorSpace"] else { throw Unsupported() } // JPEG 2000 may bring its own
        // A color that counts as transparent would no longer match.
        if x["/Mask"]?.isArray == true { throw Unsupported() }
        func rebuilt(_ data: Data, filter: String?, parameters: PDFObject?, space: PDFObject, drop: Set<String> = []) -> PDFObject {
            let new = doc.newStream(data, filter: filter, parameters: parameters)
            for k in x.keys where !["/Length", "/Filter", "/DecodeParms", "/ColorSpace"].contains(k) && !drop.contains(k) { new[k] = x[k] }
            new["/ColorSpace"] = space
            return new
        }
        if cs.isArray, cs[0].name == "/Indexed" {
            if try space(cs[1]) == .gray { return x }
            guard let table = cs[3].bytes ?? cs[3].streamData(.full), let raw = x.streamData(.raw) else { throw Unsupported() }
            let t = [UInt8](table)
            let gray = stride(from: 0, to: t.count - 2, by: 3).map { UInt8(ColorRecipe.luma(Int(t[$0]), Int(t[$0 + 1]), Int(t[$0 + 2]))) }
            let palette = doc.newArray([doc.newName("Indexed"), doc.newName("DeviceGray"), doc.newInt(min(cs[2].int ?? 255, max(0, gray.count - 1))), doc.newBytes(Data(gray))])
            let new = rebuilt(raw, filter: nil, parameters: nil, space: palette)
            new["/Filter"] = x["/Filter"]; new["/DecodeParms"] = x["/DecodeParms"]
            return new
        }
        if try space(cs) == .gray { return x }
        guard x["/Decode"] == nil else { throw Unsupported() }
        let gray = doc.newName("DeviceGray")
        if let last = x.filters.last, ["/DCTDecode", "/DCT"].contains(last) {
            guard x.filters.count == 1, let raw = x.streamData(.raw), let jpeg = grayJPEG(raw) else { throw Unsupported() }
            return rebuilt(jpeg, filter: "/DCTDecode", parameters: nil, space: gray)
        }
        guard x["/BitsPerComponent"]?.int == 8, let w = x["/Width"]?.int, let h = x["/Height"]?.int, w > 0, h > 0, w < 100_000, h < 100_000, let data = x.streamData(.full), data.count >= w * h * 3 else { throw Unsupported() }
        var out = Data(count: w * h)
        out.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
                for i in 0..<w * h { o[i] = UInt8(ColorRecipe.luma(Int(p[3 * i]), Int(p[3 * i + 1]), Int(p[3 * i + 2]))) }
            }
        }
        return rebuilt(out, filter: nil, parameters: nil, space: gray)
    }

    /// Works out the gray version of a note or field and adds the steps to put it in place.
    private func annotation(_ a: PDFObject, _ changes: inout [() -> Void]) throws {
        func colors(_ d: PDFObject, _ keys: [String], _ changes: inout [() -> Void]) throws {
            for k in keys {
                guard let n = d[k]?.numbers, n.count > 1 else { continue }
                guard n.count == 3 else { throw Unsupported() }
                let v = doc.newArray(numbers: [Self.gray(n)])
                changes.append { d[k] = v }
            }
        }
        try colors(a, ["/C", "/IC"], &changes)
        if let mk = a["/MK"] { try colors(mk, ["/BC", "/BG"], &changes) }
        if let style = a["/DA"]?.string {
            let made = try run(Data(style.utf8), nil, 0)
            let text = String(decoding: made.content, as: UTF8.self).split(separator: "\n").joined(separator: " ")
            if text != style { let v = doc.newString(text); changes.append { a["/DA"] = v } }
        }
        guard let ap = a["/AP"] else { return }
        for k in ap.keys {
            guard let entry = ap[k] else { continue }
            if entry.isStream { let new = try form(entry, nil, 0); changes.append { ap[k] = new } } else {
                for state in entry.keys { if let s = entry[state], s.isStream { let new = try form(s, nil, 0); changes.append { entry[state] = new } } }
            }
        }
    }
}
