import Foundation

/// Big endian reads that never run off the end.
struct FontBytes {
    let b: [UInt8]
    var count: Int { b.count }
    func u8(_ i: Int) -> Int { i >= 0 && i < b.count ? Int(b[i]) : 0 }
    func u16(_ i: Int) -> Int { u8(i) << 8 | u8(i + 1) }
    func i16(_ i: Int) -> Int { let v = u16(i); return v > 32767 ? v - 65536 : v }
    func u32(_ i: Int) -> Int { u16(i) << 16 | u16(i + 2) }
    func number(_ i: Int, size: Int) -> Int { var v = 0; for k in 0..<max(0, min(size, 7)) { v = v << 8 | u8(i + k) }; return v }
}

/// What an embedded font file really contains. Used to tell whether a letter can be shown, and to name codes that nothing else explains.
final class FontProgram {
    enum Kind { case trueType, cff, type1 }
    let kind: Kind
    /// Glyph names, for Type 1 and name-keyed CFF fonts.
    private(set) var glyphNames: Set<String> = []
    /// The font's own encoding, code to glyph name.
    private(set) var encoding: [Int: String] = [:]
    /// CIDs present in a CID-keyed CFF font.
    private(set) var cids: Set<Int>?
    private(set) var glyphCount = 0
    /// Unicode to glyph, from a TrueType Unicode table.
    private(set) var unicodeMap: [Int: Int] = [:]
    /// Code to glyph, from a symbol or Mac table.
    private(set) var symbolMap: [Int: Int] = [:]
    private(set) var macMap: [Int: Int] = [:]
    /// What the font says about itself. Nil if it says nothing.
    private(set) var isSerif: Bool?
    private var offsets: [Int] = []
    private var cffNames: [String] = []

    /// Reads /FontFile, /FontFile2 or /FontFile3 of a font descriptor.
    convenience init?(descriptor: PDFObject?) {
        guard let descriptor else { return nil }
        if let f = descriptor["/FontFile2"], let d = f.streamData() { self.init(sfnt: [UInt8](d)) } else if let f = descriptor["/FontFile3"], let d = f.streamData() {
            let bytes = [UInt8](d)
            if bytes.starts(with: Array("OTTO".utf8)) || bytes.starts(with: [0, 1, 0, 0]) { self.init(sfnt: bytes) } else { self.init(cff: bytes) }
        } else if let f = descriptor["/FontFile"], let d = f.streamData() { self.init(type1: [UInt8](d)) } else { return nil }
    }

    // MARK: TrueType and OpenType

    init?(sfnt bytes: [UInt8]) {
        let f = FontBytes(b: bytes)
        var start = 0
        if bytes.starts(with: Array("ttcf".utf8)) { start = f.u32(12) }
        let n = f.u16(start + 4)
        guard n > 0, n < 256 else { return nil }
        var tables: [String: (offset: Int, length: Int)] = [:]
        for i in 0..<n {
            let r = start + 12 + i * 16
            guard r + 16 <= bytes.count else { break }
            tables[String(decoding: bytes[r..<(r + 4)], as: UTF8.self)] = (f.u32(r + 8), f.u32(r + 12))
        }
        if let cff = tables["CFF "], cff.offset < bytes.count {
            kind = .cff
            guard parse(cff: Array(bytes[cff.offset..<min(bytes.count, cff.offset + cff.length)])) else { return nil }
        } else {
            kind = .trueType
            glyphCount = f.u16((tables["maxp"]?.offset ?? -100) + 4)
            if let loca = tables["loca"], let head = tables["head"] {
                let long = f.u16(head.offset + 50) == 1
                let entries = min(glyphCount + 1, loca.length / (long ? 4 : 2))
                offsets = (0..<max(0, entries)).map { long ? f.u32(loca.offset + $0 * 4) : f.u16(loca.offset + $0 * 2) * 2 }
            }
        }
        if let os2 = tables["OS/2"], os2.length >= 42 {
            // Family classes 1 to 5 and 7 have serifs, 8 has none. Otherwise the second number of the shape description tells.
            let family = f.u8(os2.offset + 30), shape = f.u8(os2.offset + 32) == 2 ? f.u8(os2.offset + 33) : 0
            if (1...5).contains(family) || family == 7 { isSerif = true } else if family == 8 { isSerif = false } else if shape > 1 { isSerif = shape < 11 }
        }
        if let cmap = tables["cmap"] {
            for i in 0..<min(64, f.u16(cmap.offset + 2)) {
                let r = cmap.offset + 4 + i * 8
                let platform = f.u16(r), encoding = f.u16(r + 2)
                let map = FontProgram.subtable(f, cmap.offset + f.u32(r + 4))
                if platform == 3, encoding == 0 { for (c, g) in map { symbolMap[c & 0xFF] = g; symbolMap[c] = g } } else if platform == 1 { macMap = map } else if platform == 0 || platform == 3 { unicodeMap.merge(map) { a, _ in a } }
            }
        }
    }
    private static func subtable(_ f: FontBytes, _ o: Int) -> [Int: Int] {
        var map: [Int: Int] = [:]
        switch f.u16(o) {
        case 0: for c in 0..<256 { let g = f.u8(o + 6 + c); if g != 0 { map[c] = g } }
        case 4:
            let segments = f.u16(o + 6) / 2
            for s in 0..<segments {
                let end = f.u16(o + 14 + s * 2), first = f.u16(o + 16 + segments * 2 + s * 2)
                let delta = f.u16(o + 16 + segments * 4 + s * 2), at = o + 16 + segments * 6 + s * 2, range = f.u16(at)
                guard first <= end, first != 0xFFFF else { continue }
                for c in first...end {
                    var g = range == 0 ? c : f.u16(at + range + (c - first) * 2)
                    if range != 0, g == 0 { continue }
                    g = (g + delta) & 0xFFFF
                    if g != 0 { map[c] = g }
                }
            }
        case 6:
            let first = f.u16(o + 6)
            for i in 0..<f.u16(o + 8) { let g = f.u16(o + 10 + i * 2); if g != 0 { map[first + i] = g } }
        case 12:
            for i in 0..<min(f.u32(o + 12), 100_000) {
                let r = o + 16 + i * 12, a = f.u32(r), b = f.u32(r + 4), g = f.u32(r + 8)
                guard a <= b, b - a < 70_000 else { continue }
                for c in a...b { map[c] = g + c - a }
            }
        default: break
        }
        return map
    }

    /// True if the glyph has an outline. Subset fonts keep the numbers of dropped glyphs but not their shapes.
    func hasOutline(glyph g: Int) -> Bool {
        if kind == .cff { return g > 0 && g < glyphCount }
        guard g > 0, g + 1 < offsets.count else { return false }
        return offsets[g + 1] > offsets[g]
    }

    // MARK: CFF

    init?(cff bytes: [UInt8]) {
        kind = .cff
        guard parse(cff: bytes) else { return nil }
    }
    private func parse(cff bytes: [UInt8]) -> Bool {
        let f = FontBytes(b: bytes)
        func index(_ o: Int) -> (items: [Range<Int>], end: Int) {
            let n = f.u16(o)
            guard n > 0 else { return ([], o + 2) }
            let size = f.u8(o + 2), base = o + 3 + (n + 1) * size - 1
            guard (1...4).contains(size), base < f.count else { return ([], f.count) }
            let p = (0...n).map { base + f.number(o + 3 + $0 * size, size: size) }
            return ((0..<n).map { p[$0]..<max(p[$0], p[$0 + 1]) }, p[n])
        }
        guard f.count > 8 else { return false }
        let names = index(f.u8(2)), tops = index(names.end), strings = index(tops.end)
        guard let top = tops.items.first, top.upperBound <= f.count else { return false }
        let d = FontProgram.dict(f, top)
        guard let chars = d[17]?.first else { return false }
        glyphCount = index(Int(chars)).items.count
        guard glyphCount > 0 else { return false }
        func name(_ sid: Int) -> String {
            if sid < CFFStrings.all.count { return CFFStrings.all[sid] }
            let i = sid - CFFStrings.all.count
            guard i < strings.items.count, strings.items[i].upperBound <= f.count else { return "" }
            return String(decoding: bytes[strings.items[i]], as: UTF8.self)
        }
        var charset = [0]
        let offset = Int(d[15]?.first ?? 0)
        if offset <= 2 { charset = Array(0..<max(glyphCount, 1)) } else {
            var o = offset + 1
            let format = f.u8(offset)
            while charset.count < glyphCount, o < f.count {
                let first = f.u16(o); o += 2
                if format == 0 { charset.append(first); continue }
                let left = format == 1 ? f.u8(o) : f.u16(o)
                o += format == 1 ? 1 : 2
                for k in 0...left where charset.count < glyphCount { charset.append(first + k) }
            }
        }
        if d[1230] != nil { cids = Set(charset); return true }
        cffNames = charset.map(name)
        glyphNames = Set(cffNames)
        let e = Int(d[16]?.first ?? 0)
        if e == 0 { for (c, n) in GlyphNames.standard.enumerated() where !n.isEmpty && glyphNames.contains(n) { encoding[c] = n } } else if e > 1 {
            let format = f.u8(e) & 127, n = f.u8(e + 1)
            var gid = 1, o = e + 2
            for _ in 0..<n {
                if format == 0 { if gid < cffNames.count { encoding[f.u8(o)] = cffNames[gid] }; gid += 1; o += 1 } else {
                    for k in 0...f.u8(o + 1) { if gid < cffNames.count { encoding[f.u8(o) + k] = cffNames[gid] }; gid += 1 }
                    o += 2
                }
            }
            if f.u8(e) & 128 != 0 { for k in 0..<f.u8(o) { encoding[f.u8(o + 1 + k * 3)] = name(f.u16(o + 2 + k * 3)) } }
        }
        return true
    }
    /// Operators above 12 are stored as 1200 plus the second byte.
    private static func dict(_ f: FontBytes, _ r: Range<Int>) -> [Int: [Double]] {
        var out: [Int: [Double]] = [:], stack: [Double] = [], i = r.lowerBound
        while i < r.upperBound {
            let b = f.u8(i); i += 1
            switch b {
            case 0...21:
                var op = b
                if b == 12 { op = 1200 + f.u8(i); i += 1 }
                out[op] = stack; stack = []
            case 28: stack.append(Double(f.i16(i))); i += 2
            case 29: stack.append(Double(Int32(truncatingIfNeeded: f.u32(i)))); i += 4
            case 30:
                var s = ""
                reading: while i < r.upperBound {
                    let v = f.u8(i); i += 1
                    for n in [v >> 4, v & 15] {
                        switch n { case 0...9: s += "\(n)"; case 10: s += "."; case 11: s += "E"; case 12: s += "E-"; case 14: s += "-"; default: break reading }
                    }
                }
                stack.append(Double(s) ?? 0)
            case 32...246: stack.append(Double(b - 139))
            case 247...250: stack.append(Double((b - 247) * 256 + f.u8(i) + 108)); i += 1
            case 251...254: stack.append(Double(-(b - 251) * 256 - f.u8(i) - 108)); i += 1
            default: break
            }
        }
        return out
    }

    // MARK: Type 1

    init?(type1 bytes: [UInt8]) {
        kind = .type1
        // PFB files wrap their parts in six byte headers.
        var data = bytes
        if bytes.first == 128 {
            data = []
            var i = 0
            while i + 6 <= bytes.count, bytes[i] == 128, bytes[i + 1] != 3 {
                let n = Int(bytes[i + 2]) | Int(bytes[i + 3]) << 8 | Int(bytes[i + 4]) << 16 | Int(bytes[i + 5]) << 24
                data += bytes[(i + 6)..<min(bytes.count, i + 6 + n)]
                i += 6 + n
            }
        }
        guard let split = FontProgram.find("eexec", in: data, from: 0) else { return nil }
        let clear = String(decoding: data[0..<split], as: UTF8.self)
        if clear.contains("StandardEncoding def") { for (c, n) in GlyphNames.standard.enumerated() where !n.isEmpty { encoding[c] = n } } else {
            let words = clear.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" })
            for i in words.indices where words[i] == "dup" && i + 3 < words.count && words[i + 3] == "put" && words[i + 2].hasPrefix("/") {
                if let c = Int(words[i + 1]) { encoding[c] = String(words[i + 2].dropFirst()) }
            }
        }
        var i = split + 5
        while i < data.count, ContentLexer.isSpace(data[i]) { i += 1 }
        var secret = Array(data[min(i, data.count)...])
        func digit(_ b: UInt8) -> UInt8? { switch b { case 48...57: b - 48; case 65...70: b - 55; case 97...102: b - 87; default: nil } }
        if secret.count > 4, secret.prefix(4).allSatisfy({ digit($0) != nil }) {
            let d = secret.compactMap(digit)
            secret = stride(from: 0, to: d.count - 1, by: 2).map { d[$0] << 4 | d[$0 + 1] }
        }
        var r = 55665, plain: [UInt8] = []
        plain.reserveCapacity(secret.count)
        for c in secret { plain.append(c ^ UInt8(r >> 8)); r = ((Int(c) + r) * 52845 + 22719) & 0xFFFF }
        guard var at = FontProgram.find("/CharStrings", in: plain, from: 0) else { return }
        at += 12
        // Entries look like "/name length RD <length bytes> ND".
        while at < plain.count {
            guard let slash = plain[at...].firstIndex(of: 47) else { break }
            var e = slash + 1
            while e < plain.count, ContentLexer.isRegular(plain[e]) { e += 1 }
            let name = String(decoding: plain[(slash + 1)..<e], as: UTF8.self)
            var p = e, length = 0
            while p < plain.count, plain[p] == 32 { p += 1 }
            while p < plain.count, plain[p] >= 48, plain[p] <= 57, length < 100_000 { length = length * 10 + Int(plain[p] - 48); p += 1 }
            guard length > 0 else { break }
            glyphNames.insert(name)
            while p < plain.count, plain[p] == 32 { p += 1 }
            while p < plain.count, plain[p] != 32 { p += 1 }
            at = p + 1 + length
        }
    }
    static func find(_ text: String, in data: [UInt8], from: Int) -> Int? {
        let w = Array(text.utf8)
        guard data.count >= w.count, from <= data.count - w.count else { return nil }
        outer: for i in from...(data.count - w.count) where data[i] == w[0] {
            for k in 1..<w.count where data[i + k] != w[k] { continue outer }
            return i
        }
        return nil
    }
}

enum CFFStrings { static let all: [String] = FontTables.cffStrings.split(whereSeparator: \.isWhitespace).map(String.init) }

/// Names of characters as fonts spell them.
enum GlyphNames {
    private static func list(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map { $0 == "-" ? "" : String($0) } }
    static let standard = list(FontTables.standard)
    static let winAnsi = list(FontTables.winAnsi)
    static let macRoman = list(FontTables.macRoman)
    static let macExpert = list(FontTables.macExpert)
    static let symbol = list(FontTables.symbol)
    static let dingbats = list(FontTables.dingbatsEncoding)

    private static let known: [String: String] = {
        var out: [String: String] = [:]
        for word in FontTables.glyphList.split(whereSeparator: \.isWhitespace) + FontTables.dingbats.split(whereSeparator: \.isWhitespace) {
            let p = word.split(separator: ":")
            guard p.count == 2 else { continue }
            var s = ""
            for h in p[1].split(separator: "_") { if let v = UInt32(h, radix: 16), let u = Unicode.Scalar(v) { s.unicodeScalars.append(u) } }
            out[String(p[0])] = s
        }
        return out
    }()
    static func unicode(_ name: String) -> String? {
        if name.isEmpty || name == ".notdef" { return nil }
        if let s = known[name] { return s }
        if let dot = name.firstIndex(of: "."), dot != name.startIndex { return unicode(String(name[..<dot])) }
        if name.contains("_") {
            let parts = name.split(separator: "_").map { unicode(String($0)) }
            return parts.contains(where: { $0 == nil }) ? nil : parts.compactMap { $0 }.joined()
        }
        if name.hasPrefix("uni"), name.count >= 7, name.dropFirst(3).allSatisfy(\.isHexDigit) {
            let units = stride(from: 3, to: name.count - 3, by: 4).compactMap { i -> UInt16? in
                let a = name.index(name.startIndex, offsetBy: i)
                return UInt16(name[a..<name.index(a, offsetBy: 4)], radix: 16)
            }
            return String(decoding: units, as: UTF16.self)
        }
        if name.hasPrefix("u"), (5...7).contains(name.count), let v = UInt32(name.dropFirst(), radix: 16), let u = Unicode.Scalar(v) { return String(u) }
        return nil
    }

    private static func widths(_ s: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for w in s.split(whereSeparator: \.isWhitespace) { let p = w.split(separator: ":"); if p.count == 2 { out[String(p[0])] = Double(p[1]) } }
        return out
    }
    private static let helvetica = widths(FontTables.helvetica), helveticaBold = widths(FontTables.helveticaBold)
    private static let times = widths(FontTables.times), timesBold = widths(FontTables.timesBold)
    private static let timesItalic = widths(FontTables.timesItalic), timesBoldItalic = widths(FontTables.timesBoldItalic)
    private static let symbolWidths = widths(FontTables.symbolWidths), dingbatsWidths = widths(FontTables.dingbatsWidths)

    struct Metrics { let widths: [String: Double]; let fixed: Double?; let ascent, descent: Double; let encoding: [String]?; let isStandard: Bool }
    /// Metrics of one of the 14 fonts every reader has, or of the closest one.
    static func metrics(_ base: String) -> Metrics {
        let n = base.lowercased().replacingOccurrences(of: " ", with: "")
        let bold = n.contains("bold") || n.contains("black") || n.contains("heavy"), italic = n.contains("italic") || n.contains("oblique")
        if n.contains("courier") { return Metrics(widths: [:], fixed: 600, ascent: 0.629, descent: -0.157, encoding: nil, isStandard: true) }
        if n.contains("dingbat") { return Metrics(widths: dingbatsWidths, fixed: nil, ascent: 0.82, descent: -0.143, encoding: dingbats, isStandard: true) }
        if n == "symbol" || n.hasPrefix("symbol,") || n.hasPrefix("symbolmt") { return Metrics(widths: symbolWidths, fixed: nil, ascent: 0.9, descent: -0.25, encoding: symbol, isStandard: true) }
        if FontFamily.isSerif(base) {
            return Metrics(widths: bold ? (italic ? timesBoldItalic : timesBold) : (italic ? timesItalic : times), fixed: nil, ascent: 0.683, descent: -0.217, encoding: nil, isStandard: n.contains("times"))
        }
        return Metrics(widths: bold ? helveticaBold : helvetica, fixed: nil, ascent: 0.718, descent: -0.207, encoding: nil, isStandard: n.contains("helvetica") || n.contains("arial"))
    }
}
