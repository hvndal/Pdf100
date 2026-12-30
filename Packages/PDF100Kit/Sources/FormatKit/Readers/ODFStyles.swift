import Foundation

/// Styles of an OpenDocument file, with everything they inherit.
final class ODFStyles {
    /// Formatting of one kind, such as text or paragraph.
    struct Look {
        var values: [String: String] = [:]
        var nodes: [String: XNode] = [:]
        subscript(_ k: String) -> String? { values[k] }

        mutating func add(_ n: XNode?) {
            guard let n else { return }
            // A color of its own ends the automatic one that was inherited.
            if n["fo:color"] != nil { values["style:use-window-font-color"] = nil }
            for a in n.attributes {
                var value = a.value
                if a.name == "fo:font-size" || a.name == "fo:margin-left", value.hasSuffix("%") {
                    // Relative to the style it is based on.
                    guard let share = Double(value.dropLast()), let base = values[a.name].flatMap(ODFStyles.points) else { continue }
                    value = "\(base * share / 100)pt"
                }
                if a.name == "style:font-name" { values["fo:font-family"] = nil } else if a.name == "fo:font-family" { values["style:font-name"] = nil }
                // One value for all sides replaces what each side had, and the other way round.
                for all in ["fo:border", "fo:padding", "fo:margin"] where a.name == all { for side in ["left", "right", "top", "bottom"] { values["\(all)-\(side)"] = value } }
                values[a.name] = value
            }
            for e in n.elements { nodes[e.name] = e }
        }
        mutating func add(_ other: Look) {
            if other["fo:color"] != nil { values["style:use-window-font-color"] = nil }
            for (k, v) in other.values { values[k] = v }
            for (k, v) in other.nodes { nodes[k] = v }
        }
    }

    private var common: [String: XNode] = [:], content: [String: XNode] = [:], master: [String: XNode] = [:], defaults: [String: XNode] = [:]
    private(set) var fonts: [String: String] = [:]
    /// Named things other than styles: lists, gradients, pictures, dashes, pages.
    private var lists: [String: XNode] = [:], masterLists: [String: XNode] = [:]
    private(set) var named: [String: XNode] = [:], pages: [String: XNode] = [:], masters: [String: XNode] = [:], masterOrder: [String] = []
    private(set) var outline: XNode?
    private var numberFormats: [String: XNode] = [:]
    /// Shapes on master pages use the automatic styles of their own file.
    var inMaster = false { didSet { if inMaster != oldValue { cache = [:] } } }
    private var cache: [String: Look] = [:]

    init(content x: XNode, styles s: XNode?) {
        func key(_ n: XNode) -> String { "\(n["style:family"] ?? "")|\(n["style:name"] ?? "")" }
        for part in [s, x] {
            for f in part?.first("font-face-decls")?.all("font-face") ?? [] { if let n = f["style:name"], let v = f["svg:font-family"] { fonts[n] = v.trimmingCharacters(in: CharacterSet(charactersIn: "'\" ")) } }
        }
        func read(_ list: [XNode], _ into: inout [String: XNode], _ listStyles: inout [String: XNode]) {
            for n in list {
                switch n.name {
                case "style": into[key(n)] = n
                case "default-style": defaults[n["style:family"] ?? ""] = n
                case "list-style": listStyles[n["style:name"] ?? ""] = n
                case "outline-style": outline = n
                case "page-layout": pages[n["style:name"] ?? ""] = n
                case "number-style", "currency-style", "percentage-style", "date-style", "time-style", "boolean-style", "text-style": if let k = n["style:name"] { numberFormats[k] = n }
                default: if let name = n["draw:name"] ?? n["style:name"] { named["\(n.name)|\(name)"] = n }
                }
            }
        }
        read(s?.first("styles")?.elements ?? [], &common, &lists)
        // Older single file documents keep their common styles next to the content.
        read(x.first("styles")?.elements ?? [], &common, &lists)
        masterLists = lists
        read(s?.first("automatic-styles")?.elements ?? [], &master, &masterLists)
        read(x.first("automatic-styles")?.elements ?? [], &content, &lists)
        for m in (s?.first("master-styles")?.all("master-page") ?? []) + (x.first("master-styles")?.all("master-page") ?? []) { if let n = m["style:name"] { masters[n] = m; masterOrder.append(n) } }
    }

    /// The color a number format gives to a value, such as red for less than zero.
    func numberColor(_ cell: String?, _ value: Double?) -> String? {
        guard let value, var name = chain("table-cell", cell).lazy.compactMap({ $0["style:data-style-name"] }).first else { return nil }
        for _ in 0..<4 {
            guard let f = numberFormats[name] else { return nil }
            guard let next = f.all("map").first(where: { ODFStyles.holds($0["style:condition"] ?? "", value) })?["style:apply-style-name"], next != name else { return f.first("text-properties")?["fo:color"].flatMap { RGBA(hex: $0)?.hex } }
            name = next
        }
        return nil
    }
    /// Addresses in a list. Spaces separate them, but a sheet's name can have some too.
    static func addresses(_ list: String) -> [String] {
        var out: [String] = [], now = "", quoted = false
        for c in list { if c == "'" { quoted.toggle() }; if c == " ", !quoted { if !now.isEmpty { out.append(now) }; now = "" } else { now.append(c) } }
        return now.isEmpty ? out : out + [now]
    }
    /// Whether a value meets a condition such as "value()>=0" or "between(1,5)".
    static func holds(_ condition: String, _ v: Double) -> Bool {
        let c = condition.replacingOccurrences(of: "value()", with: "").replacingOccurrences(of: "cell-content()", with: "").trimmingCharacters(in: .whitespaces)
        for word in ["not-between", "between"] where c.contains(word) {
            let n = c.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return n.count == 2 && (v >= min(n[0], n[1]) && v <= max(n[0], n[1])) == (word == "between")
        }
        for (op, test) in [(">=", { $0 >= $1 }), ("<=", { $0 <= $1 }), ("!=", { $0 != $1 }), ("<>", { $0 != $1 }), (">", { $0 > $1 }), ("<", { $0 < $1 }), ("=", { $0 == $1 })] as [(String, (Double, Double) -> Bool)] where c.hasPrefix(op) {
            return Double(c.dropFirst(op.count).trimmingCharacters(in: .whitespaces)).map { test(v, $0) } ?? false
        }
        return false
    }

    func node(_ family: String, _ name: String) -> XNode? { let k = "\(family)|\(name)"; return (inMaster ? master[k] : content[k]) ?? common[k] ?? (inMaster ? content[k] : master[k]) }
    func isAutomatic(_ family: String, _ name: String) -> Bool { let k = "\(family)|\(name)"; return (inMaster ? master[k] : content[k]) != nil }
    func list(_ name: String) -> XNode? { (inMaster ? masterLists[name] : lists[name]) ?? masterLists[name] }

    /// The style and all it is based on, own style first.
    func chain(_ family: String, _ name: String?) -> [XNode] {
        var out: [XNode] = [], next = name
        while let n = next, !n.isEmpty, out.count < 40, let s = node(family, n) { out.append(s); next = s["style:parent-style-name"] }
        return out
    }
    /// Merged properties of one kind, such as "text-properties".
    func look(_ family: String, _ name: String?, _ kind: String, defaults useDefaults: Bool = true) -> Look {
        let k = "\(family)|\(name ?? "")|\(kind)|\(useDefaults)"
        if let known = cache[k] { return known }
        var out = Look()
        if useDefaults { out.add(defaults[family]?.first(kind)) }
        for s in chain(family, name).reversed() { out.add(s.first(kind)) }
        cache[k] = out
        return out
    }

    /// A length in points.
    static func points(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces), number = t.prefix { "0123456789.-+eE".contains($0) }
        let digits = number.last == "e" || number.last == "E" ? number.dropLast() : number
        guard let v = Double(digits), v.isFinite, abs(v) < 1e7 else { return nil }
        switch t.dropFirst(digits.count) {
        case "cm": return v * 72 / 2.54
        case "mm": return v * 72 / 25.4
        case "in", "inch": return v * 72
        case "px": return v * 0.75
        case "pc": return v * 12
        case "pt", "": return v
        default: return nil
        }
    }

    func fontFamily(_ l: Look) -> String? { l["style:font-name"].map { fonts[$0] ?? $0 } ?? l["fo:font-family"].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'\" ")) } }

    func textCSS(_ l: Look, scale: Double = 1) -> CSS {
        var css = CSS()
        if let f = fontFamily(l), !SymbolFont.isSymbol(f) { css["font-family"] = HTML.font(f) }
        if let s = l["fo:font-size"].flatMap(ODFStyles.points), s > 0 { css["font-size"] = HTML.pt(min(s, 2000) * scale) }
        if let w = l["fo:font-weight"] { css["font-weight"] = ["bold", "600", "700", "800", "900"].contains(w) ? "bold" : "normal" }
        if let s = l["fo:font-style"] { css["font-style"] = s == "normal" ? "normal" : "italic" }
        if let c = l["fo:color"].flatMap({ RGBA(hex: $0) }), l["style:use-window-font-color"] != "true" { css["color"] = c.hex }
        if let b = l["fo:background-color"], let c = RGBA(hex: b) { css["background"] = c.hex }
        var lines: [String] = []
        if let u = l["style:text-underline-style"] ?? l["style:text-underline"], u != "none" { lines.append("underline"); if u == "wave" { lines.append("wavy") } else if u == "dotted" { lines.append("dotted") } else if u == "dash" || u == "long-dash" { lines.append("dashed") } else if l["style:text-underline-type"] == "double" { lines.append("double") } }
        if let s = l["style:text-line-through-style"] ?? l["style:text-line-through-type"] ?? l["style:text-crossing-out"], s != "none" { lines.append("line-through") }
        if !lines.isEmpty { css["text-decoration"] = lines.joined(separator: " ") }
        if let p = l["style:text-position"] { let first = p.split(separator: " ").first.map(String.init) ?? ""; css["vertical-align"] = first == "super" || (Double(first.dropLast()) ?? 0) > 0 ? "super" : first == "sub" || (Double(first.dropLast()) ?? 0) < 0 ? "sub" : nil }
        if let t = l["fo:text-transform"], ["uppercase", "lowercase", "capitalize"].contains(t) { css["text-transform"] = t }
        if l["fo:font-variant"] == "small-caps" { css["font-variant"] = "small-caps" }
        if let s = l["fo:letter-spacing"].flatMap(ODFStyles.points), s != 0 { css["letter-spacing"] = HTML.pt(s) }
        if l["fo:text-shadow"].map({ $0 != "none" }) == true { css["text-shadow"] = "1pt 1pt 1pt #808080" }
        return css
    }
    static func border(_ v: String?) -> String? {
        guard let v, v != "none", !v.isEmpty else { return nil }
        let p = v.split(separator: " ").map(String.init)
        guard let w = p.compactMap(points).first, w > 0 else { return nil }
        let kinds: [String: String] = ["solid": "solid", "double": "double", "double-thin": "double", "dotted": "dotted", "dashed": "dashed", "fine-dashed": "dashed", "dash-dot": "dashed", "dash-dot-dot": "dashed", "groove": "groove", "ridge": "ridge", "inset": "inset", "outset": "outset"]
        let kind = p.compactMap { kinds[$0] }.first ?? "solid"
        return "\(HTML.pt(kind == "double" ? max(w, 2.25) : max(w, 0.5))) \(kind) \(p.compactMap { $0.hasPrefix("#") ? RGBA(hex: $0)?.hex : nil }.first ?? "#000000")"
    }
    /// Borders, padding and background, shared by paragraphs, cells and frames.
    static func boxCSS(_ l: Look, into css: inout CSS) {
        for side in ["left", "right", "top", "bottom"] {
            if let b = border(l["fo:border-\(side)"]) { css["border-\(side)"] = b }
            if let p = l["fo:padding-\(side)"].flatMap(points), p > 0 { css["padding-\(side)"] = HTML.pt(min(p, 500)) }
        }
        if let b = l["fo:background-color"], let c = RGBA(hex: b) { css["background"] = c.hex }
    }
}
