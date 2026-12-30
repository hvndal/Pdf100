import Foundation

/// Word properties collected from several places, later ones on top.
struct WordProps {
    var nodes: [String: XNode] = [:]
    /// Elements whose attributes add up instead of replacing each other.
    var attributes: [String: [String: String]] = [:]
    private static let additive: Set<String> = ["rFonts", "ind", "spacing", "lang"]
    private static let grouped: Set<String> = ["pBdr", "tblBorders", "tblCellMar", "tcBorders", "tcMar"]

    mutating func add(_ x: XNode?) { for e in x?.elements ?? [] { put(e) } }
    private mutating func put(_ e: XNode) {
        if WordProps.additive.contains(e.name) {
            var a = attributes[e.name] ?? [:]
            for (k, v) in e.attributes {
                let key = k.split(separator: ":").last.map(String.init) ?? k
                // A theme font and a named font cancel each other.
                if e.name == "rFonts" { a[key.hasSuffix("Theme") ? String(key.dropLast(5)) : key + "Theme"] = nil }
                if key == "hanging" { a["firstLine"] = nil } else if key == "firstLine" { a["hanging"] = nil }
                a[key] = v
            }
            attributes[e.name] = a
        } else if WordProps.grouped.contains(e.name), let old = nodes[e.name] {
            let names = Set(e.elements.map(\.name))
            nodes[e.name] = XNode(e.name, old.elements.filter { !names.contains($0.name) } + e.elements)
        } else if e.name == "tabs", let old = nodes["tabs"] {
            let moved = Set(e.elements.compactMap { $0["pos"] })
            nodes["tabs"] = XNode("tabs", old.elements.filter { !moved.contains($0["pos"] ?? "") } + e.elements)
        } else { nodes[e.name] = e }
    }
    mutating func add(_ o: WordProps) {
        for v in o.nodes.values { put(v) }
        for (k, v) in o.attributes {
            var a = attributes[k] ?? [:]
            for (key, value) in v {
                if k == "rFonts" { a[key.hasSuffix("Theme") ? String(key.dropLast(5)) : key + "Theme"] = nil }
                if key == "hanging" { a["firstLine"] = nil } else if key == "firstLine" { a["hanging"] = nil }
                a[key] = value
            }
            attributes[k] = a
        }
    }
    func on(_ name: String) -> Bool { nodes[name]?.isOn ?? false }
    /// A length in twentieths of a point, as points.
    func twips(_ name: String, _ key: String) -> Double? { attributes[name]?[key].flatMap(WordUnits.points) }
}

enum WordUnits {
    /// Plain numbers are twentieths of a point. Strict files write "12pt" or "1in".
    static func points(_ s: String) -> Double? {
        if let v = Double(s) { return v.isFinite ? min(max(v / 20, -10_000), 10_000) : nil }
        let number = s.prefix { "0123456789.-".contains($0) }
        guard let v = Double(number), v.isFinite else { return nil }
        let k: Double = switch s.dropFirst(number.count) { case "pt": 1; case "in": 72; case "cm": 72 / 2.54; case "mm": 72 / 25.4; case "pc", "pi": 12; default: 0.05 }
        return min(max(v * k, -10_000), 10_000)
    }
}

/// styles.xml and numbering.xml, resolved.
final class WordStyles {
    struct Style { var type = "", name = "", basedOn: String?; var node: XNode }
    private var styles: [String: Style] = [:]
    private(set) var defaultParagraph = "", defaultTable = ""
    let defaults: (p: WordProps, r: WordProps)
    private var known: [String: (p: WordProps, r: WordProps)] = [:]
    let theme: Theme

    init(_ x: XNode?, theme: Theme) {
        self.theme = theme
        var p = WordProps(), r = WordProps()
        p.add(x?.at("docDefaults", "pPrDefault", "pPr")); r.add(x?.at("docDefaults", "rPrDefault", "rPr"))
        defaults = (p, r)
        for s in x?.all("style") ?? [] {
            guard let id = s["styleId"] else { continue }
            styles[id] = Style(type: s["type"] ?? "paragraph", name: (s.first("name")?["val"] ?? "").lowercased(), basedOn: s.first("basedOn")?["val"], node: s)
            if ["1", "true", "on"].contains(s["default"]) { if s["type"] == "paragraph" { defaultParagraph = id } else if s["type"] == "table" { defaultTable = id } }
        }
    }
    subscript(_ id: String?) -> Style? { id.flatMap { styles[$0] } }
    /// The style and everything it is based on, outermost first.
    func chain(_ id: String?) -> [Style] {
        var out: [Style] = [], next = id, seen = Set<String>()
        while let i = next, seen.insert(i).inserted, let s = styles[i], out.count < 40 { out.append(s); next = s.basedOn }
        return out.reversed()
    }
    func resolved(_ id: String?) -> (p: WordProps, r: WordProps) {
        guard let id else { return (WordProps(), WordProps()) }
        if let k = known[id] { return k }
        var p = WordProps(), r = WordProps()
        for s in chain(id) { p.add(s.node.first("pPr")); r.add(s.node.first("rPr")) }
        known[id] = (p, r)
        return (p, r)
    }
    /// 1 to 6 for headings, 0 for anything else.
    func headingLevel(_ id: String?, _ p: WordProps) -> Int {
        for s in chain(id).reversed() {
            if s.name.hasPrefix("heading "), let n = Int(s.name.dropFirst(8)) { return min(max(n, 1), 6) }
            if s.name == "title" { return 1 }
        }
        if let o = p.nodes["outlineLvl"]?.int("val"), (0..<9).contains(o) { return min(o + 1, 6) }
        return 0
    }
}

final class WordNumbering {
    struct Level { var format = "decimal", text = "", suffix = "tab"; var start = 1; var legal = false; var pPr: XNode?, rPr: XNode?; var restart: Int?; var style: String?; var picture: String? }
    private var abstracts: [String: [Int: Level]] = [:]
    private var nums: [String: (abstract: String, starts: [Int: Int], levels: [Int: Level])] = [:]
    private var counters: [String: [Int]] = [:]
    private var started = Set<String>()

    init(_ x: XNode?) {
        var linked: [String: String] = [:]
        func level(_ l: XNode) -> Level {
            var v = Level()
            v.format = l.first("numFmt")?["val"] ?? "decimal"; v.text = l.first("lvlText")?["val"] ?? ""; v.suffix = l.first("suff")?["val"] ?? "tab"
            v.start = l.first("start")?.int("val") ?? 1; v.legal = l.first("isLgl")?.isOn ?? false; v.pPr = l.first("pPr"); v.rPr = l.first("rPr")
            v.restart = l.first("lvlRestart")?.int("val"); v.style = l.first("pStyle")?["val"]
            return v
        }
        for a in x?.all("abstractNum") ?? [] {
            guard let id = a["abstractNumId"] else { continue }
            var levels: [Int: Level] = [:]
            for l in a.all("lvl") { if let i = l.int("ilvl"), (0..<9).contains(i) { levels[i] = level(l) } }
            abstracts[id] = levels
            if let s = a.first("styleLink")?["val"] { linked[s] = id }
        }
        for a in x?.all("abstractNum") ?? [] { if let id = a["abstractNumId"], let s = a.first("numStyleLink")?["val"], let other = linked[s], let l = abstracts[other], abstracts[id]?.isEmpty ?? true { abstracts[id] = l } }
        for n in x?.all("num") ?? [] {
            guard let id = n["numId"], let a = n.first("abstractNumId")?["val"] else { continue }
            var starts: [Int: Int] = [:], levels: [Int: Level] = [:]
            for o in n.all("lvlOverride") {
                guard let i = o.int("ilvl"), (0..<9).contains(i) else { continue }
                if let s = o.first("startOverride")?.int("val") { starts[i] = s }
                if let l = o.first("lvl") { levels[i] = level(l) }
            }
            nums[id] = (a, starts, levels)
        }
    }
    func level(_ num: String, _ i: Int) -> Level? { nums[num].flatMap { $0.levels[i] ?? abstracts[$0.abstract]?[i] } }
    /// The level a paragraph style is tied to.
    func level(of style: String, _ num: String) -> Int? { (0..<9).first { level(num, $0)?.style == style } }

    /// Counts one paragraph and returns its label.
    func next(_ num: String, _ i: Int) -> String? {
        guard let n = nums[num], let l = level(num, i), l.format != "none" || !l.text.isEmpty else { return nil }
        let key = n.abstract
        var c = counters[key] ?? [Int](repeating: Int.min, count: 9)
        // A list that starts over does so the first time it is used.
        if started.insert(num).inserted { for (k, s) in n.starts { c[k] = Int.min; if k == i { c[k] = s - 1 } } }
        c[i] = c[i] == Int.min ? (n.starts[i] ?? l.start) : c[i] &+ 1
        for k in 0..<i where c[k] == Int.min { c[k] = n.starts[k] ?? level(num, k)?.start ?? 1 }
        if i < 8 { for k in (i + 1)..<9 { if let r = level(num, k)?.restart, r == 0 || r > i + 1 && r != k { continue }; c[k] = Int.min } }
        counters[key] = c
        if l.format == "bullet" { return l.text }
        var out = "", chars = Array(l.text), k = 0
        while k < chars.count {
            if chars[k] == "%", k + 1 < chars.count, let d = chars[k + 1].wholeNumberValue, (1...9).contains(d) {
                let f = l.legal ? "decimal" : d - 1 == i ? l.format : level(num, d - 1)?.format ?? "decimal"
                out += WordNumbering.text(c[d - 1] == Int.min ? 1 : c[d - 1], f)
                k += 2
            } else { out.append(chars[k]); k += 1 }
        }
        chars = []
        return out
    }

    static func roman(_ n: Int) -> String {
        guard n > 0, n < 4000 else { return String(n) }
        var out = "", v = n
        for (s, k) in [("m", 1000), ("cm", 900), ("d", 500), ("cd", 400), ("c", 100), ("xc", 90), ("l", 50), ("xl", 40), ("x", 10), ("ix", 9), ("v", 5), ("iv", 4), ("i", 1)] { while v >= k { out += s; v -= k } }
        return out
    }
    /// a to z, then aa, bb as Word counts.
    static func letters(_ n: Int) -> String {
        guard n > 0, n < 1000, let u = Unicode.Scalar(UInt32(97 + (n - 1) % 26)) else { return String(n) }
        return String(repeating: Character(u), count: (n - 1) / 26 + 1)
    }
    static func text(_ n: Int, _ format: String) -> String {
        switch format {
        case "lowerRoman": return roman(n)
        case "upperRoman": return roman(n).uppercased()
        case "lowerLetter": return letters(n)
        case "upperLetter": return letters(n).uppercased()
        case "decimalZero": return n < 10 && n >= 0 ? "0\(n)" : "\(n)"
        case "ordinal": return "\(n)" + ((11...13).contains(abs(n) % 100) ? "th" : ["th", "st", "nd", "rd"][safe: abs(n) % 10] ?? "th")
        case "none": return ""
        case "decimalEnclosedCircle", "decimalEnclosedCircleChinese": return (1...20).contains(n) ? String(Character(Unicode.Scalar(UInt32(0x245F + n)) ?? "?")) : "\(n)"
        case "chineseCounting", "japaneseCounting", "chineseCountingThousand", "ideographDigital", "taiwaneseCounting", "taiwaneseCountingThousand", "japaneseDigitalTenThousand": return chinese(n)
        case "russianLower": let a = Array("абвгдежзиклмнопрстуфхцчшщэюя"); return n > 0 ? String(a[(n - 1) % a.count]) : "\(n)"
        case "chicago": let a = Array("*†‡§"); return n > 0 ? String(repeating: a[(n - 1) % 4], count: min((n - 1) / 4 + 1, 20)) : "\(n)"
        case "numberInDash": return "- \(n) -"
        default: return "\(n)"
        }
    }
    private static func chinese(_ n: Int) -> String {
        let d = Array("零一二三四五六七八九")
        guard n > 0, n < 100 else { return String(n).map { $0.wholeNumberValue.map { String(d[$0]) } ?? "" }.joined() }
        let t = n / 10, u = n % 10
        return (t > 1 ? String(d[t]) : "") + (t > 0 ? "十" : "") + (u > 0 ? String(d[u]) : "")
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// Characters of symbol fonts that no phone has, as ordinary Unicode.
enum SymbolFont {
    static func isSymbol(_ font: String) -> Bool { let l = font.lowercased(); return l == "symbol" || l.hasPrefix("wingdings") || l.hasPrefix("webdings") || l == "opensymbol" || l == "starsymbol" }
    static func text(_ s: String, font: String) -> String {
        guard isSymbol(font) || s.unicodeScalars.contains(where: { (0xF000...0xF0FF).contains($0.value) }) else { return s }
        return s.unicodeScalars.map { u in
            let code = (0xF000...0xF0FF).contains(u.value) ? u.value - 0xF000 : u.value
            return character(code, font: font) ?? String(u)
        }.joined()
    }
    static func character(_ code: UInt32, font: String) -> String? {
        let l = font.lowercased()
        if l.hasPrefix("wingdings 2") { return [0x50: "✓", 0x52: "☑", 0x53: "☒", 0xA3: "☐", 0x4F: "✗", 0x97: "●"][code] ?? (code < 0x20 ? nil : "•") }
        if l.hasPrefix("wingdings 3") { return [0x7D: "▶", 0x75: "▶", 0x74: "◀", 0x70: "▲", 0x71: "▼", 0x86: "▸"][code] ?? "▸" }
        if l.hasPrefix("wingdings") { return wingdings[code] ?? (code == 0x20 ? " " : code < 0x20 ? nil : "•") }
        if l.hasPrefix("webdings") { return [0x61: "✔", 0x72: "✖", 0x63: "□", 0x67: "■", 0x6E: "●"][code] ?? "•" }
        if l == "symbol" { return symbol[code] ?? Unicode.Scalar(code).map { String($0) } }
        // Private characters in other fonts are nearly always bullets.
        return code == 0xB7 || code == 0xA7 || code == 0xD8 ? "•" : (0x20...0x7E).contains(code) ? Unicode.Scalar(code).map { String($0) } : "•"
    }
    private static let wingdings: [UInt32: String] = [0x21: "✏", 0x22: "✂", 0x28: "☎", 0x29: "✆", 0x2A: "✉", 0x36: "⌛", 0x38: "🖱", 0x3F: "✍", 0x41: "✌", 0x43: "👍", 0x44: "👎", 0x45: "☜", 0x46: "☞", 0x47: "☝", 0x48: "☟", 0x4A: "☺", 0x4C: "☹", 0x4E: "☠", 0x51: "✈", 0x52: "☼", 0x54: "❄",
        0x6C: "●", 0x6D: "❍", 0x6E: "■", 0x6F: "□", 0x70: "❐", 0x71: "❑", 0x72: "❒", 0x73: "⬧", 0x74: "⧫", 0x75: "◆", 0x76: "❖", 0x77: "⬥", 0x7B: "❀", 0x80: "⓪", 0x81: "①", 0x82: "②", 0x83: "③", 0x84: "④", 0x85: "⑤", 0x86: "⑥", 0x87: "⑦", 0x88: "⑧", 0x89: "⑨", 0x8A: "⑩",
        0x9E: "·", 0x9F: "•", 0xA0: "▪", 0xA1: "○", 0xA2: "⭕", 0xA7: "▪", 0xA8: "◻", 0xAA: "✦", 0xAB: "★", 0xAC: "✶", 0xB2: "⟡", 0xD8: "➢", 0xDC: "➲", 0xDF: "←", 0xE0: "→", 0xE1: "↑", 0xE2: "↓", 0xE8: "➔", 0xEF: "⇦", 0xF0: "⇨", 0xF1: "⇧", 0xF2: "⇩", 0xFB: "✗", 0xFC: "✓", 0xFD: "☒", 0xFE: "☑"]
    private static let symbol: [UInt32: String] = {
        var t: [UInt32: String] = [0x22: "∀", 0x24: "∃", 0x27: "∋", 0x2A: "∗", 0x2D: "−", 0x40: "≅", 0x5C: "∴", 0x5E: "⊥", 0x7E: "∼"]
        for (i, c) in "ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ".enumerated() { t[UInt32(0x41 + i)] = String(c) }
        for (i, c) in "αβχδεφγηιϕκλμνοπθρστυϖωξψζ".enumerated() { t[UInt32(0x61 + i)] = String(c) }
        for (i, c) in "€ϒ′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…⏐⎯↵ℵℑℜ℘⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓◊〈®©™∑⎛⎜⎝⎡⎢⎣⎧⎨⎩⎪".enumerated() { t[UInt32(0xA0 + i)] = String(c) }
        return t
    }()
}
