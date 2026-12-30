import Foundation

/// Maps byte codes to CIDs or to Unicode.
struct CharacterMap {
    struct Space { let length, low, high: Int }
    struct Range { let length, low, high, target: Int }
    var spaces: [Space] = []
    var ranges: [Range] = []
    /// Code to text, for ToUnicode.
    var text: [Int: String] = [:]
    var isVertical = false
    private var sorted: [Range] = []

    init() {}
    init(_ data: Data, base: CharacterMap? = nil) {
        if let base { self = base }
        func int(_ v: ContentValue) -> (value: Int, length: Int)? {
            if case let .string(s) = v { return (s.suffix(7).reduce(0) { $0 << 8 | Int($1) }, s.count) }
            return nil
        }
        func string(_ v: ContentValue) -> String? {
            switch v {
            case let .string(s):
                if s.count == 1 { return Unicode.Scalar(UInt32(s[0])).map(String.init) }
                return String(decoding: stride(from: 0, to: s.count - 1, by: 2).map { UInt16(s[$0]) << 8 | UInt16(s[$0 + 1]) }, as: UTF16.self)
            case let .name(n): return GlyphNames.unicode(String(n.dropFirst()))
            default: return nil
            }
        }
        for op in ContentLexer.operators(in: [UInt8](data)).operators {
            let o = op.operands
            switch op.name {
            case "endcodespacerange":
                for i in stride(from: 0, to: o.count - 1, by: 2) { if let a = int(o[i]), let b = int(o[i + 1]) { spaces.append(Space(length: a.length, low: a.value, high: b.value)) } }
            case "endcidchar":
                for i in stride(from: 0, to: o.count - 1, by: 2) { if let a = int(o[i]), let c = o[i + 1].number?.whole { ranges.append(Range(length: a.length, low: a.value, high: a.value, target: c)) } }
            case "endcidrange":
                for i in stride(from: 0, to: o.count - 2, by: 3) { if let a = int(o[i]), let b = int(o[i + 1]), let c = o[i + 2].number?.whole { ranges.append(Range(length: a.length, low: a.value, high: b.value, target: c)) } }
            case "endbfchar":
                for i in stride(from: 0, to: o.count - 1, by: 2) { if let a = int(o[i]), let s = string(o[i + 1]) { text[a.value] = s } }
            case "endbfrange":
                for i in stride(from: 0, to: o.count - 2, by: 3) {
                    guard let a = int(o[i]), let b = int(o[i + 1]), a.value <= b.value, b.value - a.value < 70_000 else { continue }
                    if case let .array(items) = o[i + 2] { for (k, item) in items.enumerated() where a.value + k <= b.value { if let s = string(item) { text[a.value + k] = s } }; continue }
                    guard let s = string(o[i + 2]), let last = s.unicodeScalars.last else { continue }
                    let head = String(String.UnicodeScalarView(s.unicodeScalars.dropLast()))
                    for k in 0...(b.value - a.value) { if let u = Unicode.Scalar(last.value + UInt32(k)) { text[a.value + k] = head + String(u) } }
                }
            case "def": if o.count >= 2, o[o.count - 2] == .name("/WMode") { isVertical = o[o.count - 1].number == 1 }
            default: break
            }
        }
        sorted = ranges.sorted { $0.low < $1.low }
    }
    func next(_ s: ArraySlice<UInt8>) -> (code: Int, length: Int) {
        var code = 0, n = 0
        let start = s.startIndex
        while n < 4, start + n < s.endIndex {
            code = code << 8 | Int(s[start + n]); n += 1
            for space in spaces where space.length == n {
                var fits = true
                for k in 0..<n { let shift = 8 * k, b = code >> shift & 255; if b < space.low >> shift & 255 || b > space.high >> shift & 255 { fits = false } }
                if fits { return (code, n) }
            }
        }
        let least = min(spaces.map(\.length).min() ?? 1, s.count)
        return (s.prefix(least).reduce(0) { $0 << 8 | Int($1) }, max(1, least))
    }
    func cid(_ code: Int, length: Int) -> Int? {
        // Later entries win, and there are rarely more than a few thousand, so search from the insertion point back.
        var lo = 0, hi = sorted.count
        while lo < hi { let m = (lo + hi) / 2; if sorted[m].low <= code { lo = m + 1 } else { hi = m } }
        var i = lo - 1, steps = 0
        while i >= 0, steps < 64 { let r = sorted[i]; if r.length == length, code <= r.high { return r.target + code - r.low }; i -= 1; steps += 1 }
        return nil
    }
}

/// A font as a content stream uses it: how bytes become glyphs, how wide they are and what they mean.
public final class ContentFont {
    public struct Code: Hashable, Sendable { public let value: Int; public let length: Int }
    public let object: PDFObject
    /// Without the subset prefix, for example "Helvetica-Bold".
    public let baseName: String
    public let isBold, isItalic, isSerif, isFixedPitch: Bool
    public let isVertical: Bool
    public let isType3: Bool
    public let isEmbedded: Bool
    /// Fractions of the font size.
    public let ascent, descent: Double
    /// False if the font's codes or widths had to be guessed, so glyph positions may drift.
    public let isReliable: Bool

    private let composite: Bool
    private var names: [String] = []
    private var toUnicode: CharacterMap?
    private var widths: [Int: Double] = [:]
    private var widthRanges: [(low: Int, high: Int, width: Double)] = []
    private var defaultWidth = 0.0
    private let program: FontProgram?
    private var encodingMap: CharacterMap?
    private enum Predefined { case identity, twoBytes, unicode, shiftJIS, leadByte(ClosedRange<UInt8>), utf32 }
    private var predefined = Predefined.identity
    private var cidToGlyph: [UInt8]?
    private var glyphToUnicode: [Int: Int] = [:]
    private var verticalWidth = -1.0, verticalOrigin = 0.88
    private var verticals: [(low: Int, high: Int, w: Double, x: Double, y: Double)] = []
    private let type3Scale: Double
    private var reverse: [String: Code]?
    /// Codes seen on the page, known to have a shape.
    var used: Set<Int> = []

    public init(_ font: PDFObject) {
        object = font
        let subtype = font["/Subtype"]?.name ?? "/Type1"
        composite = subtype == "/Type0"
        isType3 = subtype == "/Type3"
        let descendant = composite ? (font["/DescendantFonts"].map { $0.isArray ? $0[0] : $0 }) : nil
        let source = descendant ?? font
        let descriptor = source["/FontDescriptor"]
        var base = String((font["/BaseFont"]?.name ?? font["/Name"]?.name ?? "/").dropFirst())
        if base.count > 7, base[base.index(base.startIndex, offsetBy: 6)] == "+" { base = String(base.dropFirst(7)) }
        baseName = base
        let flags = descriptor?["/Flags"]?.int ?? 0
        let lower = base.lowercased()
        let metrics = GlyphNames.metrics(base)
        isBold = lower.contains("bold") || lower.contains("black") || lower.contains("heavy") || lower.contains("semibold") || (descriptor?["/FontWeight"]?.double ?? 400) >= 600 || flags & (1 << 18) != 0 || (descriptor?["/StemV"]?.double ?? 0) >= 140
        isItalic = lower.contains("italic") || lower.contains("oblique") || flags & 64 != 0
        isFixedPitch = flags & 1 != 0 || lower.contains("courier") || lower.contains("mono")
        isSerif = flags & 2 != 0 && flags & 1 == 0 || lower.contains("times") || lower.contains("georgia") || lower.contains("garamond") || (lower.contains("serif") && !lower.contains("sans"))
        let program = FontProgram(descriptor: descriptor)
        self.program = program
        let hasFile = descriptor.map { $0.has("/FontFile") || $0.has("/FontFile2") || $0.has("/FontFile3") } ?? false
        isEmbedded = hasFile || subtype == "/Type3"

        if let t = font["/ToUnicode"], t.isStream, let d = t.streamData() { toUnicode = CharacterMap(d) }
        var reliable = true, vertical = false
        var scale = 0.001

        if composite {
            if let e = font["/Encoding"], e.isStream, let d = e.streamData() {
                // A map may build on a predefined one; only Identity can be resolved here.
                if let parent = e["/UseCMap"], parent.isStream, let p = parent.streamData() { encodingMap = CharacterMap(d, base: CharacterMap(p)) } else {
                    encodingMap = CharacterMap(d)
                    if let n = e["/UseCMap"]?.name, !n.hasPrefix("/Identity") { reliable = false }
                }
                vertical = encodingMap?.isVertical == true || e["/WMode"]?.int == 1
                if encodingMap?.spaces.isEmpty == true { encodingMap?.spaces = [.init(length: 2, low: 0, high: 0xFFFF)] }
            } else {
                let n = String((font["/Encoding"]?.name ?? "/Identity-H").dropFirst())
                vertical = n.hasSuffix("-V") || n == "V"
                if n.hasPrefix("Identity") { predefined = .identity } else {
                    reliable = false
                    if n.contains("UCS2") || n.contains("UTF16") { predefined = .unicode } else if n.contains("UTF32") { predefined = .utf32 } else if n.contains("RKSJ") { predefined = .shiftJIS } else if n == "H" || n == "V" || n == "Ext-H" || n == "Ext-V" || n == "Add-H" || n == "Add-V" { predefined = .twoBytes } else if n.contains("EUC") { predefined = .leadByte(0x8E...0xFE) } else { predefined = .leadByte(0x81...0xFE) }
                }
            }
            defaultWidth = descendant?["/DW"]?.double ?? 1000
            if let w = descendant?["/W"]?.array {
                var i = 0
                while i + 1 < w.count {
                    guard let first = w[i].int else { i += 1; continue }
                    if let list = w[i + 1].array { for (k, v) in list.enumerated() { widths[first + k] = v.double ?? defaultWidth }; i += 2 } else if i + 2 < w.count, let last = w[i + 1].int, let v = w[i + 2].double {
                        if last - first < 256 { if first <= last { for c in first...last { widths[c] = v } } } else { widthRanges.append((first, last, v)) }
                        i += 3
                    } else { break }
                }
            }
            if let dw2 = descendant?["/DW2"]?.numbers, dw2.count == 2 { verticalOrigin = dw2[0] / 1000; verticalWidth = dw2[1] / 1000 }
            if vertical, let w = descendant?["/W2"]?.array {
                var i = 0
                while i + 1 < w.count {
                    guard let first = w[i].int else { i += 1; continue }
                    if let list = w[i + 1].numbers {
                        for k in stride(from: 0, to: list.count - 2, by: 3) { verticals.append((first + k / 3, first + k / 3, list[k] / 1000, list[k + 1] / 1000, list[k + 2] / 1000)) }
                        i += 2
                    } else if i + 4 < w.count, let last = w[i + 1].int, let a = w[i + 2].double, let x = w[i + 3].double, let y = w[i + 4].double { verticals.append((first, last, a / 1000, x / 1000, y / 1000)); i += 5 } else { break }
                }
            }
            if let m = descendant?["/CIDToGIDMap"], m.isStream, let d = m.streamData() { cidToGlyph = [UInt8](d) }
            if let program { for (u, g) in program.unicodeMap where glyphToUnicode[g].map({ $0 > u }) ?? true { glyphToUnicode[g] = u } }
        } else {
            let encoding = font["/Encoding"]
            let symbolic = flags & 4 != 0
            func table(_ n: String?) -> [String]? {
                switch n { case "/WinAnsiEncoding": GlyphNames.winAnsi; case "/MacRomanEncoding": GlyphNames.macRoman; case "/StandardEncoding": GlyphNames.standard; case "/MacExpertEncoding": GlyphNames.macExpert; default: nil }
            }
            var list: [String]
            if let t = table(encoding?.name ?? encoding?["/BaseEncoding"]?.name) { list = t } else if let own = program?.encoding, !own.isEmpty {
                list = Array(repeating: "", count: 256)
                for (c, n) in own where (0..<256).contains(c) { list[c] = n }
            } else if let own = metrics.encoding { list = own } else if subtype == "/TrueType", program != nil, symbolic || encoding == nil {
                list = Array(repeating: "", count: 256)
                let back = Dictionary(program?.unicodeMap.map { ($0.value, $0.key) } ?? [], uniquingKeysWith: min)
                for c in 0..<256 {
                    if let g = program?.symbolMap[c], let u = back[g] { list[c] = String(format: "uni%04X", u) } else if program?.macMap[c] != nil { list[c] = GlyphNames.macRoman[c] } else { list[c] = GlyphNames.winAnsi[c] }
                }
            } else { list = isType3 ? Array(repeating: "", count: 256) : GlyphNames.standard }
            if let d = encoding?["/Differences"]?.array {
                var c = 0
                for item in d { if let n = item.int { c = n } else if let n = item.name { if (0..<256).contains(c) { list[c] = String(n.dropFirst()) }; c += 1 } }
            }
            names = list
            let first = font["/FirstChar"]?.int ?? 0
            if let w = font["/Widths"]?.array {
                for (i, v) in w.enumerated() { widths[first + i] = v.double ?? 0 }
                defaultWidth = descriptor?["/MissingWidth"]?.double ?? 0
            } else if !isType3 {
                for c in 0..<256 where !list[c].isEmpty { if let v = metrics.fixed ?? metrics.widths[list[c]] { widths[c] = v } }
                defaultWidth = metrics.fixed ?? metrics.widths["space"] ?? 250
                if !metrics.isStandard { reliable = false }
            } else { reliable = false }
            if isType3 { scale = abs(font["/FontMatrix"]?.numbers?.first ?? 0.001) }
        }
        type3Scale = scale
        isVertical = vertical
        var up = (descriptor?["/Ascent"]?.double ?? 0) / 1000, down = (descriptor?["/Descent"]?.double ?? 0) / 1000
        if isType3 {
            let box = font["/FontBBox"]?.numbers ?? [], m = font["/FontMatrix"]?.numbers ?? []
            if box.count == 4, m.count == 6, box[3] != box[1] { let a = box[1] * m[3], b = box[3] * m[3]; up = max(a, b); down = min(a, b) } else { up = 0.8; down = -0.2 }
            if up - down < 0.2 || up - down > 4 { up = 0.8; down = -0.2 }
        } else {
            if down > 0 { down = -down }
            if up < 0.4 || up > 1.3 { up = descriptor == nil ? metrics.ascent : 0.8 }
            if down < -0.6 || down == 0 { down = -0.21 }
        }
        ascent = up; descent = down
        isReliable = reliable
    }

    /// Splits a shown string into character codes.
    public func codes(_ s: [UInt8]) -> [Code] {
        if !composite { return s.map { Code(value: Int($0), length: 1) } }
        var out: [Code] = [], i = 0
        out.reserveCapacity(s.count / 2)
        while i < s.count {
            var n = 2
            if let map = encodingMap { let (c, l) = map.next(s[i...]); out.append(Code(value: c, length: l)); i += l; continue }
            switch predefined {
            case .identity, .twoBytes, .unicode: n = 2
            case .utf32: n = 4
            case .shiftJIS: n = (0x81...0x9F).contains(s[i]) || (0xE0...0xFC).contains(s[i]) ? 2 : 1
            case let .leadByte(r): n = r.contains(s[i]) ? 2 : 1
            }
            n = min(n, s.count - i)
            out.append(Code(value: s[i..<(i + n)].reduce(0) { $0 << 8 | Int($1) }, length: n))
            i += n
        }
        return out
    }
    static func bytes(_ c: Code) -> [UInt8] { (0..<c.length).reversed().map { UInt8(c.value >> (8 * $0) & 255) } }

    private func cid(_ c: Code) -> Int { encodingMap.map { $0.cid(c.value, length: c.length) ?? (($0.ranges.isEmpty) ? c.value : 0) } ?? c.value }

    /// Horizontal advance as a fraction of the font size.
    public func width(_ c: Code) -> Double {
        if composite {
            let id = cid(c)
            if let w = widths[id] { return w / 1000 }
            for r in widthRanges where id >= r.low && id <= r.high { return r.width / 1000 }
            if !isReliable, c.length == 1 { return 0.5 }
            return defaultWidth / 1000
        }
        return (widths[c.value] ?? defaultWidth) * (isType3 ? type3Scale : 0.001)
    }
    /// For vertical writing: the downward advance (negative) and where the glyph's origin sits from the pen.
    public func vertical(_ c: Code) -> (advance: Double, x: Double, y: Double) {
        let id = cid(c)
        for v in verticals where id >= v.low && id <= v.high { return (v.w, v.x, v.y) }
        return (verticalWidth, width(c) / 2, verticalOrigin)
    }

    /// What a glyph means. Radicals count as the ordinary characters they share a shape with, because systems and fonts often name the radical where the ordinary character was written.
    public func unicode(_ c: Code) -> String? { stored(c).map(CJKRadicals.fold) }
    private func stored(_ c: Code) -> String? {
        if let s = toUnicode?.text[c.value], !s.isEmpty, s != "\u{0}", s != "\u{FFFD}" { return s }
        if composite {
            if encodingMap == nil {
                if case .unicode = predefined { return Unicode.Scalar(UInt32(c.value)).map(String.init) }
                if case .utf32 = predefined { return Unicode.Scalar(UInt32(c.value)).map(String.init) }
                if case .identity = predefined {} else { return c.length == 1 && c.value < 128 ? Unicode.Scalar(UInt32(c.value)).map(String.init) : nil }
            }
            return glyphToUnicode[glyph(cid(c))].flatMap { UInt32(exactly: $0) }.flatMap(Unicode.Scalar.init).map(String.init)
        }
        guard c.value < names.count else { return nil }
        if let s = GlyphNames.unicode(names[c.value]) { return s }
        return nil
    }
    private func glyph(_ cid: Int) -> Int {
        guard let m = cidToGlyph else { return cid }
        return cid * 2 + 1 < m.count ? Int(m[cid * 2]) << 8 | Int(m[cid * 2 + 1]) : 0
    }

    /// True if the font file certainly has a shape for this code.
    private func canShow(_ c: Code, _ text: String) -> Bool {
        if used.contains(c.value) { return true }
        let blank = text.allSatisfy(\.isWhitespace)
        if isType3 { return c.value < names.count && !names[c.value].isEmpty && object["/CharProcs"]?.has("/" + names[c.value]) == true }
        guard isEmbedded else { return !composite && widths[c.value] != nil }
        guard let program else { return false }
        if composite {
            guard width(c) > 0 else { return false }
            let id = cid(c)
            if let have = program.cids { return have.contains(id) }
            return blank || program.hasOutline(glyph: glyph(id))
        }
        let name = names[c.value]
        guard !name.isEmpty, widths[c.value] ?? 0 > 0 else { return false }
        if program.kind != .trueType {
            if !program.unicodeMap.isEmpty, program.glyphNames.isEmpty { return text.unicodeScalars.first.map { program.unicodeMap[Int($0.value)] != nil } ?? false }
            return program.glyphNames.contains(name)
        }
        let candidates = [text.unicodeScalars.first.flatMap { program.unicodeMap[Int($0.value)] }, program.symbolMap[c.value], program.macMap[c.value]]
        return candidates.contains { g in g.map { blank || program.hasOutline(glyph: $0) } ?? false }
    }

    /// The code for a character, or nil if this font can't show it.
    public func code(for character: String) -> Code? {
        let character = CJKRadicals.fold(character)
        if reverse == nil {
            var r: [String: Code] = [:]
            func add(_ c: Code) {
                guard let s = unicode(c) else { return }
                if let old = r[s], used.contains(old.value) || !used.contains(c.value) { return }
                r[s] = c
            }
            if composite {
                let length: Int
                if let l = encodingMap?.spaces.map(\.length).max() { length = l } else { length = 2 }
                if isReliable {
                    for v in toUnicode?.text.keys.sorted() ?? [] where length == 2 || v < 256 { add(Code(value: v, length: length)) }
                    if encodingMap == nil, cidToGlyph == nil { for g in glyphToUnicode.keys.sorted() where g < 65536 { add(Code(value: g, length: 2)) } }
                }
                for v in used.sorted() { add(Code(value: v, length: length)) }
            } else { for v in 0..<256 { add(Code(value: v, length: 1)) } }
            reverse = r
        }
        // A font file can list the shape under the radical or under the ordinary character.
        func find(_ s: String) -> Code? { reverse?[s].flatMap { canShow($0, s) || canShow($0, stored($0) ?? s) ? $0 : nil } }
        if let c = find(character) { return c }
        // The same letter can be stored composed or decomposed, and look-alikes exist for spaces and hyphens.
        let twins: [String: String] = [" ": "\u{A0}", "\u{A0}": " ", "-": "\u{AD}", "\u{2010}": "-", "\u{2011}": "-", "\u{B5}": "\u{3BC}", "\u{3BC}": "\u{B5}"]
        if let c = find(character.precomposedStringWithCanonicalMapping) ?? find(character.decomposedStringWithCanonicalMapping) { return c }
        return twins[character].flatMap(find)
    }
}
