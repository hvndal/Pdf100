import Foundation

/// Excel workbooks and CSV files as tables, one after the other. Columns keep their own width, so a wide sheet is wider than the paper.
public enum SheetReader {
    /// More than this can't be laid out on a phone.
    static let cellLimit = 1_000_000

    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        let ext = (name as NSString).pathExtension.lowercased()
        if ["csv", "tsv", "tab", "txt"].contains(ext) || (!data.hasPrefix([0x50, 0x4B]) && !data.hasPrefix(CompoundFile.magic) && !["xlsx", "xlsm", "xltx", "xltm"].contains(ext)) { return try CSVPage.read(data, name: name) }
        return try Workbook(data, name: name).page()
    }
}

/// Plain tables from text files.
enum CSVPage {
    static func read(_ data: Data, name: String) throws -> HTMLBundle {
        let ext = (name as NSString).pathExtension.lowercased()
        let rows = try parse(TextDecoding.string(data), separator: ext == "tsv" || ext == "tab" ? "\t" : nil)
        let title = (name as NSString).deletingPathExtension
        let columns = rows.map(\.count).max() ?? 0
        guard columns > 0 else { throw FormatError(.damaged, "\(name.isEmpty ? "The file" : name) is empty.") }
        // Every row becomes as wide as the widest one, so a single long row can make a small file enormous.
        guard rows.count * columns <= SheetReader.cellLimit else { throw FormatError(.tooLarge, "The table has \(rows.count) rows and \(columns) columns, which is too large to lay out. Split it into smaller files first.") }
        // The first row is a header if it names every column and holds no numbers.
        let first = rows[0], header = rows.count > 1 && first.count == columns && first.allSatisfy { !$0.isEmpty && !isNumber($0) }
        var out = "<table>"
        func cells(_ row: [String], _ tag: String) -> String {
            var s = "<tr>"
            for i in 0..<columns {
                let v = i < row.count ? row[i] : ""
                s += "<\(tag)\(tag == "td" && isNumber(v) ? " class=\"n\"" : "")>" + HTML.escape(v).replacingOccurrences(of: "\n", with: "<br>") + "</\(tag)>"
            }
            return s + "</tr>\n"
        }
        if header { out += "<thead>" + cells(first, "th") + "</thead>" }
        out += "<tbody>"
        for r in header ? rows.dropFirst() : rows[...] { out += cells(r, "td") }
        out += "</tbody></table>"
        let css = HTML.reading + "body{font-size:9.5pt}table{margin:0}td,th{padding:3pt 5pt;max-width:260pt}.n{text-align:right;white-space:nowrap}\n"
        return HTMLBundle(html: HTML.document(title: title, css: css, body: out), title: title, notes: [TextDecoding.note(data)].compactMap { $0 })
    }
    static func isNumber(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count < 40, t.contains(where: \.isNumber) else { return false }
        return t.unicodeScalars.allSatisfy { "0123456789.,-+%$€£¥() \u{A0}'’−".unicodeScalars.contains($0) } && t.filter { $0 == "-" }.count < 2 && !t.dropFirst().contains("+") && !t.trimmingCharacters(in: CharacterSet(charactersIn: "-+$€£¥%()")).contains(" ")
    }

    static func parse(_ text: String, separator: Character? = nil) throws -> [[String]] {
        var u = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").utf8)
        var sep = separator?.asciiValue
        // Excel's own hint for the separator.
        if u.count > 5, String(decoding: u[..<4], as: UTF8.self).lowercased() == "sep=", u[5] == 10 { sep = u[4]; u.removeFirst(6) }
        let s = sep ?? sniff(u)
        var rows: [[String]] = [], row: [String] = [], field: [UInt8] = [], quoted = false, i = 0, count = 0
        while i < u.count {
            let b = u[i]
            if quoted {
                if b == 34 { if i + 1 < u.count, u[i + 1] == 34 { field.append(34); i += 1 } else { quoted = false } } else { field.append(b) }
            } else if b == 34, field.allSatisfy({ $0 == 32 }) { quoted = true; field = [] }
            else if b == s { row.append(String(decoding: field, as: UTF8.self)); field = [] }
            else if b == 10 {
                row.append(String(decoding: field, as: UTF8.self)); field = []
                count += row.count
                guard count <= SheetReader.cellLimit else { throw FormatError(.tooLarge, "The table has more than a million cells. Split it into smaller files first.") }
                rows.append(row); row = []
            } else { field.append(b) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(String(decoding: field, as: UTF8.self)); rows.append(row) }
        while let last = rows.last, last.allSatisfy(\.isEmpty) { rows.removeLast() }
        // Columns that are empty all the way down come from trailing separators.
        let used = max(rows.map { ($0.lastIndex { !$0.isEmpty } ?? 0) + 1 }.max() ?? 1, 1)
        for i in rows.indices where rows[i].count > used { rows[i].removeLast(rows[i].count - used) }
        return rows
    }
    /// The separator that splits the first lines most evenly.
    private static func sniff(_ u: [UInt8]) -> UInt8 {
        var best: (score: Double, sep: UInt8) = (0, 44)
        for s in [44, 59, 9, 124] as [UInt8] {
            var counts: [Int] = [], n = 0, quoted = false
            for b in u.prefix(200_000) {
                if b == 34 { quoted.toggle() } else if !quoted, b == s { n += 1 } else if !quoted, b == 10 { counts.append(n); n = 0; if counts.count == 50 { break } }
            }
            if counts.isEmpty || n > 0 { counts.append(n) }
            let filled = counts.filter { $0 > 0 }
            guard !filled.isEmpty else { continue }
            let usual = Dictionary(grouping: filled) { $0 }.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }
            let score = Double(usual?.value.count ?? 0) / Double(counts.count) * (1 + min(Double(usual?.key ?? 0), 20) / 100)
            if score > best.score + 0.001 { best = (score, s) }
        }
        return best.sep
    }
}

final class Workbook {
    private struct Font { var css = CSS(); var size = 11.0; var bold = false }
    struct Look { var css = CSS(); var format = "General"; var horizontal = "general"; var wrap = false; var size = 11.0; var bold = false; var hasFill = false; var border: [String: String] = [:]; var visible = true; var shrink = false; var rotation = 0 }
    private struct Cell { var style: Int; var html = "", text = ""; var kind: Character = " "; var number: Double?; var color: String?; var link: String? }
    private struct Row { var cells: [Int: Cell] = [:]; var height: Double?; var hidden = false; var style = 0 }
    private struct Merge { var top, left, bottom, right: Int }

    private let package: OfficePackage, part: String, name: String, theme: Theme
    private var looks: [Look] = [], differential: [XNode] = [], strings: [(html: String, text: String)] = []
    private var palette: [String] = [], uses1904 = false
    private var fontList: [Font] = []
    private let drawing: Drawing
    private var cellCount = 0
    private var classes: [String: String] = [:], classCSS = ""
    /// What the person should know about the result, each once.
    private var notes: [String] = []
    private func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    init(_ data: Data, name: String) throws {
        package = try OfficePackage(data, name: name); self.name = name
        part = package.target(of: "", type: "officeDocument") ?? "xl/workbook.xml"
        if part.hasSuffix(".bin") { throw FormatError(.unsupported, "\(name) is a binary workbook. Save it as .xlsx, then try again.") }
        guard package.zip.contains(part) else { throw FormatError.damaged(name) }
        theme = Theme(package.optionalXML(package.target(of: part, type: "theme")))
        drawing = Drawing(package: package, store: Drawing.Store(), theme: theme, part: part)
        readStyles(package.optionalXML(package.target(of: part, type: "styles")))
        try readStrings()
    }

    // MARK: Styles

    private static let standardPalette = ["000000", "ffffff", "ff0000", "00ff00", "0000ff", "ffff00", "ff00ff", "00ffff", "000000", "ffffff", "ff0000", "00ff00", "0000ff", "ffff00", "ff00ff", "00ffff", "800000", "008000", "000080", "808000", "800080", "008080", "c0c0c0", "808080", "9999ff", "993366", "ffffcc", "ccffff", "660066", "ff8080", "0066cc", "ccccff", "000080", "ff00ff", "ffff00", "00ffff", "800080", "800000", "008080", "0000ff", "00ccff", "ccffff", "ccffcc", "ffff99", "99ccff", "ff99cc", "cc99ff", "ffcc99", "3366ff", "33cccc", "99cc00", "ffcc00", "ff9900", "ff6600", "666699", "969696", "003366", "339966", "003300", "333300", "993300", "993366", "333399", "333333"]

    private func color(_ n: XNode?) -> RGBA? {
        guard let n else { return nil }
        var c: RGBA?
        if let v = n["rgb"] { c = RGBA(hex: v) } else if let t = n.int("theme") { c = theme.indexed(t) } else if let i = n.int("indexed"), palette.indices.contains(i) { c = RGBA(hex: palette[i]) }
        return n.double("tint").map { t in c?.tinted(min(max(t, -1), 1)) } ?? c
    }
    private func font(_ f: XNode?) -> Font {
        var out = Font()
        guard let f else { return out }
        if let n = f.first("name")?["val"] ?? f.first("rFont")?["val"] { out.css["font-family"] = HTML.font(n) }
        out.size = min(max(f.first("sz")?.double("val") ?? 11, 1), 409)
        out.css["font-size"] = HTML.pt(out.size)
        if f.first("b")?.isOn == true { out.css["font-weight"] = "bold"; out.bold = true }
        if f.first("i")?.isOn == true { out.css["font-style"] = "italic" }
        if let c = color(f.first("color")), c.hex != "#000000" { out.css["color"] = c.hex }
        var lines: [String] = []
        if let u = f.first("u"), u["val"] != "none" { lines.append("underline") }
        if f.first("strike")?.isOn == true { lines.append("line-through") }
        if !lines.isEmpty { out.css["text-decoration"] = lines.joined(separator: " ") + (f.first("u")?["val"]?.hasPrefix("double") == true ? " double" : "") }
        switch f.first("vertAlign")?["val"] { case "superscript": out.css["vertical-align"] = "super"; case "subscript": out.css["vertical-align"] = "sub"; default: break }
        return out
    }
    private func fill(_ f: XNode?, differential: Bool = false) -> String? {
        if let g = f?.first("gradientFill") {
            let stops = g.all("stop").compactMap { s in color(s.first("color")).map { "\($0.hex) \(HTML.n((s.double("position") ?? 0) * 100))%" } }
            guard stops.count > 1 else { return nil }
            return g["type"] == "path" ? "radial-gradient(\(stops.joined(separator: ",")))" : "linear-gradient(\(HTML.n((g.double("degree") ?? 0) + 90))deg,\(stops.joined(separator: ",")))"
        }
        guard let p = f?.first("patternFill") else { return nil }
        // Conditional formats keep a solid color in the background slot.
        if differential { return (color(p.first("bgColor")) ?? color(p.first("fgColor")))?.hex }
        let kind = p["patternType"] ?? "none"
        guard kind != "none" else { return nil }
        let front = color(p.first("fgColor")) ?? RGBA(r: 0, g: 0, b: 0)
        if kind == "solid" { return front.hex }
        let back = color(p.first("bgColor")) ?? RGBA(r: 1, g: 1, b: 1)
        let k = ["gray0625": 0.06, "gray125": 0.125, "lightGray": 0.25, "mediumGray": 0.5, "darkGray": 0.75][kind] ?? (kind.hasPrefix("light") ? 0.25 : 0.5)
        return RGBA(r: back.r + (front.r - back.r) * k, g: back.g + (front.g - back.g) * k, b: back.b + (front.b - back.b) * k).hex
    }
    private func border(_ b: XNode?) -> [String: String] {
        var out: [String: String] = [:]
        for (side, other) in [("left", "start"), ("right", "end"), ("top", "top"), ("bottom", "bottom")] {
            guard let n = b?.first(side) ?? b?.first(other), let s = n["style"], s != "none" else { continue }
            let line: String = switch s { case "medium": "1.5pt solid"; case "thick": "2.25pt solid"; case "double": "2.25pt double"; case "dotted", "hair": ".5pt dotted"; case "dashed", "dashDot", "dashDotDot": ".75pt dashed"; case "mediumDashed", "mediumDashDot", "mediumDashDotDot", "slantDashDot": "1.5pt dashed"; default: ".75pt solid" }
            out[side] = line + " " + (color(n.first("color"))?.hex ?? "#000000")
        }
        return out
    }

    private func readStyles(_ x: XNode?) {
        palette = Workbook.standardPalette
        for (i, c) in (x?.at("colors", "indexedColors")?.all("rgbColor") ?? []).enumerated() where i < palette.count { palette[i] = String((c["rgb"] ?? "00000000").suffix(6)) }
        var formats = NumberFormat.builtIn()
        for f in x?.first("numFmts")?.all("numFmt") ?? [] { if let i = f.int("numFmtId"), let c = f["formatCode"] { formats[i] = c } }
        fontList = (x?.first("fonts")?.all("font") ?? []).map(font)
        let fills = (x?.first("fills")?.all("fill") ?? []).map { fill($0) }, borders = (x?.first("borders")?.all("border") ?? []).map(border)
        differential = x?.first("dxfs")?.all("dxf") ?? []
        for xf in x?.first("cellXfs")?.all("xf") ?? [] {
            var l = Look()
            if let f = fontList[safe: xf.int("fontId") ?? 0] { l.css = f.css; l.size = f.size; l.bold = f.bold }
            if let f = fills[safe: xf.int("fillId") ?? 0] ?? nil { l.css["background"] = f; l.hasFill = true }
            l.border = borders[safe: xf.int("borderId") ?? 0] ?? [:]
            l.format = formats[xf.int("numFmtId") ?? 0] ?? "General"
            if let a = xf.first("alignment") {
                l.horizontal = a["horizontal"] ?? "general"; l.wrap = ["1", "true"].contains(a["wrapText"]); l.shrink = ["1", "true"].contains(a["shrinkToFit"])
                switch a["vertical"] { case "top": l.css["vertical-align"] = "top"; case "center", "distributed", "justify": l.css["vertical-align"] = "middle"; default: break }
                if let i = a.double("indent"), i > 0 { let pad = HTML.pt(min(i, 50) * 6.75 + 2); if l.horizontal == "right" { l.css["padding-right"] = pad } else { l.css["padding-left"] = pad } }
                l.rotation = a.int("textRotation") ?? 0
            }
            switch l.horizontal { case "center", "centerContinuous": l.css["text-align"] = "center"; case "right": l.css["text-align"] = "right"; case "left", "fill": l.css["text-align"] = "left"; case "justify", "distributed": l.css["text-align"] = "justify"; l.wrap = true; default: break }
            if l.wrap { l.css["white-space"] = "pre-wrap" }
            looks.append(l)
        }
        if looks.isEmpty { looks = [Look()] }
    }

    private func readStrings() throws {
        // Without this part every text in the workbook would silently be gone, so damage must not pass for "has none".
        guard let path = package.target(of: part, type: "sharedStrings"), package.zip.contains(path) else { return }
        var scan = XMLScanner(try package.zip.data(path)), depth = 0
        var plain = "", html = "", inText = false, inPhonetic = false, rich: XNode?
        while true {
            switch try scan.next() {
            case .open(let empty):
                depth += empty ? 0 : 1
                switch scan.name {
                case "si": plain = ""; html = ""; if empty { strings.append(("", "")) }
                case "t": inText = !empty && !inPhonetic
                case "rPh": inPhonetic = !empty
                case "r": rich = nil
                case "rPr": rich = XNode("rPr")
                default: if let r = rich { rich = XNode("rPr", r.elements + [XNode(scan.name, [], scan.attributes)]) }
                }
            case .close:
                depth -= 1
                switch scan.name {
                case "si":
                    strings.append((html, plain)); plain = ""; html = ""; rich = nil
                    guard strings.count <= 4_000_000 else { throw FormatError(.tooLarge, "The workbook has too much text to lay out.") }
                case "t": inText = false
                case "rPh": inPhonetic = false
                case "r": rich = nil
                default: break
                }
            case .text:
                guard inText else { break }
                let t = Workbook.unescape(scan.text)
                plain += t
                let e = HTML.escape(t)
                if let r = rich, !r.elements.isEmpty { html += "<span\(font(r).css.attribute)>\(e)</span>" } else { html += e }
            case .end: return
            }
        }
    }
    /// Excel writes control characters as _x000D_.
    private static func unescape(_ s: String) -> String {
        guard s.contains("_x") else { return s }
        var out = "", c = Array(s), i = 0
        while i < c.count {
            if c[i] == "_", i + 6 < c.count, c[i + 1] == "x", c[i + 6] == "_", let v = UInt32(String(c[(i + 2)..<(i + 6)]), radix: 16), let u = Unicode.Scalar(v) {
                if v != 13 { out.unicodeScalars.append(u) }
                i += 7
            } else { out.append(c[i]); i += 1 }
        }
        c = []
        return out
    }

    // MARK: Sheets

    func page() throws -> HTMLBundle {
        let book = try package.xml(part)
        uses1904 = ["1", "true"].contains(book.first("workbookPr")?["date1904"])
        let links = package.links(of: part)
        var body = ""
        drawing.cells = { [self] in cells($0) }
        let all = book.first("sheets")?.all("sheet") ?? []
        guard !all.isEmpty else { throw FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) isn't an Excel workbook.") }
        for s in all { if let id = s["r:id"], let l = links[id], let n = s["name"] { sheetPaths[n] = l.target } }
        var titles: [Int: String] = [:], printed: [Int: String] = [:]
        for d in book.first("definedNames")?.all("definedName") ?? [] {
            guard let i = d.int("localSheetId") else { continue }
            if d["name"] == "_xlnm.Print_Titles" { titles[i] = d.string } else if d["name"] == "_xlnm.Print_Area" { printed[i] = d.string }
        }
        let shown = all.enumerated().filter { ($0.element["state"] ?? "visible") == "visible" }
        for (i, s) in shown.isEmpty ? Array(all.enumerated()) : shown {
            guard let id = s["r:id"], let link = links[id] else { continue }
            guard package.zip.contains(link.target) else { throw FormatError.damaged(name) }
            let title = s["name"] ?? "Sheet \(i + 1)"
            let html: String
            if link.type == "chartsheet" { html = chartSheet(link.target) } else {
                let areas = printed[i].map(Workbook.printAreas) ?? []
                if areas.isEmpty, printed[i] != nil { note("The print area of \(title) couldn't be read, so the whole sheet is shown.") }
                html = try areas.isEmpty ? sheet(link.target, titles: titles[i]) : areas.map { try sheet(link.target, titles: titles[i], area: $0) }.filter { !$0.isEmpty }.joined(separator: "<div style=\"break-before:page;page-break-before:always\"></div>\n")
                if !areas.isEmpty, try leavesOut(link.target, areas) { note("Cells outside the print area were left out.") }
            }
            if html.isEmpty { continue }
            body += "<h2\(body.isEmpty ? "" : " class=\"b\"")>\(HTML.escape(title))</h2>\n\(html)\n"
        }
        guard !body.isEmpty else { throw FormatError(.unsupported, notes.isEmpty ? "The workbook is empty." : "The print area is empty. Clear it in the spreadsheet, then try again.") }
        let title = package.coreTitle.isEmpty ? (name as NSString).deletingPathExtension : package.coreTitle
        let standard = fontList.first ?? Font()
        let css = "body{\(standard.css.text);line-height:1.2}\nh2{font:bold 13pt/1.3 -apple-system,Helvetica,Arial,sans-serif;color:#1b1a1c;margin:0 0 8pt;break-after:avoid;page-break-after:avoid}\nh2.b{break-before:page;page-break-before:always}\ntable{border-collapse:collapse;table-layout:fixed;border-spacing:0}\ntd{position:relative;padding:1pt 2pt;vertical-align:bottom;white-space:pre;overflow-wrap:anywhere;box-sizing:border-box}\ntable.g td{border:.5pt solid #d9d9dd}\np{white-space:pre-wrap}\na{color:inherit;text-decoration:inherit}\n" + classCSS
        return HTMLBundle(html: HTML.document(title: title, css: css, body: body), resources: drawing.store.files.files, title: title, notes: package.zip.damageNotes() + notes)
    }

    private func chartSheet(_ path: String) -> String {
        guard let target = package.target(of: path, type: "drawing"), let x = package.optionalXML(target) else { return "" }
        drawing.part = target
        return x.elements.compactMap { a in a.at("graphicFrame", "graphic", "graphicData").flatMap { drawing.graphic($0, 640, 420, hooks: Drawing.Hooks()) } }.joined()
    }

    static func column(_ s: Substring) -> Int? {
        var n = 0
        for u in s.utf8 { guard u | 32 >= 97, u | 32 <= 122, n < 1000 else { return nil }; n = n * 26 + Int(u | 32) - 96 }
        return n > 0 && n <= 16384 ? n - 1 : nil
    }
    static func reference(_ s: String) -> (row: Int, column: Int)? {
        let t = s.filter { $0 != "$" }, letters = t.prefix { $0.isLetter }
        guard let c = column(letters), let r = Int(t.dropFirst(letters.count)), r > 0, r <= 1_048_576 else { return nil }
        return (r - 1, c)
    }
    typealias Area = (top: Int, left: Int, bottom: Int, right: Int)
    /// The cells in `'My sheet'!$A$1:$C$5,'My sheet'!$E:$F`. Empty if a part can't be read.
    static func printAreas(_ s: String) -> [Area] {
        var parts = [""], quoted = false
        for c in s {
            if c == "'" { quoted.toggle() }
            if c == ",", !quoted { parts.append("") } else { parts[parts.count - 1].append(c) }
        }
        let areas = parts.compactMap { part -> Area? in
            let cells = part.split(separator: "!").last.map(String.init) ?? ""
            if let a = area(cells) { return a }
            // Whole rows or whole columns
            let ends = cells.filter { $0 != "$" }.split(separator: ":")
            guard ends.count == 2 else { return nil }
            if let a = Int(ends[0]), let b = Int(ends[1]), a > 0, b > 0 { return (min(a, b) - 1, 0, max(a, b) - 1, 16_383) }
            if let a = column(ends[0]), let b = column(ends[1]) { return (0, min(a, b), 1_048_575, max(a, b)) }
            return nil
        }
        return areas.count == parts.count ? areas : []
    }
    static func area(_ s: String) -> Area? {
        let p = s.split(separator: ":").map(String.init)
        guard let a = p.first.flatMap(reference), let b = p.last.flatMap(reference) else { return nil }
        return (min(a.row, b.row), min(a.column, b.column), max(a.row, b.row), max(a.column, b.column))
    }

    /// What a sheet's file says, before anything is laid out.
    private final class Content {
        var rows: [Int: Row] = [:], merges: [Merge] = [], widths: [(first: Int, last: Int, width: Double, hidden: Bool, style: Int)] = []
        var defaultWidth: Double?, baseWidth = 8.0, grid = true, rtl = false, frozen = 0, defaultHeight: Double?
        var rules: [XNode] = []
        /// Formulas that the file holds no result for.
        var hasOpenFormulas = false
    }
    private var contents: [String: Content] = [:], sheetPaths: [String: String] = [:]

    private func content(_ path: String) throws -> Content {
        if let known = contents[path] { return known }
        let x = Content(), data = try package.zip.data(path)
        var links: [(area: String, id: String?, location: String?)] = []
        var rowIndex = -1, columnIndex = -1, cell = Cell(style: 0), type = "", value = "", inline = "", inValue = false, inInline = false, formula = "", inFormula = false, sawValue = false
        var stack: [XNode] = []
        let relations = package.links(of: path)

        var scan = XMLScanner(data)
        func attribute(_ key: String) -> String? { scan.attributes.first { $0.name == key }?.value }
        func number(_ key: String) -> Int? { attribute(key).flatMap { Int($0) } }
        func real(_ key: String) -> Double? { attribute(key).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
        func flag(_ key: String) -> Bool { ["1", "true"].contains(attribute(key)) }
        func finish() {
            guard rowIndex >= 0, columnIndex >= 0 else { return }
            let look = looks[safe: cell.style] ?? looks[0]
            switch type {
            case "s": if let i = Int(value), let s = strings[safe: i] { cell.text = s.text; cell.html = s.html; cell.kind = "t" }
            case "inlineStr", "str":
                let s = Workbook.unescape(type == "str" ? value : inline.isEmpty ? value : inline)
                cell.text = s; cell.html = HTML.escape(s); cell.kind = "t"
            case "b": cell.text = value == "1" || value == "true" ? "TRUE" : "FALSE"; cell.html = cell.text; cell.kind = "b"
            case "e": cell.text = value; cell.html = HTML.escape(value); cell.kind = "b"
            case "d":
                cell.text = value; cell.html = HTML.escape(value); cell.kind = "n"
                if let v = Workbook.serial(value, uses1904: uses1904) { cell.number = v; cell.text = NumberFormat.text(v, look.format, uses1904: uses1904); cell.html = HTML.escape(cell.text) }
            default:
                guard !value.isEmpty, let v = Double(value) else { break }
                let shown = NumberFormat.show(v, look.format, uses1904: uses1904)
                cell.number = v; cell.text = shown.text; cell.html = HTML.escape(shown.text); cell.color = shown.color; cell.kind = "n"
            }
            // Some programs save formulas without their results. Showing the formula beats an empty cell.
            // An empty value means the same, except for text, where the result can be empty.
            if value.isEmpty, type != "inlineStr", !(type == "str" && sawValue), !formula.isEmpty {
                x.hasOpenFormulas = true
                cell.text = "=" + formula; cell.html = HTML.escape(cell.text); cell.kind = "t"
            }
            if cell.kind == "t", look.format != "General" { let t = NumberFormat.text(cell.text, look.format); if t != cell.text { cell.text = t; cell.html = HTML.escape(t) } }
            x.rows[rowIndex, default: Row()].cells[columnIndex] = cell
            cellCount += 1
        }
        loop: while true {
            switch try scan.next() {
            case .open(let empty):
                if !stack.isEmpty {
                    // Conditional formats are small, so they are kept as a tree.
                    let n = XNode(scan.name, [], scan.attributes)
                    if empty { let p = stack.removeLast(); stack.append(XNode(p.name, p.children + [n], p.attributes)) } else { stack.append(n) }
                    continue
                }
                switch scan.name {
                case "row":
                    rowIndex = number("r").map { $0 - 1 } ?? rowIndex + 1; columnIndex = -1
                    guard rowIndex >= 0, rowIndex < 1_048_576 else { throw FormatError.damaged(name) }
                    let h = real("ht"), hidden = flag("hidden"), s = flag("customFormat") ? number("s") ?? 0 : 0
                    if h != nil || hidden || s != 0 { x.rows[rowIndex, default: Row()].height = h.map { min(max($0, 0), 409) }; x.rows[rowIndex]?.hidden = hidden; x.rows[rowIndex]?.style = s }
                case "c":
                    columnIndex = attribute("r").flatMap(Workbook.reference)?.column ?? columnIndex + 1
                    cell = Cell(style: max(number("s") ?? 0, 0)); type = attribute("t") ?? "n"; value = ""; inline = ""; formula = ""; sawValue = false
                    if empty { finish() }
                    guard cellCount <= SheetReader.cellLimit else { throw FormatError(.tooLarge, "The workbook has more than a million cells. Delete what isn't needed, then try again.") }
                case "v": inValue = !empty; sawValue = true
                case "t": inInline = !empty
                case "f": inFormula = !empty
                case "col":
                    if let a = number("min"), let b = number("max"), a > 0, b >= a { x.widths.append((a - 1, min(b, 16384) - 1, real("width") ?? 8.43, flag("hidden"), number("style") ?? 0)) }
                case "sheetFormatPr": x.defaultWidth = real("defaultColWidth"); x.baseWidth = real("baseColWidth") ?? 8; x.defaultHeight = real("defaultRowHeight")
                case "sheetView": if attribute("showGridLines") == "0" || attribute("showGridLines") == "false" { x.grid = false }; x.rtl = flag("rightToLeft")
                case "pane": if attribute("state")?.hasPrefix("frozen") == true { x.frozen = real("ySplit").map { Int(min(max($0, 0), 100)) } ?? 0 }
                case "mergeCell": if let a = attribute("ref").flatMap(Workbook.area) { x.merges.append(Merge(top: a.top, left: a.left, bottom: a.bottom, right: a.right)) }
                case "hyperlink": if let r = attribute("ref") { links.append((r, scan.attributes.first { $0.name.hasSuffix(":id") }?.value, attribute("location"))) }
                case "conditionalFormatting": if !empty, x.rules.count < 2000 { stack = [XNode(scan.name, [], scan.attributes)] }
                default: break
                }
            case .close:
                if let last = stack.popLast() {
                    if let p = stack.popLast() { stack.append(XNode(p.name, p.children + [last], p.attributes)) } else { x.rules.append(last) }
                    continue
                }
                switch scan.name {
                case "c": finish()
                case "v": inValue = false
                case "f": inFormula = false
                case "t": inInline = false
                default: break
                }
            case .text:
                if let p = stack.popLast() { stack.append(XNode(p.name, p.children + [XNode(text: scan.text)], p.attributes)) } else if inFormula { formula += scan.text } else if inValue { value += scan.text } else if inInline { inline += scan.text }
            case .end: break loop
            }
        }
        for l in links {
            guard let a = Workbook.area(l.area), let id = l.id, let target = relations[id].flatMap({ HTML.link($0.target) }) else { continue }
            for r in a.top...min(a.bottom, a.top + 200) { for c in a.left...min(a.right, a.left + 50) { x.rows[r]?.cells[c]?.link = target } }
        }
        contents[path] = x
        return x
    }

    /// The cells a chart refers to, as in 'My sheet'!$B$2:$B$9.
    private func cells(_ formula: String) -> [(number: Double?, text: String)] {
        guard let mark = formula.lastIndex(of: "!") else { return [] }
        var sheet = String(formula[..<mark])
        if sheet.hasPrefix("'") { sheet = String(sheet.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        guard let path = sheetPaths[sheet], let a = Workbook.area(String(formula[formula.index(after: mark)...])), let x = try? content(path) else { return [] }
        var out: [(number: Double?, text: String)] = []
        for r in a.top...min(a.bottom, a.top + 5000) { for c in a.left...min(a.right, a.left + 500) { let v = x.rows[r]?.cells[c]; out.append((v?.number, v?.text ?? "")) } }
        return out
    }

    /// Whether any visible cell with something in it lies outside of these areas.
    private func leavesOut(_ path: String, _ areas: [Area]) throws -> Bool {
        try content(path).rows.contains { r, row in !row.hidden && row.cells.contains { c, cell in !cell.text.isEmpty && !areas.contains { r >= $0.top && r <= $0.bottom && c >= $0.left && c <= $0.right } } }
    }

    private func sheet(_ path: String, titles: String?, area: Area? = nil) throws -> String {
        let x = try content(path)
        if x.hasOpenFormulas { note("Some formulas had no saved result, so the formula is shown. Open and save the file in a spreadsheet app, then try again.") }
        // Rows that repeat on every page
        var repeated: (first: Int, last: Int)?
        if let t = titles?.split(separator: ",").compactMap({ $0.split(separator: "!").last.map { $0.filter { $0 != "$" } } }).first(where: { $0.allSatisfy { $0.isNumber || $0 == ":" } }) {
            let p = t.split(separator: ":").compactMap { Int($0) }
            if let a = p.first, let b = p.last, a > 0, b >= a { repeated = (a - 1, b - 1) }
        }
        // Only the print area is laid out, below the rows that repeat.
        let reach = area ?? (0, 0, 1_048_575, 16_383)
        func isIn(_ r: Int) -> Bool { r >= reach.top && r <= reach.bottom || repeated.map { r >= $0.first && r <= $0.last } ?? false }
        let rows = area == nil ? x.rows : x.rows.filter { isIn($0.key) }.mapValues { row in var row = row; row.cells = row.cells.filter { $0.key >= reach.left && $0.key <= reach.right }; return row }
        let merges = area == nil ? x.merges : x.merges.compactMap { m in
            let top = isIn(m.top) ? m.top : max(m.top, reach.top)
            let inside = Merge(top: top, left: max(m.left, reach.left), bottom: min(m.bottom, max(reach.bottom, top)), right: min(m.right, reach.right))
            return inside.top <= inside.bottom && inside.left <= inside.right ? inside : nil
        }
        let widths = x.widths, defaultWidth = x.defaultWidth, baseWidth = x.baseWidth, grid = x.grid, rtl = x.rtl, frozen = x.frozen, defaultHeight = x.defaultHeight, rules = x.rules
        // How far the sheet reaches: everything with content, plus formatting that touches it.
        var lastRow = -1, lastColumn = -1
        for (r, row) in rows { for (c, x) in row.cells where !x.text.isEmpty { lastRow = max(lastRow, r); lastColumn = max(lastColumn, c) } }
        let covered = lastRow >= 0
        for m in merges where covered && m.top <= lastRow && m.left <= lastColumn { lastRow = max(lastRow, min(m.bottom, lastRow + 100)); lastColumn = max(lastColumn, min(m.right, lastColumn + 50)) }
        let drawings = anchors(package.target(of: path, type: "drawing"))
        func styled(_ s: Int) -> Bool { looks[safe: s].map { $0.hasFill || !$0.border.isEmpty } ?? false }
        if covered {
            while let next = rows[lastRow + 1], next.cells.contains(where: { $0.key <= lastColumn && styled($0.value.style) }) { lastRow += 1 }
            // Text in the last column may run on, so there is a little more paper for it.
            var spare = 0.0
            for (r, row) in rows where r <= lastRow { if let c = row.cells[lastColumn], c.kind == "t", let l = looks[safe: c.style], !l.wrap, ["general", "left"].contains(l.horizontal) { spare = max(spare, TextWidth.of(c.text, size: l.size, bold: l.bold) + 6 - 48) } }
            if spare > 0 { lastColumn = min(lastColumn + Int((min(spare, 380) / 48).rounded(.up)), 16_383) }
            while lastColumn < 16_383, rows.contains(where: { $0.key <= lastRow && ($0.value.cells[lastColumn + 1].map { styled($0.style) } ?? false) }) { lastColumn += 1 }
        }
        func rawWidth(_ c: Int) -> Double {
            if let w = widths.first(where: { c >= $0.first && c <= $0.last }) { return w.hidden ? 0 : ((min(max(w.width, 0), 255) * 7).rounded(.down)) * 0.75 }
            return ((defaultWidth ?? baseWidth + 0.71) * 7 + (defaultWidth == nil ? 3 : 0)).rounded(.down) * 0.75
        }
        let usualHeight = min(max(defaultHeight ?? 15, 5), 409)
        func rawHeight(_ r: Int) -> Double { guard let row = rows[r] else { return usualHeight }; return row.hidden ? 0 : row.height ?? usualHeight }
        // Pictures and charts need room too.
        var placed: [Int: [Int: [(x: Double, y: Double, width: Double, html: String)]]] = [:]
        for d in drawings {
            var x = d.x, y = d.y, c = d.column, r = d.row
            var w = d.width, h = d.height
            if let to = d.to {
                w = -x + to.x; h = -y + to.y
                for k in c..<max(c, min(to.column, c + 2000)) { w += rawWidth(k) }
                for k in r..<max(r, min(to.row, r + 5000)) { h += rawHeight(k) }
            }
            guard w > 0.5, h > 0.5 else { continue }
            let html = d.draw(w, h)
            if html.isEmpty { continue }
            while x > rawWidth(c), c < d.column + 500 { x -= rawWidth(c); c += 1 }
            while y > rawHeight(r), r < d.row + 2000 { y -= rawHeight(r); r += 1 }
            var right = c, bottom = r, left = x + w, below = y + h
            while left > rawWidth(right), right < c + 500 { left -= rawWidth(right); right += 1 }
            while below > rawHeight(bottom), bottom < r + 2000 { below -= rawHeight(bottom); bottom += 1 }
            guard right >= reach.left, bottom >= reach.top, c <= reach.right, r <= reach.bottom else { continue }
            while c < reach.left { x -= rawWidth(c); c += 1 }
            while r < reach.top { y -= rawHeight(r); r += 1 }
            lastRow = max(lastRow, bottom); lastColumn = max(lastColumn, right)
            placed[r, default: [:]][c, default: []].append((x, y, w, html))
        }
        lastRow = min(lastRow, max(reach.bottom, repeated?.last ?? 0)); lastColumn = min(lastColumn, reach.right)
        guard lastRow >= 0, lastColumn >= reach.left else { return "" }
        guard lastColumn < 4000 else { throw FormatError(.tooLarge, "The sheet has too many columns to lay out.") }

        // Hidden columns disappear, the rest get at least the room their numbers need.
        var column = (0...lastColumn).map { $0 < reach.left ? 0 : rawWidth($0) }
        for (r, row) in rows where r <= lastRow && !row.hidden {
            for (c, x) in row.cells where c <= lastColumn && column[c] > 0 && x.kind == "n" {
                let l = looks[safe: x.style] ?? looks[0]
                if l.wrap || l.shrink || l.rotation != 0 { continue }
                let need = TextWidth.of(x.text, size: l.size, bold: l.bold) + 5
                if need > column[c], need < 400, !merges.contains(where: { $0.top <= r && r <= $0.bottom && $0.left <= c && c <= $0.right }) { column[c] = need }
            }
        }
        let visible = column.indices.filter { column[$0] > 0 }
        guard !visible.isEmpty else { return "" }
        let hasBorders = rows.contains { $0.value.cells.contains { !(looks[safe: $0.value.style]?.border.isEmpty ?? true) } }
        let tables = package.links(of: path).values.filter { $0.type == "table" }.compactMap { package.optionalXML($0.target) }.compactMap(TableStyle.init)
        let conditions = Conditions(rules, differential: differential, color: { [self] in color($0) }) { r, c in x.rows[r]?.cells[c].map { ($0.number, $0.text) } }
        if conditions.skipsRules { note("Some colors or icons that follow rules in the sheet were left out.") }

        // Merged areas by their visible corner
        var starts: [Int: [Int: (rows: Int, columns: Int, merge: Merge)]] = [:], hiddenCells = Set<Int>()
        let key = { (r: Int, c: Int) in r << 14 | c }
        for m in merges where m.top <= lastRow && m.left <= lastColumn {
            let rowsIn = (m.top...min(m.bottom, lastRow)).filter { rawHeight($0) > 0 || rows[$0]?.hidden != true }, columnsIn = (m.left...min(m.right, lastColumn)).filter { column[$0] > 0 }
            guard let r0 = rowsIn.first, let c0 = columnsIn.first, rowsIn.count * columnsIn.count < 2_000_000 else { continue }
            starts[r0, default: [:]][c0] = (rowsIn.count, columnsIn.count, m)
            for r in rowsIn { for c in columnsIn { hiddenCells.insert(key(r, c)) } }
            hiddenCells.remove(key(r0, c0))
        }

        var headRows = 0
        if let repeated { if repeated.first <= rows.keys.min() ?? 0 { headRows = repeated.last + 1 } } else if frozen > 0, frozen <= 6, reach.top == 0 { headRows = frozen }
        if headRows > lastRow || (0..<headRows).contains(where: { r in starts[r]?.values.contains { $0.merge.bottom >= headRows } ?? false }) { headRows = 0 }

        var out = "<table\(grid && !hasBorders ? " class=\"g\"" : "") style=\"width:\(HTML.pt(visible.reduce(0) { $0 + column[$1] }))\(rtl ? ";direction:rtl" : "")\"><colgroup>"
        out += visible.map { "<col style=\"width:\(HTML.pt(column[$0]))\">" }.joined() + "</colgroup>\n" + (headRows > 0 ? "<thead>" : "")
        let columnStyle = (0...lastColumn).map { c in max(widths.first { c >= $0.first && c <= $0.last }?.style ?? 0, 0) }
        var blank = 0, written = 0
        for r in 0...lastRow {
            if headRows > 0, r == headRows { out += "</thead><tbody>" }
            let row = rows[r]
            if row?.hidden == true || !isIn(r) { continue }
            // Long empty stretches would only print white pages.
            if row?.cells.isEmpty ?? true, placed[r] == nil, starts[r] == nil, !hiddenCells.contains(key(r, visible[0])) { blank += 1; if blank > 60 { continue } } else { blank = 0 }
            out += "<tr style=\"height:\(HTML.pt(max(rawHeight(r), 1)))\">"
            written += visible.count
            guard written <= SheetReader.cellLimit * 2 else { throw FormatError(.tooLarge, "The sheet is too large to lay out. Delete what isn't needed, then try again.") }
            var i = 0
            while i < visible.count {
                let c = visible[i]
                if hiddenCells.contains(key(r, c)) { i += 1; continue }
                var cell = row?.cells[c] ?? Cell(style: row?.style ?? 0)
                if row?.cells[c] == nil, row?.style ?? 0 == 0 { cell.style = columnStyle[c] }
                let l = looks[safe: cell.style] ?? looks[0]
                var css = l.css, spanC = 1, spanR = 1, sides = l.border
                if let m = starts[r]?[c] {
                    spanC = m.columns; spanR = m.rows
                    if let corner = rows[m.merge.top]?.cells[m.merge.left], r != m.merge.top || c != m.merge.left { cell = corner }
                    // The far edges of a merged area belong to its last cells.
                    if let b = rows[m.merge.top]?.cells[m.merge.right].flatMap({ looks[safe: $0.style]?.border["right"] }) { sides["right"] = b }
                    if let b = rows[m.merge.bottom]?.cells[m.merge.left].flatMap({ looks[safe: $0.style]?.border["bottom"] }) { sides["bottom"] = b }
                }
                for t in tables { t.apply(&css, &sides, row: r, column: c, theme: theme, own: l) }
                for (k, v) in sides.sorted(by: { $0.key < $1.key }) { css["border-" + k] = v }
                if let color = cell.color, let v = RGBA(hex: color) { css["color"] = v.hex }
                if l.horizontal == "general" { if cell.kind == "n" { css["text-align"] = "right" } else if cell.kind == "b" { css["text-align"] = "center" } }
                var html = cell.html
                let extra = conditions.look(r, c)
                if let e = extra {
                    if let d = e.dxf {
                        for item in font(d.first("font")).css.items where !["font-size", "font-family"].contains(item.key) { css[item.key] = item.value }
                        if let f = fill(d.first("fill"), differential: true) { css["background"] = f }
                        for (k, v) in border(d.first("border")) { css["border-" + k] = v }
                    }
                    if let b = e.background { css["background"] = b }
                }
                var width = 0.0
                for k in i..<min(i + spanC, visible.count) { width += column[visible[k]] }
                if l.rotation != 0, !html.isEmpty {
                    let up = l.rotation <= 90
                    html = l.rotation == 255 ? "<div style=\"writing-mode:vertical-rl;text-orientation:upright;display:inline-block\">\(html)</div>" : l.rotation == 90 || l.rotation == 180 ? "<div style=\"writing-mode:vertical-rl;\(up ? "transform:rotate(180deg);" : "")display:inline-block\">\(html)</div>" : "<div style=\"transform:rotate(\(up ? -l.rotation : l.rotation - 90)deg);transform-origin:center;display:inline-block\">\(html)</div>"
                } else if cell.kind == "t", !l.wrap {
                    let need = TextWidth.of(cell.text, size: l.size, bold: l.bold) + 4
                    if need > width {
                        // Long text runs over empty cells to its right, as in Excel. If there are none it wraps instead of being cut.
                        if starts[r]?[c] == nil, ["general", "left"].contains(l.horizontal), !cell.text.contains("\n") {
                            var k = i + 1
                            while k < visible.count, need > width {
                                let n = visible[k], other = row?.cells[n]
                                if hiddenCells.contains(key(r, n)) || starts[r]?[n] != nil || !(other?.text.isEmpty ?? true) || styled(other?.style ?? 0) || placed[r]?[n] != nil { break }
                                width += column[n]; k += 1
                            }
                            spanC = k - i
                        }
                        if need > width { css["white-space"] = "pre-wrap" }
                    }
                }
                if l.format == ";;;" { html = "" }
                if let link = cell.link, !html.isEmpty { html = "<a href=\"\(HTML.escape(link))\">\(html)</a>" }
                for p in placed[r]?[c] ?? [] { html += "<div style=\"position:absolute;z-index:1;left:\(HTML.pt(p.x));top:\(HTML.pt(p.y));width:\(HTML.pt(p.width));white-space:normal;text-align:left\">\(p.html)</div>" }
                let k = name(of: css)
                out += "<td\(k.isEmpty ? "" : " class=\"\(k)\"")\(spanC > 1 ? " colspan=\"\(spanC)\"" : "")\(spanR > 1 ? " rowspan=\"\(spanR)\"" : "")>\(html)</td>"
                i += max(spanC, 1)
            }
            out += "</tr>\n"
        }
        return out + (headRows > 0 ? "</tbody>" : "") + "</table>"
    }
    /// Cells that look the same share a class.
    private func name(of css: CSS) -> String {
        let t = css.text
        if t.isEmpty { return "" }
        if let k = classes[t] { return k }
        let k = "s\(classes.count)"
        classes[t] = k
        classCSS += "td.\(k){\(t)}\n"
        return k
    }

    /// An ISO date as a spreadsheet's day number.
    static func serial(_ s: String, uses1904: Bool) -> Double? {
        let p = s.split { "-T:Z.".contains($0) }.compactMap { Double($0) }
        guard p.count >= 3, s.contains("-"), p.allSatisfy({ abs($0) < 100_000 }) else { return nil }
        let y = Int(p[0]), m = Int(min(max(p[1], 1), 12)), d = Int(p[2])
        guard (1900...9999).contains(y) else { return nil }
        let yy = m <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400, doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        let time = ((p.count > 3 ? p[3] : 0) * 3600 + (p.count > 4 ? p[4] : 0) * 60 + (p.count > 5 ? p[5] : 0)) / 86400
        return Double(days + (uses1904 ? 24107 : 25569)) + time
    }

    // MARK: Pictures and charts

    private struct Anchor { var row, column: Int; var x, y: Double; var width = 0.0, height = 0.0; var to: (row: Int, column: Int, x: Double, y: Double)?; var draw: (Double, Double) -> String }
    private func anchors(_ path: String?) -> [Anchor] {
        guard let path, let x = package.optionalXML(path) else { return [] }
        var hooks = Drawing.Hooks()
        hooks.text = { [self] n, w, h, outline in shapeText(n, w, h, outline) }
        return x.elements.prefix(2000).compactMap { a in
            func corner(_ n: XNode?) -> (row: Int, column: Int, x: Double, y: Double)? {
                guard let n, let r = n.first("row").flatMap({ Int($0.string) }), let c = n.first("col").flatMap({ Int($0.string) }), (0..<1_048_576).contains(r), (0..<16384).contains(c) else { return nil }
                func offset(_ k: String) -> Double { min(max((n.first(k).flatMap { Double($0.string) } ?? 0) / 12700, 0), 5000) }
                return (r, c, offset("colOff"), offset("rowOff"))
            }
            let content = a.elements.first { ["pic", "sp", "cxnSp", "grpSp", "graphicFrame", "AlternateContent"].contains($0.name) }
            guard let content else { return nil }
            let draw = { [self] (w: Double, h: Double) -> String in
                drawing.part = path
                if content.name == "graphicFrame", let data = content.at("graphic", "graphicData") { return drawing.graphic(data, w, h, hooks: hooks) ?? "" }
                // The anchor says how large the drawing is, whatever the shape itself remembers.
                var s = Drawing.Space()
                let shape = content.name == "AlternateContent" ? (content.first("Choice") ?? content.first("Fallback"))?.elements.first ?? content : content
                let xfrm = (shape.first("grpSpPr") ?? shape.first("spPr"))?.first("xfrm")
                if let off = xfrm?.first("off"), let ext = xfrm?.first("ext"), let cx = ext.double("cx"), let cy = ext.double("cy") {
                    s.sx = cx > 0 ? w / cx : s.sx; s.sy = cy > 0 ? h / cy : s.sy
                    s.dx = -(off.double("x") ?? 0) * s.sx; s.dy = -(off.double("y") ?? 0) * s.sy
                }
                let inner = drawing.render(content, s, place: Drawing.Box(x: 0, y: 0, w: w, h: h), hooks: hooks)
                return inner.isEmpty ? "" : "<div style=\"position:relative;width:\(HTML.pt(w));height:\(HTML.pt(h))\">\(inner)</div>"
            }
            let ext = a.first("ext")
            let w = min(max((ext?.double("cx") ?? 0) / 12700, 0), 5000), h = min(max((ext?.double("cy") ?? 0) / 12700, 0), 5000)
            if a.name == "absoluteAnchor", let p = a.first("pos") { return Anchor(row: 0, column: 0, x: min(max((p.double("x") ?? 0) / 12700, 0), 5000), y: min(max((p.double("y") ?? 0) / 12700, 0), 5000), width: w, height: h, draw: draw) }
            guard let from = corner(a.first("from")) else { return nil }
            return Anchor(row: from.row, column: from.column, x: from.x, y: from.y, width: w, height: h, to: corner(a.first("to")), draw: draw)
        }
    }
    private func shapeText(_ n: XNode, _ w: Double, _ h: Double, _ outline: Geometry.Outline) -> String {
        guard let body = n.first("txBody") else { return "" }
        var text = ShapeText(drawing: drawing)
        text.bodies = [body.first("bodyPr")].compactMap { $0 }
        text.color = drawing.color(n.at("style", "fontRef")) ?? RGBA(r: 0, g: 0, b: 0)
        text.standardSize = 11
        return text.html(body, height: h, width: w, inset: outline.inset)
    }
}

/// The built-in table looks: colored header, striped rows.
private struct TableStyle {
    let area: (top: Int, left: Int, bottom: Int, right: Int)
    let kind: String, number: Int, header: Bool, totals: Bool, stripes: Bool, first: Bool, last: Bool
    init?(_ x: XNode) {
        guard let a = x["ref"].flatMap(Workbook.area), let info = x.first("tableStyleInfo"), let name = info["name"], name.hasPrefix("TableStyle") else { return nil }
        let rest = name.dropFirst(10), k = String(rest.prefix { $0.isLetter })
        guard let n = Int(rest.dropFirst(k.count)), n > 0 else { return nil }
        area = a; kind = k; number = n; header = (x.int("headerRowCount") ?? 1) > 0; totals = (x.int("totalsRowCount") ?? 0) > 0
        stripes = info["showRowStripes"] == "1"; first = info["showFirstColumn"] == "1"; last = info["showLastColumn"] == "1"
    }
    func apply(_ css: inout CSS, _ sides: inout [String: String], row: Int, column: Int, theme: Theme, own: Workbook.Look) {
        guard row >= area.top, row <= area.bottom, column >= area.left, column <= area.right else { return }
        let i = (number - 1) % 7, main = (i == 0 ? theme.colors["dk1"] : theme.colors["accent\(i)"]) ?? RGBA(r: 0.27, g: 0.45, b: 0.77)
        let isHeader = header && row == area.top, isTotal = totals && row == area.bottom, group = (number - 1) / 7
        let odd = (row - area.top - (header ? 1 : 0)) % 2 == 0
        func paint(_ c: RGBA) { if !own.hasFill { css["background"] = c.hex } }
        func text(_ c: String) { if own.css["color"] == nil { css["color"] = c } }
        let pale = i == 0 ? RGBA(r: 0.85, g: 0.85, b: 0.85) : main.tinted(0.8)
        func side(_ k: String, _ v: String) { if sides[k] == nil { sides[k] = v } }
        if isHeader || isTotal || (first && column == area.left) || (last && column == area.right) { css["font-weight"] = "bold" }
        let line = ".75pt solid \(main.hex)", soft = ".75pt solid \((i == 0 ? main : main.tinted(0.4)).hex)"
        if kind == "Light" {
            if group == 1 { if isHeader { paint(main); text("#ffffff") } else if stripes { side("top", line) } } else {
                if isHeader { side("bottom", line) }
                if stripes, odd, !isHeader, !isTotal, group == 0 { paint(pale) }
            }
            if row == area.top { side("top", line) }
            if row == area.bottom { side("bottom", line) }
            if group > 0 { if column == area.left { side("left", line) }; if column == area.right { side("right", line) } }
            if group == 2 { side("top", line); side("left", line); side("right", line); side("bottom", line) }
        } else {
            let strong = kind == "Dark"
            if isHeader { if group != 3 { paint(strong ? RGBA(r: 0, g: 0, b: 0) : main); text("#ffffff") } else { paint(pale) } }
            else if isTotal { side("top", "2.25pt double \(main.hex)") }
            else if strong { paint(stripes && odd ? main.tinted(-0.25) : main); text("#ffffff") }
            else if group == 1 { paint(odd && stripes ? main.tinted(0.6) : main.tinted(0.8)); side("top", ".75pt solid #ffffff"); side("left", ".75pt solid #ffffff") }
            else if stripes, odd { paint(group == 2 ? RGBA(r: 0.85, g: 0.85, b: 0.85) : pale) }
            if group == 0 { side("top", soft); side("bottom", soft); if column == area.left { side("left", soft) }; if column == area.right { side("right", soft) } }
        }
    }
}

/// Conditional formats. Of the rules with formulas only simple comparisons are followed.
private final class Conditions {
    /// Some rules ask for more than can be worked out here.
    private(set) var skipsRules = false
    struct Look { var dxf: XNode?; var background: String? }
    private struct Rule { var areas: [(top: Int, left: Int, bottom: Int, right: Int)]; var node: XNode; var dxf: XNode?; var values: [Double]; var texts: [String: Int]; var priority: Int }
    private var rules: [Rule] = []
    private let value: (Int, Int) -> (Double?, String)?
    private let color: (XNode) -> RGBA?

    init(_ list: [XNode], differential: [XNode], color: @escaping (XNode) -> RGBA?, _ value: @escaping (Int, Int) -> (Double?, String)?) {
        self.value = value; self.color = color
        for f in list {
            let areas = (f["sqref"] ?? "").split(separator: " ").compactMap { Workbook.area(String($0)) }
            for r in f.all("cfRule") where rules.count < 500 {
                let type = r["type"] ?? ""
                let known = ["cellIs", "expression", "colorScale", "dataBar", "containsText", "notContainsText", "beginsWith", "endsWith", "top10", "aboveAverage", "duplicateValues", "uniqueValues", "containsBlanks", "notContainsBlanks", "containsErrors"].contains(type)
                guard known, type != "cellIs" && type != "expression" || Conditions.isSimple(r) else { skipsRules = true; continue }
                var values: [Double] = [], texts: [String: Int] = [:]
                if ["colorScale", "dataBar", "top10", "aboveAverage", "duplicateValues", "uniqueValues"].contains(type) {
                    var seen = 0
                    for a in areas { for row in a.top...a.bottom { for c in a.left...a.right {
                        seen += 1
                        if seen > 300_000 { break }
                        guard let v = value(row, c) else { continue }
                        if let n = v.0 { values.append(n) }
                        if !v.1.isEmpty { texts[v.1.lowercased(), default: 0] += 1 }
                    }; if seen > 300_000 { break } } }
                    values.sort()
                }
                rules.append(Rule(areas: areas, node: r, dxf: r.int("dxfId").flatMap { differential[safe: $0] }, values: values, texts: texts, priority: r.int("priority") ?? 0))
            }
        }
        rules.sort { $0.priority < $1.priority }
    }

    /// Splits `$B1="late"` at its comparison. Nil if there is anything else.
    private static func comparison(_ formula: String) -> (left: String, sign: String, right: String)? {
        var left = "", sign = "", right = "", quoted = false
        for c in formula {
            if c == "\"" { quoted.toggle() }
            if !quoted, "<>=".contains(c) { if !right.isEmpty { return nil }; if !(sign.isEmpty && left.trimmingCharacters(in: .whitespaces).isEmpty) { sign.append(c) } } else if sign.isEmpty { left.append(c) } else { right.append(c) }
        }
        let a = left.trimmingCharacters(in: .whitespaces), b = right.trimmingCharacters(in: .whitespaces)
        return ["=", "<>", "<", "<=", ">", ">="].contains(sign) && isOperand(a) && isOperand(b) ? (a, sign, b) : nil
    }
    private static func quoted(_ s: String) -> String? { s.count > 1 && s.hasPrefix("\"") && s.hasSuffix("\"") ? String(s.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"").lowercased() : nil }
    private static func isOperand(_ s: String) -> Bool { Double(s) != nil || quoted(s) != nil || Workbook.reference(s) != nil || ["TRUE", "FALSE"].contains(s.uppercased()) }
    private static func isSimple(_ rule: XNode) -> Bool {
        let formulas = rule.all("formula").map { $0.string.trimmingCharacters(in: .whitespaces) }
        return rule["type"] == "expression" ? formulas.first.flatMap(comparison) != nil : !formulas.isEmpty && formulas.allSatisfy(isOperand)
    }
    /// A number, a text or the cell a formula names, seen from the first cell of its area.
    private func operand(_ s: String, _ r: Int, _ c: Int, _ rule: Rule) -> (number: Double?, text: String) {
        if let n = Double(s) { return (n, s) }
        if let t = Conditions.quoted(s) { return (nil, t) }
        guard let at = Workbook.reference(s) else { return (nil, s.lowercased()) }
        let marks = s.split(separator: "$", omittingEmptySubsequences: false)
        let fixedColumn = s.hasPrefix("$"), fixedRow = marks.count > (fixedColumn ? 2 : 1), top = rule.areas.map(\.top).min() ?? 0, left = rule.areas.map(\.left).min() ?? 0
        let v = value(fixedRow ? at.row : at.row + r - top, fixedColumn ? at.column : at.column + c - left)
        return (v?.0 ?? (v?.1.isEmpty ?? true ? 0 : nil), (v?.1 ?? "").lowercased())
    }
    private static func holds(_ a: (number: Double?, text: String), _ sign: String, _ b: (number: Double?, text: String)) -> Bool {
        let order: Int
        // An empty cell counts as zero next to a number and as no text next to a text.
        if let x = a.number, let y = b.number { order = x < y ? -1 : x > y ? 1 : 0 }
        else if a.number == nil || a.text.isEmpty, b.number == nil || b.text.isEmpty { order = a.text < b.text ? -1 : a.text > b.text ? 1 : 0 }
        // Every text is larger than every number.
        else { order = a.number != nil ? -1 : 1 }
        switch sign { case "=": return order == 0; case "<>": return order != 0; case "<": return order < 0; case "<=": return order <= 0; case ">": return order > 0; default: return order >= 0 }
    }

    func look(_ r: Int, _ c: Int) -> Look? {
        guard !rules.isEmpty else { return nil }
        var out: Look?
        for rule in rules where rule.areas.contains(where: { r >= $0.top && r <= $0.bottom && c >= $0.left && c <= $0.right }) {
            let v = value(r, c), n = rule.node
            func side(_ i: Int) -> (number: Double?, text: String) { operand((n.all("formula")[safe: i]?.string ?? "").trimmingCharacters(in: .whitespaces), r, c, rule) }
            let text = (v?.1 ?? "").lowercased()
            var hit = false
            switch n["type"] ?? "" {
            case "cellIs":
                let op = n["operator"] ?? "", a = side(0)
                let signs = ["lessThan": "<", "lessThanOrEqual": "<=", "greaterThan": ">", "greaterThanOrEqual": ">=", "equal": "=", "notEqual": "<>"]
                if let sign = signs[op] { hit = (v?.0 != nil || a.number == nil) && Conditions.holds((v?.0, text), sign, a) } else if let x = v?.0, let p = a.number, let q = side(1).number {
                    let between = x >= min(p, q) && x <= max(p, q)
                    hit = op == "between" ? between : op == "notBetween" && !between
                }
            case "expression":
                guard let f = (n.first("formula")?.string).flatMap(Conditions.comparison) else { break }
                hit = Conditions.holds(operand(f.left, r, c, rule), f.sign, operand(f.right, r, c, rule))
            case "containsText": hit = n["text"].map { text.contains($0.lowercased()) } ?? false
            case "notContainsText": hit = n["text"].map { !text.contains($0.lowercased()) } ?? false
            case "beginsWith": hit = n["text"].map { text.hasPrefix($0.lowercased()) } ?? false
            case "endsWith": hit = n["text"].map { text.hasSuffix($0.lowercased()) } ?? false
            case "containsBlanks": hit = text.isEmpty
            case "notContainsBlanks": hit = !text.isEmpty
            case "containsErrors": hit = text.hasPrefix("#") && v?.0 == nil && (text.hasSuffix("!") || text.hasSuffix("?") || text == "#n/a")
            case "duplicateValues": hit = (rule.texts[text] ?? 0) > 1
            case "uniqueValues": hit = rule.texts[text] == 1
            case "top10":
                guard let x = v?.0, !rule.values.isEmpty else { break }
                let rank = max(n.int("rank") ?? 10, 1), count = n["percent"] == "1" ? max(1, rule.values.count * min(rank, 100) / 100) : min(rank, rule.values.count)
                hit = n["bottom"] == "1" ? x <= rule.values[count - 1] : x >= rule.values[rule.values.count - count]
            case "aboveAverage":
                guard let x = v?.0, !rule.values.isEmpty else { break }
                let mean = rule.values.reduce(0, +) / Double(rule.values.count), same = n["equalAverage"] == "1" && x == mean
                hit = (n["aboveAverage"] == "0" ? x < mean : x > mean) || same
            case "colorScale", "dataBar":
                guard let x = v?.0, let scale = n.first("colorScale") ?? n.first("dataBar"), let low = rule.values.first, let high = rule.values.last else { break }
                let points = scale.all("cfvo").map { p -> Double in
                    let k = p.double("val") ?? 0
                    switch p["type"] {
                    case "min": return low; case "max": return high; case "percent": return low + (high - low) * k / 100
                    case "percentile": let at = Double(rule.values.count - 1) * min(max(k, 0), 100) / 100, i = Int(at); return rule.values[i] + (rule.values[min(i + 1, rule.values.count - 1)] - rule.values[i]) * (at - Double(i))
                    default: return k
                    }
                }
                let colors = scale.all("color").map { color($0) ?? RGBA(r: 0.39, g: 0.75, b: 0.48) }
                if scale.name == "colorScale", points.count == colors.count, points.count > 1 {
                    var i = 0
                    while i < points.count - 2, x > points[i + 1] { i += 1 }
                    let k = points[i + 1] > points[i] ? min(max((x - points[i]) / (points[i + 1] - points[i]), 0), 1) : 0, a = colors[i], b = colors[i + 1]
                    out = Look(dxf: out?.dxf, background: out?.background ?? RGBA(r: a.r + (b.r - a.r) * k, g: a.g + (b.g - a.g) * k, b: a.b + (b.b - a.b) * k).hex)
                } else if scale.name == "dataBar", let color = colors.first, points.count > 1 {
                    let from = min(points[0], 0), share = points[1] > from ? min(max((x - from) / (points[1] - from), 0), 1) * 90 : 0
                    out = Look(dxf: out?.dxf, background: out?.background ?? "linear-gradient(90deg,\(color.hex) \(HTML.n(share))%,transparent \(HTML.n(share))%)")
                }
            default: break
            }
            if hit {
                if out?.dxf == nil { out = Look(dxf: rule.dxf, background: out?.background) }
                if n["stopIfTrue"] == "1" { break }
            }
        }
        return out
    }
}
