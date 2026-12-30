import Foundation

/// The ZIP container shared by Word, Excel and PowerPoint files, with its links between parts.
final class OfficePackage {
    struct Link { var type, target: String; var external: Bool }
    let zip: ZipReader
    private var links: [String: [String: Link]] = [:]

    init(_ data: Data, name: String) throws {
        if data.hasPrefix(CompoundFile.magic) {
            if let old = try? CompoundFile(data), old.stream("EncryptedPackage") != nil { throw FormatError.locked(name) }
            throw FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) uses the old Office format. Save it in the newer format, then try again.")
        }
        guard data.hasPrefix([0x50, 0x4B]) else { throw FormatError.damaged(name) }
        do { zip = try ZipReader(data) } catch let e as FormatError where e.reason == .damaged { throw FormatError.damaged(name) }
    }

    private init() { zip = ZipReader.empty }
    /// Stands in where a format keeps its parts elsewhere.
    static var empty: OfficePackage { OfficePackage() }

    /// Relationships of a part, by id. Targets are full paths inside the package.
    func links(of part: String) -> [String: Link] {
        if let known = links[part] { return known }
        let folder = OfficePackage.folder(part), file = String(part.split(separator: "/").last ?? "")
        var out: [String: Link] = [:]
        if let x = optionalXML((folder.isEmpty ? "" : folder + "/") + "_rels/\(file).rels") {
            for r in x.all("Relationship") {
                guard let id = r["Id"], let target = r["Target"] else { continue }
                let external = r["TargetMode"]?.lowercased() == "external"
                let kind = String((r["Type"] ?? "").split(separator: "/").last ?? "")
                out[id] = Link(type: kind, target: external ? target : OfficePackage.resolve(target, from: folder), external: external)
            }
        }
        links[part] = out
        return out
    }
    func target(of part: String, type: String) -> String? { links(of: part).values.first { $0.type == type && !$0.external }?.target }
    func xml(_ part: String) throws -> XNode { try XNode.parse(try zip.data(part)) }
    func optionalXML(_ part: String?) -> XNode? {
        guard let part, let data = zip.optional(part) else { return nil }
        do { return try XNode.parse(data) } catch { zip.leaveOut(part); return nil }
    }

    static func folder(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    static func resolve(_ target: String, from folder: String) -> String {
        var parts = target.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for p in target.split(separator: "/") {
            if p == ".." { if !parts.isEmpty { parts.removeLast() } } else if p != "." { parts.append(String(p)) }
        }
        return parts.joined(separator: "/")
    }
    var coreTitle: String { optionalXML(target(of: "", type: "core-properties") ?? "docProps/core.xml")?.first("title")?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}

/// Collects the files a page refers to.
struct Resources {
    private(set) var files: [String: Data] = [:]
    private var names: [String: String] = [:]
    private(set) var size = 0
    /// Stores a picture and returns its relative path, or nil if no web view could show it.
    mutating func add(_ key: String, _ load: () -> Data?) -> String? {
        if let known = names[key] { return known.isEmpty ? nil : known }
        guard let data = load(), let p = Picture.usable(data) else { names[key] = ""; return nil }
        let path = "media/\(files.count + 1).\(p.type)"
        files[path] = p.data; names[key] = path; size += p.data.count
        return path
    }
}

struct RGBA: Equatable {
    var r, g, b: Double
    var a = 1.0
    init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init?(hex: String) {
        var s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        if s.count == 8 { s = String(s.dropFirst(2)) }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Double(v >> 16 & 255) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }
    /// Color math on a damaged file can end in something that isn't a number. That counts as nothing.
    private static func byte(_ v: Double) -> Int { v > 0 ? Int((min(v, 1) * 255).rounded()) : 0 }
    var hex: String {
        func h(_ v: Double) -> String { let s = String(RGBA.byte(v), radix: 16); return s.count == 1 ? "0" + s : s }
        return "#" + h(r) + h(g) + h(b)
    }
    var css: String {
        if a >= 0.999 { return hex }
        return "rgba(\(RGBA.byte(r)),\(RGBA.byte(g)),\(RGBA.byte(b)),\(HTML.n(max(a, 0))))"
    }
    var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }

    var hsl: (h: Double, s: Double, l: Double) {
        let hi = max(r, g, b), lo = min(r, g, b), l = (hi + lo) / 2, d = hi - lo
        guard d > 0 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - hi - lo) : d / (hi + lo)
        var h = hi == r ? (g - b) / d + (g < b ? 6 : 0) : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
        h /= 6
        return (h, s, l)
    }
    init(h: Double, s: Double, l: Double, a: Double) {
        let s = min(max(s, 0), 1), l = min(max(l, 0), 1)
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func c(_ t: Double) -> Double {
            let t = t < 0 ? t + 1 : t > 1 ? t - 1 : t
            return t < 1 / 6.0 ? p + (q - p) * 6 * t : t < 0.5 ? q : t < 2 / 3.0 ? p + (q - p) * (2 / 3.0 - t) * 6 : p
        }
        self.init(r: c(h + 1 / 3.0), g: c(h), b: c(h - 1 / 3.0), a: a)
    }
    /// Excel's tint: negative darkens, positive lightens.
    func tinted(_ t: Double) -> RGBA {
        guard t != 0 else { return self }
        let c = hsl
        return RGBA(h: c.h, s: c.s, l: t < 0 ? c.l * (1 + t) : c.l * (1 - t) + t, a: a)
    }
    private func linear(_ f: (Double) -> Double) -> RGBA {
        func go(_ v: Double) -> Double {
            let x = f(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
            let y = min(max(x, 0), 1)
            return y <= 0.0031308 ? y * 12.92 : 1.055 * pow(y, 1 / 2.4) - 0.055
        }
        return RGBA(r: go(r), g: go(g), b: go(b), a: a)
    }

    /// Applies DrawingML changes such as lumMod or tint, in order.
    func modified(by node: XNode) -> RGBA {
        var c = self
        for m in node.elements {
            let v = (m.double("val") ?? 0) / 100_000
            switch m.name {
            case "alpha": c.a = v
            case "alphaMod": c.a *= v
            case "shade": c = c.linear { $0 * v }
            case "tint": c = c.linear { $0 * v + 1 - v }
            case "lumMod", "lumOff", "satMod", "satOff", "hueMod", "hueOff", "lum", "sat":
                var h = c.hsl
                switch m.name {
                case "lumMod": h.l *= v
                case "lumOff": h.l += v
                case "lum": h.l = v
                case "satMod": h.s *= v
                case "satOff": h.s += v
                case "sat": h.s = v
                case "hueMod": h.h *= v
                default: h.h += v * 100_000 / 21_600_000
                }
                h.h -= h.h.rounded(.down)
                c = RGBA(h: h.h, s: h.s, l: h.l, a: c.a)
            case "gray": let l = c.luminance; c = RGBA(r: l, g: l, b: l, a: c.a)
            case "inv": c = RGBA(r: 1 - c.r, g: 1 - c.g, b: 1 - c.b, a: c.a)
            default: break
            }
        }
        return c
    }
    static let named: [String: String] = ["black": "000000", "white": "ffffff", "red": "ff0000", "green": "008000", "blue": "0000ff", "yellow": "ffff00", "cyan": "00ffff", "magenta": "ff00ff", "gray": "808080", "grey": "808080",
        "darkBlue": "00008b", "dkBlue": "00008b", "darkCyan": "008b8b", "dkCyan": "008b8b", "darkGreen": "006400", "dkGreen": "006400", "darkMagenta": "8b008b", "dkMagenta": "8b008b", "darkRed": "8b0000", "dkRed": "8b0000",
        "darkYellow": "808000", "darkGray": "808080", "dkGray": "a9a9a9", "lightGray": "c0c0c0", "ltGray": "d3d3d3", "orange": "ffa500", "purple": "800080", "brown": "a52a2a", "pink": "ffc0cb", "navy": "000080", "teal": "008080",
        "silver": "c0c0c0", "gold": "ffd700", "lime": "00ff00", "maroon": "800000", "olive": "808000", "aqua": "00ffff", "fuchsia": "ff00ff", "indigo": "4b0082", "violet": "ee82ee", "tan": "d2b48c", "ltBlue": "add8e6", "ltGreen": "90ee90", "ltYellow": "ffffe0"]
}

/// Theme colors, fonts and the fill and line styles that shapes refer to by number.
struct Theme {
    var colors: [String: RGBA] = ["dk1": RGBA(r: 0, g: 0, b: 0), "lt1": RGBA(r: 1, g: 1, b: 1)]
    var majorFont = "", minorFont = ""
    var fills: [XNode] = [], lines: [XNode] = [], backgrounds: [XNode] = []
    init() {}
    init(_ x: XNode?) {
        self.init()
        guard let e = x?.first("themeElements") else { return }
        for c in e.first("clrScheme")?.elements ?? [] {
            if let v = c.first("srgbClr")?["val"] ?? c.first("sysClr")?["lastClr"], let color = RGBA(hex: v) { colors[c.name] = color }
        }
        majorFont = e.at("fontScheme", "majorFont", "latin")?["typeface"] ?? ""
        minorFont = e.at("fontScheme", "minorFont", "latin")?["typeface"] ?? ""
        fills = e.at("fmtScheme", "fillStyleLst")?.elements ?? []
        lines = e.at("fmtScheme", "lnStyleLst")?.elements ?? []
        backgrounds = e.at("fmtScheme", "bgFillStyleLst")?.elements ?? []
    }
    /// Colors in the order Excel numbers them.
    func indexed(_ i: Int) -> RGBA? {
        let order = ["lt1", "dk1", "lt2", "dk2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
        return order.indices.contains(i) ? colors[order[i]] : nil
    }
    func font(_ name: String) -> String { name.hasPrefix("+mj") ? majorFont : name.hasPrefix("+mn") ? minorFont : name }

    /// Reads any DrawingML color. `map` renames slide colors like bg1, `placeholder` stands in for phClr.
    func color(in node: XNode?, map: [String: String] = [:], placeholder: RGBA? = nil) -> RGBA? {
        for c in node?.elements ?? [] {
            var base: RGBA?
            switch c.name {
            case "srgbClr": base = RGBA(hex: c["val"] ?? "")
            case "sysClr": base = RGBA(hex: c["lastClr"] ?? "") ?? ((c["val"] ?? "").lowercased().contains("window") && c["val"] != "windowText" ? RGBA(r: 1, g: 1, b: 1) : RGBA(r: 0, g: 0, b: 0))
            case "prstClr": base = RGBA(hex: RGBA.named[c["val"] ?? ""] ?? RGBA.named[(c["val"] ?? "").lowercased()] ?? "000000")
            case "scrgbClr": base = RGBA(r: (c.double("r") ?? 0) / 100_000, g: (c.double("g") ?? 0) / 100_000, b: (c.double("b") ?? 0) / 100_000)
            case "hslClr": base = RGBA(h: (c.double("hue") ?? 0) / 21_600_000, s: (c.double("sat") ?? 0) / 100_000, l: (c.double("lum") ?? 0) / 100_000, a: 1)
            case "schemeClr":
                let v = c["val"] ?? ""
                if v == "phClr" { base = placeholder } else {
                    let standard = ["bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2"]
                    base = colors[map[v] ?? standard[v] ?? v]
                }
            default: continue
            }
            return base?.modified(by: c)
        }
        return nil
    }
}
