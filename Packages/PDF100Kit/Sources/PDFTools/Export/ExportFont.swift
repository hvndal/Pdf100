import Foundation
import QPDFKit

/// A table from character codes to text or glyph numbers.
struct ExportCMap {
    struct Range { var low, high: UInt32; var text: [UInt16]?; var number: Int }
    /// Valid code lengths, with the codes they cover.
    var spaces: [(length: Int, low: UInt32, high: UInt32)] = []
    var single: [UInt32: String] = [:]
    var ranges: [Range] = []
    var numbers: [UInt32: Int] = [:]
    var numberRanges: [Range] = []
    var vertical = false
    var identity = false
    /// For the Asian character sets known by name, how to read their bytes.
    var decoder: String.Encoding?
    var utf16 = false

    static func parse(_ data: Data) -> ExportCMap {
        var map = ExportCMap()
        func value(_ s: [UInt8]) -> UInt32 { s.suffix(4).reduce(0) { $0 << 8 | UInt32($1) } }
        func units(_ s: [UInt8]) -> [UInt16] { s.count == 1 ? [UInt16(s[0])] : stride(from: 0, to: s.count - 1, by: 2).map { UInt16(s[$0]) << 8 | UInt16(s[$0 + 1]) } }
        func text(_ u: [UInt16]) -> String { String(decoding: u, as: UTF16.self) }
        for op in ExportLexer.ops(data) {
            let o = op.operands
            switch op.name {
            case "endcodespacerange":
                for n in stride(from: 0, to: o.count - 1, by: 2) {
                    if let a = o[n].string, let b = o[n + 1].string, !a.isEmpty, a.count <= 4 { map.spaces.append((a.count, value(a), value(b))) }
                }
            case "endbfchar":
                for n in stride(from: 0, to: o.count - 1, by: 2) {
                    guard let a = o[n].string else { continue }
                    if let b = o[n + 1].string { map.single[value(a)] = text(units(b)) } else if let g = o[n + 1].name { map.single[value(a)] = ExportEncodings.text(glyph: g) }
                }
            case "endbfrange":
                for n in stride(from: 0, to: o.count - 2, by: 3) {
                    guard let a = o[n].string, let b = o[n + 1].string else { continue }
                    let low = value(a), high = value(b)
                    guard high >= low, high - low <= 0xFFFF else { continue }
                    if let t = o[n + 2].string { map.ranges.append(Range(low: low, high: high, text: units(t), number: 0)) }
                    if let list = o[n + 2].array { for (k, v) in list.enumerated() where UInt32(k) <= high - low { if let s = v.string { map.single[low + UInt32(k)] = text(units(s)) } } }
                }
            case "endcidchar":
                for n in stride(from: 0, to: o.count - 1, by: 2) { if let a = o[n].string, let v = o[n + 1].number, (0...65_535).contains(v) { map.numbers[value(a)] = Int(v) } }
            case "endcidrange":
                for n in stride(from: 0, to: o.count - 2, by: 3) {
                    if let a = o[n].string, let b = o[n + 1].string, let v = o[n + 2].number, (0...65_535).contains(v), value(b) >= value(a) { map.numberRanges.append(Range(low: value(a), high: value(b), text: nil, number: Int(v))) }
                }
            case "def": if o.count >= 2, o[o.count - 2].name == "WMode", o[o.count - 1].number == 1 { map.vertical = true }
            default: break
            }
        }
        map.ranges.sort { $0.low < $1.low }
        map.numberRanges.sort { $0.low < $1.low }
        return map
    }

    static func named(_ name: String) -> ExportCMap {
        var map = ExportCMap()
        map.vertical = name.hasSuffix("-V") || name == "V"
        func apple(_ v: UInt) -> String.Encoding { String.Encoding(rawValue: 0x8000_0000 | v) }
        if name.hasPrefix("Identity") { map.identity = true }
        else if name.contains("UTF16") || name.contains("UCS2") { map.utf16 = true }
        else if name.contains("RKSJ") { map.decoder = .shiftJIS }
        else if name.hasPrefix("GBK") || name.hasPrefix("GB-EUC") || name.hasPrefix("GBpc") { map.decoder = apple(0x0632) }
        else if name.hasPrefix("KSCms") || name.hasPrefix("KSC-EUC") || name.hasPrefix("KSCpc") { map.decoder = apple(0x0422) }
        else if name.contains("B5") { map.decoder = apple(0x0A03) }
        else if name.hasPrefix("EUC") { map.decoder = .japaneseEUC }
        else { map.identity = true }
        return map
    }

    private static func find(_ r: [Range], _ code: UInt32) -> Range? {
        var lo = 0, hi = r.count - 1, at: Int?
        while lo <= hi { let m = (lo + hi) / 2; if r[m].low <= code { at = m; lo = m + 1 } else { hi = m - 1 } }
        guard var n = at else { return nil }
        // Ranges may overlap, so look back a little.
        for _ in 0..<8 { if code <= r[n].high { return r[n] }; if n == 0 { return nil }; n -= 1 }
        return nil
    }
    func text(_ code: UInt32) -> String? {
        if let s = single[code] { return s }
        guard let r = Self.find(ranges, code), var u = r.text, let last = u.last else { return nil }
        u[u.count - 1] = last &+ UInt16(truncatingIfNeeded: code - r.low)
        return String(decoding: u, as: UTF16.self)
    }
    func number(_ code: UInt32) -> Int? {
        if let n = numbers[code] { return n }
        return Self.find(numberRanges, code).map { $0.number + Int(code - $0.low) }
    }
    /// Length of the code starting here.
    func length(_ s: [UInt8], at i: Int) -> Int {
        if identity || utf16 { return min(2, s.count - i) }
        if let decoder {
            let b = s[i]
            let lead: Bool
            if decoder == .shiftJIS { lead = (0x81...0x9F).contains(b) || (0xE0...0xFC).contains(b) } else { lead = b >= 0x81 }
            return lead ? min(2, s.count - i) : 1
        }
        guard !spaces.isEmpty else { return min(2, s.count - i) }
        for n in 1...4 where i + n <= s.count {
            var v: UInt32 = 0
            for k in 0..<n { v = v << 8 | UInt32(s[i + k]) }
            if spaces.contains(where: { r in
                r.length == n && (0..<n).allSatisfy { k in
                    let shift = UInt32(8 * (n - 1 - k)); let x = v >> shift & 255
                    return x >= r.low >> shift & 255 && x <= r.high >> shift & 255
                }
            }) { return n }
        }
        return min(spaces.map(\.length).min() ?? 1, s.count - i)
    }
}

/// How one font of a PDF turns codes into letters and widths.
final class ExportFont {
    struct Glyph { var text: String; var width: Double; var isSpaceCode: Bool; var known: Bool; var length: Int; var code: UInt32; var vertical: Double = -1; var originX: Double = 0; var originY: Double = 0.88 }

    let object: PDFObject
    let subtype: String
    /// Name as it is in the file.
    let baseName: String
    let family: String
    let bold: Bool
    let italic: Bool
    let embedded: Bool
    let ascent, descent: Double
    /// Glyph space to text space, which only matters for fonts made of drawings.
    private(set) var matrix = PDFMatrix(0.001, 0, 0, 0.001, 0, 0)
    private(set) var vertical = false
    /// Fonts made of drawings have their own units. This turns their nominal size into the size letters appear to have.
    private(set) var emScale = 1.0
    private var texts = [String?](repeating: nil, count: 256)
    private var widths: [Double] = []
    private var cidWidths: [Int: Double] = [:]
    private var cidRanges: [(Int, Int, Double)] = []
    private var defaultWidth = 1000.0
    private var cmap: ExportCMap?
    private var toUnicode: ExportCMap?
    private var toCID: ExportCMap?
    private var fromGlyph: [Int: String] = [:]
    private var cidToGlyph: [UInt8]?
    private var verticalWidths: [Int: (w: Double, x: Double, y: Double)] = [:]
    private var defaultVertical = (y: 0.88, w: -1.0)
    private var cache: [UInt32: Glyph] = [:]
    var isType0: Bool { subtype == "/Type0" }
    var isType3: Bool { subtype == "/Type3" }

    init(_ font: PDFObject) {
        object = font
        subtype = font["/Subtype"]?.name ?? "/Type1"
        let inner = subtype == "/Type0" ? font["/DescendantFonts"]?.array?.first ?? font : font
        let descriptor = inner["/FontDescriptor"]
        let raw = String((font["/BaseFont"]?.name ?? inner["/BaseFont"]?.name ?? descriptor?["/FontName"]?.name ?? "").dropFirst())
        baseName = raw
        let look = ExportFont.look(raw)
        family = look.family
        let flags = descriptor?["/Flags"]?.int ?? 0
        bold = look.bold || flags & 262_144 != 0 || (descriptor?["/FontWeight"]?.double ?? 0) >= 600 && !look.regular
        italic = look.italic || (flags & 64 != 0 && descriptor?["/ItalicAngle"]?.double ?? 0 != 0)
        let program = ["/FontFile", "/FontFile2", "/FontFile3"].compactMap { k in descriptor?[k].map { (k, $0) } }.first { $0.1.isStream }
        embedded = program != nil || subtype == "/Type3"
        func sane(_ v: Double?, _ range: ClosedRange<Double>, _ other: Double) -> Double { v.map { abs($0) / 1000 }.flatMap { range.contains($0) ? $0 : nil } ?? other }
        ascent = sane(descriptor?["/Ascent"]?.double, 0.6...0.95, 0.76)
        descent = sane(descriptor?["/Descent"]?.double, 0.12...0.32, 0.22)
        if let t = font["/ToUnicode"] {
            if let d = t.streamData() { toUnicode = .parse(d) } else if t.name?.hasPrefix("/Identity") == true { var m = ExportCMap(); m.utf16 = true; toUnicode = m }
        }
        if subtype == "/Type0" { loadComposite(font, inner, program?.1) } else { loadSimple(font, descriptor, program) }
    }

    // MARK: Fonts with one byte per letter

    private func loadSimple(_ font: PDFObject, _ descriptor: PDFObject?, _ program: (String, PDFObject)?) {
        let lower = baseName.lowercased()
        let symbolic = (descriptor?["/Flags"]?.int ?? 0) & 4 != 0
        let encoding = font["/Encoding"]
        let named = encoding?.name ?? encoding?["/BaseEncoding"]?.name
        var base: [String]
        switch named {
        case "/WinAnsiEncoding": base = ExportEncodings.winAnsi
        case "/MacRomanEncoding": base = ExportEncodings.macRoman
        default:
            if lower.contains("dingbat") { base = ExportEncodings.dingbats }
            else if lower.hasSuffix("symbol") || lower.hasPrefix("symbol") || lower.contains("+symbol") { base = ExportEncodings.symbol }
            else if subtype == "/TrueType" { base = ExportEncodings.winAnsi }
            else { base = ExportEncodings.standard }
        }
        if subtype == "/Type3" { base = [String](repeating: "", count: 256) }
        texts = base.map { $0.isEmpty ? nil : $0 }
        // The font's own table wins where the PDF doesn't name an encoding.
        if named == nil, let (key, stream) = program, key != "/FontFile2", let data = stream.streamData() {
            let own = key == "/FontFile" ? ExportFontProgram.type1Encoding(data) : ExportFontProgram.cffEncoding(data)
            if !own.isEmpty { texts = (0..<256).map { own[$0].flatMap { ExportEncodings.text(glyph: $0) } } }
        }
        if named == nil, let (key, stream) = program, key == "/FontFile2", symbolic, toUnicode == nil, let data = stream.streamData() {
            let own = ExportFontProgram.trueTypeCodes(data)
            if !own.isEmpty { for (c, t) in own where c < 256 { texts[c] = t } }
        }
        // Subsets with made-up codes say so by having a letter table, even where that table has holes.
        if named == nil, symbolic, embedded, subtype == "/TrueType", toUnicode != nil { texts = [String?](repeating: nil, count: 256) }
        if let d = encoding?["/Differences"]?.array {
            var code = 0
            for item in d {
                if let n = item.int { code = n; continue }
                if let n = item.name, (0..<256).contains(code) {
                    let glyph = String(n.dropFirst())
                    // Names like "a73" only repeat the character code.
                    let digits = glyph.drop { $0.isLetter }
                    if (33..<127).contains(code), digits.count < glyph.count, Int(digits) == code { texts[code] = String(UnicodeScalar(UInt8(code))) } else { texts[code] = ExportEncodings.text(glyph: glyph) }
                }
                code += 1
            }
        }
        if subtype == "/Type3", let m = font["/FontMatrix"]?.numbers, m.count == 6 { matrix = PDFMatrix(m[0], m[1], m[2], m[3], m[4], m[5]) }
        if subtype == "/Type3", abs(matrix.d) < 0.0009 || abs(matrix.d) > 0.0011 {
            let all = (font["/Widths"]?.numbers ?? []).filter { $0 > 0 }
            let usual = all.isEmpty ? 0 : all.reduce(0, +) / Double(all.count)
            if let b = font["/FontBBox"]?.numbers, b.count == 4, abs(b[3] - b[1]) > 0.8 * usual, abs(b[3] - b[1]) < 12 * max(usual, 1) { emScale = abs((b[3] - b[1]) * matrix.d) * 0.85 }
            else if usual > 0 { emScale = abs(usual * matrix.a) / 0.5 }
            if emScale < 1e-6 { emScale = 1 }
        }
        let first = font["/FirstChar"]?.int ?? 0
        let missing = descriptor?["/MissingWidth"]?.double ?? 0
        widths = [Double](repeating: -1, count: 256)
        if let w = font["/Widths"]?.array { for (n, v) in w.enumerated() where (0..<256).contains(first + n) { widths[first + n] = v.double ?? missing } }
        for c in 0..<256 where widths[c] < 0 {
            let own = font.has("/Widths") ? nil : ExportEncodings.width(font: baseName, code: c, text: texts[c] ?? "")
            widths[c] = own ?? (font.has("/Widths") ? missing : missing > 0 ? missing : 500)
        }
    }

    // MARK: Fonts with several bytes per letter

    private func loadComposite(_ font: PDFObject, _ inner: PDFObject, _ program: PDFObject?) {
        let encoding = font["/Encoding"]
        if let n = encoding?.name { cmap = .named(String(n.dropFirst())) }
        else if let e = encoding, e.isStream, let d = e.streamData() {
            var m = ExportCMap.parse(d)
            if e["/WMode"]?.int == 1 { m.vertical = true }
            if let use = e["/UseCMap"]?.name, m.spaces.isEmpty { m.spaces = [(2, 0, 0xFFFF)]; m.vertical = m.vertical || use.hasSuffix("-V") }
            cmap = m
        } else { cmap = .named("Identity-H") }
        vertical = cmap?.vertical ?? false
        defaultWidth = inner["/DW"]?.double ?? 1000
        if let w = inner["/W"]?.array {
            var n = 0
            while n < w.count {
                guard let c = w[n].int, n + 1 < w.count else { break }
                if let list = w[n + 1].array { for (k, v) in list.enumerated() { cidWidths[c + k] = v.double ?? defaultWidth }; n += 2 }
                else if n + 2 < w.count, let last = w[n + 1].int, let v = w[n + 2].double {
                    if last - c < 512 { for k in c...max(c, last) { cidWidths[k] = v } } else { cidRanges.append((c, last, v)) }
                    n += 3
                } else { break }
            }
        }
        if vertical {
            if let d = inner["/DW2"]?.numbers, d.count == 2 { defaultVertical = (d[0] / 1000, d[1] / 1000) }
            if let w = inner["/W2"]?.array {
                var n = 0
                while n + 1 < w.count, let c = w[n].int {
                    if let l = w[n + 1].numbers { for k in 0..<(l.count / 3) { verticalWidths[c + k] = (l[3 * k] / 1000, l[3 * k + 1] / 1000, l[3 * k + 2] / 1000) }; n += 2 }
                    else if n + 4 < w.count, let last = w[n + 1].int, let a = w[n + 2].double, let x = w[n + 3].double, let y = w[n + 4].double {
                        for k in c...max(c, min(last, c + 70000)) { verticalWidths[k] = (a / 1000, x / 1000, y / 1000) }
                        n += 5
                    } else { break }
                }
            }
        }
        if let m = inner["/CIDToGIDMap"], m.isStream { cidToGlyph = m.streamData().map { [UInt8]($0) } }
        if toUnicode == nil, cmap?.utf16 != true, cmap?.decoder == nil, let data = program?.streamData() {
            fromGlyph = ExportFontProgram.trueTypeGlyphs(data)
        }
    }

    private func composite(_ code: UInt32, _ bytes: ArraySlice<UInt8>) -> Glyph {
        let cid: Int = cmap?.identity == true ? Int(code) : cmap?.number(code) ?? (cmap?.utf16 == true || cmap?.decoder != nil ? -1 : Int(code))
        var text = toUnicode.flatMap { $0.utf16 ? String(decoding: [UInt16(truncatingIfNeeded: code)], as: UTF16.self) : $0.text(code) }
        if text == nil || text == "\0" {
            if cmap?.utf16 == true { text = String(decoding: [UInt16(truncatingIfNeeded: code)], as: UTF16.self) }
            else if let d = cmap?.decoder { text = String(bytes: bytes, encoding: d) }
            else {
                var gid = cid
                if let m = cidToGlyph, cid >= 0, 2 * cid + 1 < m.count { gid = Int(m[2 * cid]) << 8 | Int(m[2 * cid + 1]) }
                text = fromGlyph[gid]
            }
        }
        var width = cidWidths[cid] ?? defaultWidth
        if cidWidths[cid] == nil, let r = cidRanges.first(where: { cid >= $0.0 && cid <= $0.1 }) { width = r.2 }
        if cid < 0, bytes.count == 1 || (text?.unicodeScalars.first?.value ?? 0x3000) < 0x250 { width = 500 }
        var g = Glyph(text: text ?? "\u{FFFD}", width: width / 1000, isSpaceCode: bytes.count == 1 && code == 32, known: text != nil, length: bytes.count, code: code)
        if vertical {
            let v = verticalWidths[cid] ?? (defaultVertical.w, width / 2000, defaultVertical.y)
            g.vertical = v.0; g.originX = v.1; g.originY = v.2
        }
        return g
    }

    func glyphs(_ s: [UInt8]) -> [Glyph] {
        var out: [Glyph] = []
        out.reserveCapacity(s.count)
        if !isType0 {
            for c in s {
                if let g = cache[UInt32(c)] { out.append(g); continue }
                var text = toUnicode?.text(UInt32(c))
                if text == nil || text == "\0" { text = texts[Int(c)] }
                let scale = isType3 ? 1 : 0.001
                let g = Glyph(text: text ?? "\u{FFFD}", width: widths[Int(c)] * scale, isSpaceCode: c == 32, known: text != nil, length: 1, code: UInt32(c))
                cache[UInt32(c)] = g
                out.append(g)
            }
            return out
        }
        guard let cmap else { return out }
        var i = 0
        while i < s.count {
            let n = max(1, cmap.length(s, at: i))
            var code: UInt32 = 0
            for k in 0..<n { code = code << 8 | UInt32(s[i + k]) }
            let key = code | UInt32(n) << 28
            if let g = cache[key] { out.append(g) } else {
                let g = composite(code, s[i..<(i + n)])
                cache[key] = g
                out.append(g)
            }
            i += n
        }
        return out
    }

    /// A table that tells other programs which letters were drawn with this font, for fonts that don't bring one.
    func letterTable() -> Data? {
        guard !object.has("/ToUnicode") else { return nil }
        let used = cache.values.filter { $0.known && !$0.text.isEmpty && $0.text != "\0" }.sorted { ($0.length, $0.code) < ($1.length, $1.code) }
        guard !used.isEmpty else { return nil }
        var out = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n"
        let lengths = Set(used.map(\.length)).sorted()
        out += "\(lengths.count) begincodespacerange\n" + lengths.map { "<\(String(repeating: "00", count: $0))> <\(String(repeating: "FF", count: $0))>\n" }.joined() + "endcodespacerange\n"
        for start in stride(from: 0, to: used.count, by: 100) {
            let part = used[start..<min(start + 100, used.count)]
            out += "\(part.count) beginbfchar\n"
            for g in part { out += "<" + String(format: "%0\(2 * g.length)X", g.code) + "> <" + CJKRadicals.fold(g.text).utf16.map { String(format: "%04X", $0) }.joined() + ">\n" }
            out += "endbfchar\n"
        }
        return Data((out + "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n").utf8)
    }

    // MARK: Names

    /// "ABCDEF+TimesNewRomanPS-BoldItalicMT" is Times New Roman, bold and italic.
    static func look(_ raw: String) -> (family: String, bold: Bool, italic: Bool, regular: Bool) {
        var name = raw
        if let plus = name.firstIndex(of: "+"), name.distance(from: name.startIndex, to: plus) == 6 { name = String(name[name.index(after: plus)...]) }
        let lower = name.lowercased()
        let tex = lower.hasPrefix("cm") || lower.hasPrefix("sf") && name.hasPrefix("SF")
        let bold = ["bold", "black", "heavy", "demi", "-bd", "_bd", ",b"].contains { lower.contains($0) } || (tex && (lower.hasPrefix("cmbx") || lower.hasPrefix("cmb1") || lower.hasPrefix("sfbx"))) || lower.contains("nimbusromno9l-medi") || lower.contains("nimbussanl-bold")
        let italic = ["italic", "oblique", "slanted", "-it", "kursiv", "ital"].contains { lower.contains($0) } || (tex && (lower.hasPrefix("cmti") || lower.hasPrefix("cmmi") || lower.hasPrefix("cmsl") || lower.hasPrefix("sfti")))
        let regular = lower.contains("regular") || lower.contains("light") || lower.contains("book")
        let known: [(String, String)] = [
            ("timesnewroman", "Times New Roman"), ("times", "Times New Roman"), ("nimbusrom", "Times New Roman"), ("arialnarrow", "Arial Narrow"), ("arialunicode", "Arial Unicode MS"), ("arial", "Arial"),
            ("helveticaneue", "Helvetica Neue"), ("helvetica", "Helvetica"), ("nimbussan", "Helvetica"), ("couriernew", "Courier New"), ("courier", "Courier New"), ("nimbusmon", "Courier New"),
            ("calibri", "Calibri"), ("cambria", "Cambria"), ("georgia", "Georgia"), ("verdana", "Verdana"), ("tahoma", "Tahoma"), ("trebuchet", "Trebuchet MS"), ("garamond", "Garamond"), ("palatino", "Palatino"),
            ("comicsans", "Comic Sans MS"), ("consolas", "Consolas"), ("menlo", "Menlo"), ("symbol", "Symbol"), ("zapfdingbats", "Zapf Dingbats"), ("wingdings", "Wingdings"),
            ("cmtt", "Courier New"), ("cmss", "Helvetica"), ("cmr", "Times New Roman"), ("cmbx", "Times New Roman"), ("cmti", "Times New Roman"), ("cmmi", "Times New Roman"), ("cmsl", "Times New Roman"), ("cmsy", "Times New Roman"), ("cmex", "Times New Roman"), ("cmcsc", "Times New Roman")]
        let packed = lower.filter { $0.isLetter }
        if let k = known.first(where: { packed.hasPrefix($0.0) }) { return (k.1, bold, italic, regular) }
        // "OpenSans-SemiBold" becomes "Open Sans".
        var family = String(name.prefix { $0 != "-" && $0 != "," })
        for tail in ["BoldItalic", "BoldItal", "Bold", "Italic", "Regular", "Oblique", "PSMT", "MT", "PS"] where family.hasSuffix(tail) && family.count > tail.count { family = String(family.dropLast(tail.count)) }
        var spaced = "", last: Character = " "
        for c in family {
            if c == "_" { spaced += " "; last = " "; continue }
            if c.isUppercase, last.isLowercase { spaced += " " }
            spaced.append(c); last = c
        }
        return (spaced.trimmingCharacters(in: .whitespaces), bold, italic, regular)
    }
}

/// Reads just enough of embedded fonts to learn which letters their glyphs are.
enum ExportFontProgram {
    static func type1Encoding(_ data: Data) -> [Int: String] {
        let head = String(decoding: data.prefix(20_000), as: UTF8.self)
        guard let from = head.range(of: "/Encoding") else { return [:] }
        let rest = head[from.upperBound...]
        if rest.prefix(40).contains("StandardEncoding") { return [:] }
        var out: [Int: String] = [:]
        let end = rest.range(of: "readonly def")?.lowerBound ?? rest.range(of: "currentdict")?.lowerBound ?? rest.endIndex
        let words = rest[..<end].split(whereSeparator: \.isWhitespace)
        for n in words.indices where words[n] == "dup" && n + 2 < words.count {
            if let c = Int(words[n + 1]), words[n + 2].hasPrefix("/"), (0..<256).contains(c) { out[c] = String(words[n + 2].dropFirst()) }
        }
        return out
    }

    private struct Bytes {
        let b: [UInt8]
        func u8(_ i: Int) -> Int { i >= 0 && i < b.count ? Int(b[i]) : 0 }
        func u16(_ i: Int) -> Int { u8(i) << 8 | u8(i + 1) }
        func u32(_ i: Int) -> Int { u16(i) << 16 | u16(i + 2) }
        func s16(_ i: Int) -> Int { let v = u16(i); return v > 32767 ? v - 65536 : v }
    }

    /// The tables of a TrueType or OpenType font that map characters to glyphs, turned around.
    private static func cmaps(_ d: Bytes) -> [(platform: Int, encoding: Int, map: [Int: Int])] {
        let count = d.u16(4)
        guard count < 200, let table = (0..<count).map({ 12 + 16 * $0 }).first(where: { d.u32($0) == 0x636D6170 }) else { return [] }
        let base = d.u32(table + 8)
        var out: [(Int, Int, [Int: Int])] = []
        for n in 0..<min(20, d.u16(base + 2)) {
            let at = base + 4 + 8 * n
            let sub = base + d.u32(at + 4)
            var map: [Int: Int] = [:]
            switch d.u16(sub) {
            case 0: for c in 0..<256 where d.u8(sub + 6 + c) != 0 { map[c] = d.u8(sub + 6 + c) }
            case 4:
                let segments = d.u16(sub + 6) / 2
                let ends = sub + 14, starts = ends + 2 * segments + 2, deltas = starts + 2 * segments, offsets = deltas + 2 * segments
                for s in 0..<segments {
                    let a = d.u16(starts + 2 * s), z = d.u16(ends + 2 * s), delta = d.u16(deltas + 2 * s), off = d.u16(offsets + 2 * s)
                    guard a <= z, a != 0xFFFF else { continue }
                    for c in a...z {
                        var g = off == 0 ? c + delta : d.u16(offsets + 2 * s + off + 2 * (c - a))
                        if off != 0, g != 0 { g += delta }
                        if g & 0xFFFF != 0 { map[c] = g & 0xFFFF }
                    }
                }
            case 6: for k in 0..<d.u16(sub + 8) { let g = d.u16(sub + 10 + 2 * k); if g != 0 { map[d.u16(sub + 6) + k] = g } }
            case 12:
                for k in 0..<min(100_000, d.u32(sub + 12)) {
                    let a = d.u32(sub + 16 + 12 * k), z = d.u32(sub + 20 + 12 * k), g = d.u32(sub + 24 + 12 * k)
                    guard z >= a, z - a < 70_000 else { break }
                    for c in a...z { map[c] = g + c - a }
                }
            default: break
            }
            out.append((d.u16(at), d.u16(at + 2), map))
        }
        return out
    }
    static func trueTypeGlyphs(_ data: Data) -> [Int: String] {
        let tables = cmaps(Bytes(b: [UInt8](data)))
        guard let t = tables.first(where: { $0.platform == 3 && $0.encoding == 10 }) ?? tables.first(where: { $0.platform == 3 && $0.encoding == 1 }) ?? tables.first(where: { $0.platform == 0 }) else { return [:] }
        var out: [Int: (Int, String)] = [:]
        for (c, g) in t.map {
            guard let s = Unicode.Scalar(UInt32(c)), !(0xE000...0xF8FF).contains(c) else { continue }
            // Several characters can share a glyph. The lowest is the everyday one.
            if let old = out[g], old.0 <= c, old.0 != 0xA0, old.0 != 0xAD { continue }
            out[g] = (c, String(s))
        }
        return out.mapValues(\.1)
    }
    /// Codes of a symbolic TrueType font, through the glyphs they share with its Unicode table.
    static func trueTypeCodes(_ data: Data) -> [Int: String] {
        let tables = cmaps(Bytes(b: [UInt8](data)))
        let names = trueTypeGlyphs(data)
        guard !names.isEmpty, let own = tables.first(where: { $0.platform == 3 && $0.encoding == 0 }) ?? tables.first(where: { $0.platform == 1 }) else { return [:] }
        var out: [Int: String] = [:]
        for (c, g) in own.map { if let t = names[g] { out[c & 0xFF] = t } }
        return out
    }

    /// Codes and glyph names of a compact font.
    static func cffEncoding(_ data: Data) -> [Int: String] {
        let d = Bytes(b: [UInt8](data))
        guard d.u8(0) == 1 else { return [:] }
        func index(_ at: Int) -> (items: [Range<Int>], end: Int) {
            let count = d.u16(at)
            if count == 0 { return ([], at + 2) }
            let size = d.u8(at + 2)
            guard (1...4).contains(size) else { return ([], at + 2) }
            func offset(_ n: Int) -> Int { (0..<size).reduce(0) { $0 << 8 | d.u8(at + 3 + n * size + $1) } }
            let base = at + 2 + (count + 1) * size
            var items: [Range<Int>] = []
            for n in 0..<count { let a = base + offset(n), b = base + offset(n + 1); if a <= b, b <= d.b.count { items.append(a..<b) } else { items.append(0..<0) } }
            return (items, base + offset(count))
        }
        let names = index(d.u8(2)), tops = index(names.end), strings = index(tops.end)
        guard let top = tops.items.first else { return [:] }
        var charset = 0, encoding = 0, chars = 0, stack: [Int] = [], i = top.lowerBound
        while i < top.upperBound {
            let b = d.u8(i)
            switch b {
            case 0...21:
                let op = b == 12 ? 1200 + d.u8(i + 1) : b
                i += b == 12 ? 2 : 1
                if op == 1230 { return [:] }
                if op == 15 { charset = stack.last ?? 0 }; if op == 16 { encoding = stack.last ?? 0 }; if op == 17 { chars = stack.last ?? 0 }
                stack = []
            case 28: stack.append(d.s16(i + 1)); i += 3
            case 29: stack.append(d.u32(i + 1)); i += 5
            case 30: i += 1; while i < top.upperBound, d.u8(i) & 15 != 15, d.u8(i) >> 4 != 15 { i += 1 }; i += 1; stack.append(0)
            case 32...246: stack.append(b - 139); i += 1
            case 247...250: stack.append((b - 247) * 256 + d.u8(i + 1) + 108); i += 2
            case 251...254: stack.append(-(b - 251) * 256 - d.u8(i + 1) - 108); i += 2
            default: i += 1
            }
        }
        guard encoding > 1, chars > 0, charset > 2 else { return [:] }
        let count = d.u16(chars)
        var sids = [0], at = charset + 1
        switch d.u8(charset) {
        case 0: while sids.count < count { sids.append(d.u16(at)); at += 2 }
        case 1, 2:
            let wide = d.u8(charset) == 2
            while sids.count < count, at < d.b.count { let first = d.u16(at), left = wide ? d.u16(at + 2) : d.u8(at + 2); for k in 0...left where sids.count < count { sids.append(first + k) }; at += wide ? 4 : 3 }
        default: return [:]
        }
        func name(_ glyph: Int) -> String? {
            guard sids.indices.contains(glyph) else { return nil }
            let sid = sids[glyph]
            if sid >= 391 { return strings.items.indices.contains(sid - 391) ? String(decoding: d.b[strings.items[sid - 391]], as: UTF8.self) : nil }
            return standardStrings.indices.contains(sid) ? standardStrings[sid] : nil
        }
        var out: [Int: String] = [:]
        let format = d.u8(encoding) & 127
        if format == 0 { for k in 0..<d.u8(encoding + 1) { out[d.u8(encoding + 2 + k)] = name(k + 1) } }
        else if format == 1 {
            var glyph = 1
            for k in 0..<d.u8(encoding + 1) { let first = d.u8(encoding + 2 + 2 * k), left = d.u8(encoding + 3 + 2 * k); for c in 0...left { out[first + c] = name(glyph); glyph += 1 } }
        }
        return out
    }
    /// The first strings every compact font can refer to by number.
    private static let standardStrings: [String] = """
    .notdef space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen period slash zero one two three four five six seven eight nine colon
    semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore quoteleft a b c d e f g h i j k l m n o p q r
    s t u v w x y z braceleft bar braceright asciitilde exclamdown cent sterling fraction yen florin section currency quotesingle quotedblleft guillemotleft guilsinglleft guilsinglright fi fl endash
    dagger daggerdbl periodcentered paragraph bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand questiondown grave acute circumflex tilde macron breve dotaccent
    dieresis ring cedilla hungarumlaut ogonek caron emdash AE ordfeminine Lslash Oslash OE ordmasculine ae dotlessi lslash oslash oe germandbls onesuperior logicalnot mu trademark Eth onehalf
    plusminus Thorn onequarter divide brokenbar degree thorn threequarters twosuperior registered minus eth multiply threesuperior copyright Aacute Acircumflex Adieresis Agrave Aring Atilde Ccedilla
    Eacute Ecircumflex Edieresis Egrave Iacute Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis Ograve Otilde Scaron Uacute Ucircumflex Udieresis Ugrave Yacute Ydieresis Zcaron aacute
    acircumflex adieresis agrave aring atilde ccedilla eacute ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde oacute ocircumflex odieresis ograve otilde scaron uacute
    ucircumflex udieresis ugrave yacute ydieresis zcaron exclamsmall Hungarumlautsmall dollaroldstyle dollarsuperior ampersandsmall Acutesmall parenleftsuperior parenrightsuperior twodotenleader
    onedotenleader zerooldstyle oneoldstyle twooldstyle threeoldstyle fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle eightoldstyle nineoldstyle commasuperior threequartersemdash periodsuperior
    questionsmall asuperior bsuperior centsuperior dsuperior esuperior isuperior lsuperior msuperior nsuperior osuperior rsuperior ssuperior tsuperior ff ffi ffl parenleftinferior parenrightinferior
    Circumflexsmall hyphensuperior Gravesmall Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall Ksmall Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall Usmall Vsmall
    Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall exclamdownsmall centoldstyle Lslashsmall Scaronsmall Zcaronsmall Dieresissmall Brevesmall Caronsmall Dotaccentsmall
    Macronsmall figuredash hypheninferior Ogoneksmall Ringsmall Cedillasmall questiondownsmall oneeighth threeeighths fiveeighths seveneighths onethird twothirds zerosuperior foursuperior fivesuperior
    sixsuperior sevensuperior eightsuperior ninesuperior zeroinferior oneinferior twoinferior threeinferior fourinferior fiveinferior sixinferior seveninferior eightinferior nineinferior centinferior
    dollarinferior periodinferior commainferior Agravesmall Aacutesmall Acircumflexsmall Atildesmall Adieresissmall Aringsmall AEsmall Ccedillasmall Egravesmall Eacutesmall Ecircumflexsmall
    Edieresissmall Igravesmall Iacutesmall Icircumflexsmall Idieresissmall Ethsmall Ntildesmall Ogravesmall Oacutesmall Ocircumflexsmall Otildesmall Odieresissmall OEsmall Oslashsmall Ugravesmall
    Uacutesmall Ucircumflexsmall Udieresissmall Yacutesmall Thornsmall Ydieresissmall
    """.split(whereSeparator: \.isWhitespace).map(String.init)
}
