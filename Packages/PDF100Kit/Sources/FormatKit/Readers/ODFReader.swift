import Foundation

/// OpenDocument text, spreadsheets and presentations, as LibreOffice writes them.
public enum ODFReader {
    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        let content: XNode, styles: XNode?, package: OfficePackage?
        if data.hasPrefix([0x50, 0x4B]) {
            let p = try OfficePackage(data, name: name)
            if let m = p.optionalXML("META-INF/manifest.xml"), m.find("encryption-data") != nil { throw FormatError.locked(name) }
            guard p.zip.contains("content.xml") else { throw FormatError.damaged(name) }
            package = p; content = try p.xml("content.xml"); styles = p.optionalXML("styles.xml")
        } else {
            // Flat files hold everything in one piece of XML.
            guard let x = try? XNode.parse(data), x.name == "document" else { throw FormatError.damaged(name) }
            package = nil; content = x; styles = nil
        }
        guard let body = content.first("body")?.elements.first else { throw FormatError.damaged(name) }
        let page = ODFPage(package, content: content, styles: styles, name: name)
        switch body.name {
        case "text": return page.textDocument(body)
        case "spreadsheet": return try page.spreadsheet(body)
        case "presentation", "drawing": return try page.presentation(body)
        default: throw FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) isn't a text, spreadsheet or presentation.")
        }
    }
}

final class ODFPage {
    typealias Look = ODFStyles.Look
    struct Context {
        var width = 480.0, depth = 0
        /// Text settings of the shape around, instead of the document's standard paragraph.
        var shape: (text: Look, paragraph: Look)?
        var scale = 1.0
        /// Name of the outline style without its level, for placeholders with levels.
        var outline: String?
        var plain = false
    }

    let package: OfficePackage?, styles: ODFStyles, name: String, drawing: Drawing, meta: XNode?
    private var base = CSS()
    private var counters: [String: [Int]] = [:]
    private var notes: [(label: String, body: XNode, kind: String)] = [], noteCount = [0, 0]
    private var pageNumber = "", pageName = "", declarations: [String: String] = [:], first = true
    private var pictureCount = 0
    /// What the person should know about the result, each once.
    private var remarks: [String] = []
    private var margins = PageMargins(), inMargin = false
    private func remark(_ text: String) { if !remarks.contains(text) { remarks.append(text) } }
    /// Styles of the paragraphs before and after the current one, as the author named them.
    private var before = "", next: [ObjectIdentifier: String] = [:]

    init(_ package: OfficePackage?, content: XNode, styles x: XNode?, name: String) {
        self.package = package; self.name = name
        styles = ODFStyles(content: content, styles: x)
        drawing = Drawing(package: package ?? OfficePackage.empty, store: Drawing.Store(), theme: Theme(), part: "")
        meta = package?.optionalXML("meta.xml")?.first("meta") ?? content.first("meta")
    }
    private var title: String {
        let t = meta?.first("title")?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? (name as NSString).deletingPathExtension : t
    }

    // MARK: Text documents

    func textDocument(_ body: XNode) -> HTMLBundle {
        base = styles.textCSS(styles.look("paragraph", nil, "text-properties"))
        if base["font-size"] == nil { base["font-size"] = "12pt" }
        if base["font-family"] == nil { base["font-family"] = HTML.font("Liberation Serif") }
        base["line-height"] = "1.2"
        var width = 482.0, columns = 1, gap = 0.0
        if let m = styles.masters["Standard"] ?? styles.masterOrder.first.flatMap({ styles.masters[$0] }), let p = m["style:page-layout-name"].flatMap({ styles.pages[$0] })?.first("page-layout-properties") {
            func length(_ k: String, _ standard: Double) -> Double { p[k].flatMap(ODFStyles.points) ?? standard }
            let side = length("fo:margin", 56.7)
            width = min(max(length("fo:page-width", 595) - length("fo:margin-left", side) - length("fo:margin-right", side), 72), 5000)
            if let c = p.first("columns"), let n = c.int("fo:column-count"), n > 1, n < 10 { columns = n; gap = c["fo:column-gap"].flatMap(ODFStyles.points) ?? 18 }
        }
        order(body)
        var html = blocks(body.elements, Context(width: columns > 1 ? (width - gap * Double(columns - 1)) / Double(columns) : width))
        if columns > 1 { html = "<div style=\"column-count:\(columns);column-gap:\(HTML.pt(gap))\">\(html)</div>" }
        html += noteList()
        readMargins(body, width)
        html = margins.around(html)
        let language = styles.look("paragraph", nil, "text-properties")["fo:language"].flatMap { $0 == "none" || $0 == "zxx" ? nil : $0 } ?? ""
        return HTMLBundle(html: HTML.document(title: title, language: language, css: sheet, body: html), resources: drawing.store.files.files, title: title, notes: (package?.zip.damageNotes() ?? []) + margins.notes)
    }
    /// The header and footer of the first page.
    private func readMargins(_ body: XNode, _ width: Double) {
        func start(_ n: XNode) -> XNode? { for e in n.elements { if e.name == "p" || e.name == "h" { return e }; if let p = start(e) { return p } }; return nil }
        var style = start(body)?["text:style-name"], named: XNode?, steps = 0
        while named == nil, let s = style, let x = styles.node("paragraph", s), steps < 20 { named = x["style:master-page-name"].flatMap { styles.masters[$0] }; style = x["style:parent-style-name"]; steps += 1 }
        let standard = styles.masters["Standard"] ?? styles.masterOrder.first.flatMap { styles.masters[$0] }
        let pages = [named, standard].compactMap { $0 }
        func versions(_ kind: String) -> [XNode] { pages.flatMap { m in ["-first", ""].compactMap { m.first(kind + $0) } }.filter { $0["style:display"] != "false" } }
        inMargin = true; styles.inMaster = true
        defer { inMargin = false; styles.inMaster = false }
        var shown: [String] = []
        func read(_ n: XNode) -> String { shown.append(n.string.filter(\.isLetter)); return blocks(n.elements, Context(width: width)) }
        let header = PageMargins.first(versions("header"), read), footer = PageMargins.first(versions("footer"), read)
        margins.header = header; margins.footer = footer
        let all = Set(body.findAll("p").compactMap { $0["text:style-name"] } + body.findAll("h").compactMap { $0["text:style-name"] }).compactMap { styles.node("paragraph", $0)?["style:master-page-name"] }.compactMap { styles.masters[$0] } + pages
        let others = all.flatMap { m in ["header", "footer"].flatMap { k in ["", "-first", "-left"].compactMap { m.first(k + $0) } } }.filter { $0["style:display"] != "false" }.map { $0.string.filter(\.isLetter) }
        margins.hasOthers = others.contains { $0.count > 12 && !shown.contains($0) }
    }
    private var sheet: String {
        "body{\(base.text)}\nh1,h2,h3,h4,h5,h6{font:inherit;margin:0;break-after:avoid;page-break-after:avoid}\np,.p{margin:0;white-space:pre-wrap;tab-size:36pt;orphans:2;widows:2}\n.p{position:relative}\ntable{border-collapse:collapse;border-spacing:0}\ntd{padding:0;vertical-align:top;overflow-wrap:break-word}\na{color:\(styles.look("text", "Internet_20_link", "text-properties")["fo:color"].flatMap { RGBA(hex: $0)?.hex } ?? "#0563c1")}\nsup,sub{line-height:0;font-size:65%}\nimg{vertical-align:bottom}\n"
    }
    private func noteList() -> String {
        guard !notes.isEmpty else { return "" }
        var out = "<div style=\"margin-top:18pt;border-top:.75pt solid #808080;width:144pt\"></div>\n", i = 0
        while i < notes.count, i < 50_000 {
            let n = notes[i]
            i += 1
            out += "<div id=\"n\(i)\" style=\"display:flex\"><div style=\"flex:none;min-width:14pt;padding-right:4pt\"><sup>\(HTML.escape(n.label))</sup></div><div style=\"flex:1\">\(blocks(n.body.elements, Context()))</div></div>\n"
        }
        return out
    }

    /// The style as the author named it, without the changes made by hand.
    private func authored(_ style: String?) -> String { style.map { s in styles.isAutomatic("paragraph", s) ? styles.node("paragraph", s)?["style:parent-style-name"] ?? s : s } ?? "" }
    private func order(_ n: XNode) {
        var last: XNode?, open = [n]
        while let x = open.popLast() {
            if x.name == "p" || x.name == "h" { if let last { next[ObjectIdentifier(last)] = authored(x["text:style-name"]) }; last = x } else { open.append(contentsOf: x.elements.reversed()) }
        }
    }

    // MARK: Blocks

    func blocks(_ nodes: [XNode], _ c: Context, list: (style: String?, level: Int)? = nil, label: String? = nil) -> String {
        guard c.depth < 80 else { return "" }
        var out = "", mark = label, frame = "", deeper = c
        deeper.depth += 1
        func close() { if !frame.isEmpty { out += "</div>\n"; frame = "" } }
        for n in nodes {
            switch n.name {
            case "p", "h":
                let p = paragraph(n, c, list: list, label: mark)
                mark = nil
                // Paragraphs with the same border and background share one box.
                if p.frame != frame { close(); if !p.frame.isEmpty { out += "<div style=\"\(HTML.escape(p.frame))\">"; frame = p.frame } } else if !frame.isEmpty, p.gap > 0 { out += "<div style=\"height:\(HTML.pt(p.gap))\"></div>" }
                // In shapes white space counts, so a new line would show.
                out += p.html + (c.shape == nil && !c.plain ? "\n" : "")
                first = false
            case "list": close(); out += listBlock(n, deeper, outer: list)
            case "table": close(); out += table(n, deeper) + "\n"
            case "section":
                guard n["text:display"] != "none" else { continue }
                close()
                let l = styles.look("section", n["text:style-name"], "section-properties"), cols = l.nodes["columns"], count = cols?.int("fo:column-count") ?? 1
                if count > 1, count < 10 {
                    let gap = cols?["fo:column-gap"].flatMap(ODFStyles.points) ?? cols?.all("column").dropFirst().first?["fo:start-indent"].flatMap(ODFStyles.points).map { $0 * 2 } ?? 14
                    var narrow = deeper
                    narrow.width = max((c.width - gap * Double(count - 1)) / Double(count), 40)
                    out += "<div style=\"column-count:\(count);column-gap:\(HTML.pt(gap))\">\(blocks(n.elements, narrow))</div>\n"
                } else { out += blocks(n.elements, deeper) }
            case "table-of-content", "illustration-index", "table-index", "object-index", "user-index", "alphabetical-index", "bibliography": close(); out += blocks(n.first("index-body")?.elements ?? [], deeper)
            case "index-title": close(); out += blocks(n.elements, deeper)
            case "numbered-paragraph": close(); out += listBlock(XNode("list", [XNode("list-item", n.elements.filter { $0.name != "number" }, n.attributes)], n.attributes), deeper, outer: nil)
            case "frame", "rect", "ellipse", "circle", "line", "polyline", "polygon", "path", "custom-shape", "connector", "g", "a", "regular-polygon", "measure":
                close(); let s = anchored(n, deeper); out += s.block + (s.inline.isEmpty ? "" : "<div>\(s.inline)</div>")
            case "tracked-changes", "sequence-decls", "variable-decls", "user-field-decls", "forms", "soft-page-break", "enhanced-geometry", "glue-point", "event-listeners", "title", "desc", "settings", "image-map", "database-ranges": break
            default: break
            }
        }
        close()
        return out
    }

    /// The nearest style that names a list, for paragraphs that bring their own.
    private func inherited(_ family: String, _ name: String?, _ key: String) -> String? { styles.chain(family, name).lazy.compactMap { $0[key] }.first }

    private func listBlock(_ n: XNode, _ c: Context, outer: (style: String?, level: Int)?) -> String {
        let level = min((outer?.level ?? 0) + 1, 10), style = n["text:style-name"] ?? outer?.style
        let key = style ?? "-"
        if outer == nil, n["text:continue-numbering"] != "true", n["text:continue-list"] == nil { counters[key] = nil }
        var out = "", c = c
        if let o = c.outline, var s = c.shape {
            // Levels of an outline placeholder have a style each.
            s.text.add(styles.look("presentation", "\(o)\(level)", "text-properties", defaults: false)); s.paragraph.add(styles.look("presentation", "\(o)\(level)", "paragraph-properties", defaults: false))
            c.shape = s
        }
        for item in n.elements where item.name == "list-item" || item.name == "list-header" {
            var label: String?
            let paragraph = item.elements.first
            if item.name == "list-item", paragraph?.name == "p" || paragraph?.name == "h" {
                let own = style ?? inherited("paragraph", paragraph?["text:style-name"], "style:list-style-name")
                label = count(own ?? "-", level, start: item.int("text:start-value"))
                if own == nil { label = nil }
                out += blocks(item.elements, c, list: (own, level), label: label ?? "")
            } else { out += blocks(item.elements, c, list: (style, level)) }
        }
        return out
    }
    private func levelStyle(_ list: XNode?, _ level: Int) -> XNode? { list?.elements.first { $0.int("text:level") == level && $0.name.contains("level-style") } }

    /// Counts one item and returns its number or bullet.
    private func count(_ style: String, _ level: Int, start: Int?, outline: Bool = false) -> String {
        let list = outline ? styles.outline : styles.list(style)
        var values = counters[style] ?? []
        func begin(_ l: Int) -> Int { (levelStyle(list, l)?.int("text:start-value") ?? 1) - 1 }
        while values.count < level { values.append(begin(values.count + 1)) }
        if values.count > level { values.removeSubrange(level...) }
        values[level - 1] = start ?? min(values[level - 1] + 1, 1_000_000)
        // Levels that were skipped still show their first number.
        for i in 0..<(level - 1) where values[i] == begin(i + 1) { values[i] += 1 }
        counters[style] = values
        guard let l = levelStyle(list, level) else { return "" }
        if l.name.hasSuffix("bullet") {
            let font = l.first("text-properties").flatMap { t in t["style:font-name"].map { styles.fonts[$0] ?? $0 } ?? t["fo:font-family"] } ?? ""
            return SymbolFont.text(l["text:bullet-char"] ?? "•", font: font).unicodeScalars.map { (0xE000...0xF8FF).contains($0.value) ? "•" : String($0) }.joined()
        }
        if l.name.hasSuffix("image") { return "•" }
        guard let format = l["style:num-format"], !format.isEmpty else { return (l["style:num-prefix"] ?? "") + (l["style:num-suffix"] ?? "") }
        let shown = min(max(l.int("text:display-levels") ?? 1, 1), level)
        let numbers = ((level - shown + 1)...level).compactMap { k -> String? in
            let f = levelStyle(list, k)?["style:num-format"] ?? ""
            return f.isEmpty ? nil : ODFPage.number(values[k - 1], f)
        }
        return (l["style:num-prefix"] ?? "") + numbers.joined(separator: ".") + (l["style:num-suffix"] ?? "")
    }
    static func number(_ n: Int, _ format: String) -> String {
        switch format { case "a": return WordNumbering.letters(n); case "A": return WordNumbering.letters(n).uppercased(); case "i": return WordNumbering.roman(n); case "I": return WordNumbering.roman(n).uppercased(); case "一, 二, 三, ...": return WordNumbering.text(n, "chineseCounting"); case "①, ②, ③, ...": return WordNumbering.text(n, "decimalEnclosedCircle"); default: return "\(n)" }
    }

    private func paragraph(_ n: XNode, _ c: Context, list: (style: String?, level: Int)?, label given: String?) -> (html: String, frame: String, gap: Double) {
        let style = n["text:style-name"]
        var text = Look(), para = Look()
        if let s = c.shape {
            text = s.text; para = s.paragraph
            text.add(styles.look("paragraph", style, "text-properties", defaults: false)); para.add(styles.look("paragraph", style, "paragraph-properties", defaults: false))
        } else { text = styles.look("paragraph", style, "text-properties"); para = styles.look("paragraph", style, "paragraph-properties") }
        var label = given, list = list
        let level = n.name == "h" ? min(max(n.int("text:outline-level") ?? 1, 1), 10) : 0
        if n.name == "h", list == nil, n["text:is-list-header"] != "true" {
            // Headings can be numbered by the outline, or by a list their style names.
            if let own = inherited("paragraph", style, "style:list-style-name") { if !own.isEmpty { list = (own, inherited("paragraph", style, "style:list-level").flatMap { Int($0) } ?? level); label = count(own, list?.level ?? 1, start: nil) } } else if let l = levelStyle(styles.outline, level), l["style:num-format"]?.isEmpty == false {
                label = count("outline", level, start: n.int("text:start-value"), outline: true)
            }
        }

        let textCSS = styles.textCSS(text, scale: c.scale)
        let size = textCSS["font-size"].flatMap(ODFStyles.points) ?? base["font-size"].flatMap(ODFStyles.points) ?? 12
        var css = textCSS
        css["background"] = nil; css["vertical-align"] = nil
        css = c.shape == nil && c.depth == 0 && !c.plain ? css.minus(base) : css
        switch para["fo:text-align"] { case "center": css["text-align"] = "center"; case "end", "right": css["text-align"] = "right"; case "justify": css["text-align"] = "justify"; case "start", "left": css["text-align"] = "left"; default: break }
        if para["style:writing-mode"]?.hasPrefix("rl") == true { css["direction"] = "rtl"; if para["fo:text-align"] == "start" || para["fo:text-align"] == nil { css["text-align"] = "right" } else if para["fo:text-align"] == "end" { css["text-align"] = "left" } }
        if let h = para["fo:line-height"], h != "normal" { if h.hasSuffix("%") { if let v = Double(h.dropLast()), v > 0 { css["line-height"] = HTML.n(v / 100 * 1.2) } } else if let v = ODFStyles.points(h), v > 0 { css["line-height"] = HTML.pt(v * c.scale) } }
        if let v = para["style:line-height-at-least"].flatMap(ODFStyles.points), v > size * 1.2 { css["line-height"] = HTML.pt(v) }
        func length(_ k: String) -> Double? { para[k].flatMap(ODFStyles.points).map { min(max($0, -2000), 2000) } }
        // Neighbors of the same style can go without the space between them.
        let tight = para["style:contextual-spacing"] == "true", common = authored(style)
        let closeUp = tight && c.shape == nil && before == common
        before = common
        let isLast = tight && c.shape == nil && next[ObjectIdentifier(n)] == common
        if !closeUp, let v = length("fo:margin-top"), v > 0 { css["margin-top"] = HTML.pt(v * c.scale) }
        if !isLast, let v = length("fo:margin-bottom"), v > 0 { css["margin-bottom"] = HTML.pt(v * c.scale) }

        var left = length("fo:margin-left") ?? 0, indent = length("fo:text-indent") ?? 0, labelWidth = 0.0, distance = 0.0, follow = "listtab", bulletCSS = CSS(), align = "left"
        if let list, let l = levelStyle(list.style.flatMap(styles.list), list.level) ?? (label != nil && list.style == nil ? levelStyle(styles.outline, level) : nil) {
            let p = l.first("list-level-properties"), modern = p?["text:list-level-position-and-space-mode"] == "label-alignment" ? p?.first("list-level-label-alignment") : nil
            if let modern {
                follow = modern["text:label-followed-by"] ?? "listtab"
                // An indent of the paragraph itself wins over the one of the list.
                let own = style.map { styles.isAutomatic("paragraph", $0) && styles.node("paragraph", $0)?.first("paragraph-properties")?["fo:margin-left"] != nil } ?? false
                if !own { left = modern["fo:margin-left"].flatMap(ODFStyles.points) ?? 0; indent = modern["fo:text-indent"].flatMap(ODFStyles.points) ?? 0 }
                labelWidth = max(-indent, 0)
            } else {
                let width = p?["text:min-label-width"].flatMap(ODFStyles.points) ?? 0
                left += (p?["text:space-before"].flatMap(ODFStyles.points) ?? 0) + width
                indent = indent != 0 && label == nil ? indent : -width
                labelWidth = width; distance = p?["text:min-label-distance"].flatMap(ODFStyles.points) ?? 0
                if label == nil || label?.isEmpty == true { indent = 0 }
            }
            align = p?["fo:text-align"] ?? "left"
            var look = Look()
            look.add(l["text:style-name"].map { styles.look("text", $0, "text-properties") } ?? Look())
            var own = Look()
            own.add(text); own.add(look)
            let node = l.first("text-properties")
            own.add(node)
            var css = styles.textCSS(own, scale: c.scale).minus(textCSS)
            // Only what the label's style says itself is different from the text.
            if node?["style:use-window-font-color"] == "true", text["fo:color"] == nil { css["color"] = nil }
            css["text-decoration"] = nil; css["background"] = nil
            bulletCSS = css
        }
        if left != 0 { css["margin-left"] = HTML.pt(left) }
        if let r = length("fo:margin-right"), r > 0 { css["margin-right"] = HTML.pt(r) }
        if indent != 0 { css["text-indent"] = HTML.pt(indent) }
        if !first {
            if para["fo:break-before"] == "page" || inherited("paragraph", style, "style:master-page-name").map({ !$0.isEmpty }) == true, c.shape == nil, c.depth == 0 { css["break-before"] = "page"; css["page-break-before"] = "always" } else if para["fo:break-before"] == "column" { css["break-before"] = "column" }
        }
        if para["fo:break-after"] == "page", c.shape == nil { css["break-after"] = "page"; css["page-break-after"] = "always" }
        if para["fo:keep-with-next"] == "always" { css["break-after"] = css["break-after"] ?? "avoid" }
        if para["fo:keep-together"] == "always" { css["break-inside"] = "avoid" }

        var state = Inline(css: textCSS), pieces: [Piece] = []
        let outside = paragraphCSS, outsideSizes = sizes
        sizes = []
        paragraphCSS = textCSS
        paragraphCSS["background"] = nil; paragraphCSS["vertical-align"] = nil
        inline(n.children, &state, c, &pieces)
        // Lines are as high as their text, not as the size of a paragraph that has no text in that size.
        if let own = textCSS["font-size"], !sizes.isEmpty, !sizes.contains(own), let least = sizes.compactMap(ODFStyles.points).min(), least > 0 { css["font-size"] = HTML.pt(least) }
        paragraphCSS = outside; sizes = outsideSizes
        var segments: [TabLayout.Segment] = [.init(html: "", width: 0)], floats = ""
        for p in pieces {
            switch p {
            case .tab(let css): segments[segments.count - 1].tab = css; segments.append(.init(html: "", width: 0))
            case .html(let h, let w): segments[segments.count - 1].html += h; segments[segments.count - 1].width += w
            case .outside(let h): floats += h
            }
        }
        let stops = (para.nodes["tab-stops"]?.all("tab-stop") ?? []).compactMap { t in t["style:position"].flatMap(ODFStyles.points).map { TabLayout.Stop(at: $0 - (c.shape == nil ? 0 : 0), kind: t["style:type"] == "char" ? "decimal" : t["style:type"] ?? "left", leader: t["style:leader-style"] == "dotted" || t["style:leader-text"] == "." ? "dot" : t["style:leader-style"] == "solid" ? "underscore" : t["style:leader-style"] == "dash" ? "hyphen" : "none") } }
        if inMargin { for i in segments.indices { segments[i].html = margins.clean(segments[i].html) } }
        var html = TabLayout.arrange(segments, stops, first: min(indent, 0), width: c.width - left)
        if html.isEmpty { html = "<br>" }
        if let label, !label.isEmpty {
            var look = bulletCSS
            look["display"] = "inline-block"; look["text-indent"] = "0"; look["white-space"] = "pre"
            if follow == "listtab", labelWidth > 0 { look["min-width"] = HTML.pt(labelWidth); if distance > 0 { look["padding-right"] = HTML.pt(distance); look["box-sizing"] = "border-box" } } else if follow != "nothing" { look["padding-right"] = follow == "space" ? ".28em" : "8pt" }
            if align == "end" || align == "right" || align == "center" { look["text-align"] = align == "center" ? "center" : "right" }
            html = "<span\(look.attribute)>\(HTML.escape(label))</span>" + html
        }
        html = floats + html
        var frame = CSS()
        ODFStyles.boxCSS(para, into: &frame)
        var gap = 0.0
        if !frame.isEmpty {
            // The box stands where the paragraph does, with the space around it on the outside.
            gap = max(css["margin-top"].flatMap(ODFStyles.points) ?? 0, css["margin-bottom"].flatMap(ODFStyles.points) ?? 0)
            for side in ["left", "right", "top", "bottom"] { frame["margin-\(side)"] = css["margin-\(side)"]; css["margin-\(side)"] = nil }
        }
        let isBlock = html.contains("<div") || html.contains("<table"), tag = n.name == "h" ? "h\(min(level, 6))" : isBlock ? "div" : "p"
        // Text without a line of its own would give an empty paragraph the wrong height.
        if css["font-size"] == nil, c.shape != nil { css["font-size"] = HTML.pt(size) }
        let heading = n.name == "h" ? " class=\"p\"" : isBlock ? " class=\"p\"" : ""
        return ("<\(tag)\(heading)\(css.attribute)>\(html)</\(tag)>", frame.text, gap)
    }

    // MARK: Inline content

    private enum Piece { case html(String, Double), tab(CSS), outside(String) }
    private struct Inline { var css: CSS; var link: String?; var space = true; var depth = 0 }

    private func inline(_ nodes: [XNode], _ s: inout Inline, _ c: Context, _ out: inout [Piece]) {
        guard s.depth < 60 else { return }
        for n in nodes {
            if n.name.isEmpty {
                // Runs of white space count as one, and none at the start of a paragraph.
                var t = ""
                for u in n.text.unicodeScalars { if u == " " || u == "\n" || u == "\t" || u == "\r" { if !s.space { t.append(" "); s.space = true } } else { t.unicodeScalars.append(u); s.space = false } }
                if !t.isEmpty { out.append(run(t, s)) }
                continue
            }
            switch n.name {
            case "span":
                var inner = s
                inner.depth += 1
                let look = styles.look("text", n["text:style-name"], "text-properties")
                if look["text:display"] == "none" { continue }
                var relative = look
                // A percentage is a share of the paragraph's own size.
                if let v = look["fo:font-size"], v.hasSuffix("%"), let share = Double(v.dropLast()), let now = s.css["font-size"].flatMap(ODFStyles.points) { relative.values["fo:font-size"] = "\(now * share / 100 / c.scale)pt" }
                for i in styles.textCSS(relative, scale: c.scale).items { inner.css[i.key] = i.value }
                if look["style:text-underline-style"] == "none", s.css["text-decoration"] != nil { inner.css["text-decoration"] = nil }
                inline(n.children, &inner, c, &out)
                s.space = inner.space
            case "a":
                var inner = s
                inner.depth += 1
                inner.link = n["xlink:href"].flatMap(HTML.link)
                inline(n.children, &inner, c, &out)
                s.space = inner.space
            case "s": out.append(run(String(repeating: "\u{A0}", count: min(max(n.int("text:c") ?? 1, 1), 1000)), s)); s.space = false
            case "tab": out.append(.tab(s.css)); s.space = true
            case "line-break": out.append(.html("<br>", 0)); s.space = true
            case "note":
                let kind = n["text:note-class"] ?? "footnote", index = kind == "endnote" ? 1 : 0
                noteCount[index] += 1
                let given = n.first("note-citation")?.string ?? "", label = given.isEmpty ? index == 1 ? WordNumbering.roman(noteCount[1]) : "\(noteCount[0])" : given
                if let body = n.first("note-body"), notes.count < 50_000 { notes.append((label, body, kind)) }
                out.append(.html("<sup>\(HTML.escape(label))</sup>", 5)); s.space = false
            case "ruby": out.append(.html("<ruby>\(HTML.escape(n.first("ruby-base")?.string ?? ""))<rt>\(HTML.escape(n.first("ruby-text")?.string ?? ""))</rt></ruby>", 20)); s.space = false
            case "annotation", "annotation-end", "bookmark", "bookmark-start", "bookmark-end", "reference-mark", "reference-mark-start", "reference-mark-end", "change", "change-start", "change-end", "soft-page-break", "toc-mark", "toc-mark-start", "toc-mark-end", "alphabetical-index-mark", "script", "event-listeners", "hidden-paragraph", "hidden-text", "meta-field-end": break
            case "page-number" where inMargin, "page-count" where inMargin: out.append(.html(String(PageMargins.number), 0)); s.space = false
            case "page-number": out.append(run(pageNumber.isEmpty ? n.string : pageNumber, s)); s.space = false
            case "page-name" where !pageName.isEmpty: out.append(run(pageName, s)); s.space = false
            case "footer", "header", "date-time": if let t = declarations[n.name] ?? (n.string.isEmpty ? nil : n.string) { out.append(run(t, s)); s.space = false }
            case "p", "list", "table": out.append(.html(blocks([n], c), 0))
            case "frame", "rect", "ellipse", "circle", "line", "polyline", "polygon", "path", "custom-shape", "connector", "g", "regular-polygon", "measure":
                let shape = anchored(n, c)
                if !shape.block.isEmpty { out.append(.outside(shape.block)) }
                if !shape.inline.isEmpty { out.append(.html(shape.inline, 40)); s.space = false }
            default: s.depth += 1; inline(n.children, &s, c, &out); s.depth -= 1
            }
        }
    }
    private func run(_ t: String, _ s: Inline) -> Piece {
        var css = CSS(), html = HTML.escape(t)
        // The paragraph already says most of it. Whatever differs is told apart when the pieces are put together.
        css = s.css
        let raised = css["vertical-align"]
        css["vertical-align"] = nil
        if raised == "super" { html = "<sup>\(html)</sup>" } else if raised == "sub" { html = "<sub>\(html)</sub>" }
        let differs = css.minus(paragraphCSS)
        if !t.allSatisfy(\.isWhitespace) { sizes.insert(css["font-size"] ?? "") }
        if let l = s.link { html = "<a href=\"\(HTML.escape(l))\"\(differs.attribute)>\(html)</a>" } else if !differs.isEmpty { html = "<span\(differs.attribute)>\(html)</span>" }
        return .html(html, Double(t.count) * 5)
    }
    private var paragraphCSS = CSS(), sizes: Set<String> = []

    // MARK: Tables

    private func table(_ t: XNode, _ c: Context) -> String {
        guard c.depth < 40 else { return "" }
        let props = styles.look("table", t["table:style-name"], "table-properties")
        if props["table:display"] == "false" { return "" }
        var columns: [Double] = []
        func gather(_ n: XNode) {
            for e in n.elements {
                if e.name == "table-column" {
                    let w = styles.look("table-column", e["table:style-name"], "table-column-properties")["style:column-width"].flatMap(ODFStyles.points) ?? 0
                    for _ in 0..<min(max(e.int("table:number-columns-repeated") ?? 1, 1), 1000) where columns.count < 1000 { columns.append(min(max(w, 0), 5000)) }
                } else if ["table-columns", "table-header-columns", "table-column-group"].contains(e.name) { gather(e) }
            }
        }
        gather(t)
        let total = columns.reduce(0, +)
        var css = CSS()
        if total > 0 { css["table-layout"] = "fixed"; css["width"] = props["style:rel-width"] ?? HTML.pt(total) }
        switch props["table:align"] { case "center": css["margin-left"] = "auto"; css["margin-right"] = "auto"; case "right": css["margin-left"] = "auto"; default: if let l = props["fo:margin-left"].flatMap(ODFStyles.points), l != 0 { css["margin-left"] = HTML.pt(l) } }
        if let v = props["fo:margin-top"].flatMap(ODFStyles.points), v > 0 { css["margin-top"] = HTML.pt(v) }
        if let v = props["fo:margin-bottom"].flatMap(ODFStyles.points), v > 0 { css["margin-bottom"] = HTML.pt(v) }
        if let b = props["fo:background-color"].flatMap({ RGBA(hex: $0) }) { css["background"] = b.hex }
        if props["table:border-model"] == "separating" { css["border-collapse"] = "separate" }
        if props["fo:break-before"] == "page", !first { css["break-before"] = "page"; css["page-break-before"] = "always" }
        first = false
        var out = "<table\(css.attribute)>"
        if total > 0 { out += "<colgroup>" + columns.map { "<col style=\"width:\(HTML.pt($0))\">" }.joined() + "</colgroup>" }
        var count = 0
        func rows(_ n: XNode, _ head: Bool) {
            for e in n.elements {
                switch e.name {
                case "table-header-rows": out += "<thead>"; rows(e, true); out += "</thead>"
                case "table-rows", "table-row-group": rows(e, head)
                case "table-row":
                    guard count < 20_000 else { return }
                    let l = styles.look("table-row", e["table:style-name"], "table-row-properties"), h = l["style:row-height"].flatMap(ODFStyles.points) ?? l["style:min-row-height"].flatMap(ODFStyles.points)
                    var line = "<tr\(h.map { " style=\"height:\(HTML.pt(min(max($0, 0), 2000)))\"" } ?? "")>", column = 0
                    for cell in e.elements where cell.name == "table-cell" || cell.name == "covered-table-cell" {
                        let repeated = min(max(cell.int("table:number-columns-repeated") ?? 1, 1), 200)
                        if cell.name == "covered-table-cell" { column += repeated; continue }
                        let spanC = min(max(cell.int("table:number-columns-spanned") ?? 1, 1), 1000), spanR = min(max(cell.int("table:number-rows-spanned") ?? 1, 1), 10_000)
                        let look = styles.look("table-cell", cell["table:style-name"] ?? e["table:default-cell-style-name"], "table-cell-properties")
                        var style = CSS()
                        ODFStyles.boxCSS(look, into: &style)
                        switch look["style:vertical-align"] ?? look["draw:textarea-vertical-align"] { case "middle": style["vertical-align"] = "middle"; case "bottom": style["vertical-align"] = "bottom"; default: break }
                        if c.shape != nil {
                            // Tables on slides keep borders with the paragraph and the rest with the drawing.
                            let own = cell["table:style-name"] ?? e["table:default-cell-style-name"], graphic = styles.look("table-cell", own, "graphic-properties")
                            var border = styles.look("table-cell", own, "paragraph-properties")
                            border.values = border.values.filter { $0.key.hasPrefix("fo:border") }
                            ODFStyles.boxCSS(border, into: &style); ODFStyles.boxCSS(graphic, into: &style)
                            if let f = paint(graphic)?.solid { style["background"] = f.css }
                            switch graphic["draw:textarea-vertical-align"] { case "middle": style["vertical-align"] = "middle"; case "bottom": style["vertical-align"] = "bottom"; default: break }
                        }
                        var inner = c
                        inner.depth += 1
                        inner.width = max(columns[min(column, columns.count)..<min(column + spanC, columns.count)].reduce(0, +), 40)
                        if c.shape != nil {
                            inner.shape?.text.add(styles.look("table-cell", cell["table:style-name"] ?? e["table:default-cell-style-name"], "text-properties"))
                            var look = styles.look("table-cell", cell["table:style-name"] ?? e["table:default-cell-style-name"], "paragraph-properties")
                            look.values = look.values.filter { !$0.key.hasPrefix("fo:border") && !$0.key.hasPrefix("fo:padding") }
                            inner.shape?.paragraph.add(look)
                            for side in ["left", "right", "top", "bottom"] where style["padding-\(side)"] == nil { style["padding-\(side)"] = side == "left" || side == "right" ? "7.2pt" : "3.6pt" }
                        }
                        let html = blocks(cell.elements, inner)
                        for _ in 0..<repeated { line += "<td\(spanC > 1 ? " colspan=\"\(spanC)\"" : "")\(spanR > 1 ? " rowspan=\"\(spanR)\"" : "")\(style.attribute)>\(html)</td>" }
                        column += repeated
                    }
                    for _ in 0..<min(max(e.int("table:number-rows-repeated") ?? 1, 1), 200) { out += line + "</tr>"; count += 1 }
                default: break
                }
            }
        }
        rows(t, false)
        return out + "</table>"
    }

    // MARK: Drawings

    private func graphicLook(_ n: XNode) -> Look {
        var l = Look()
        if n.attributes.contains(where: { $0.name == "presentation:style-name" }) { l = styles.look("graphic", nil, "graphic-properties"); l.add(styles.look("presentation", n["presentation:style-name"], "graphic-properties")) } else { l = styles.look("graphic", n["draw:style-name"], "graphic-properties") }
        // Shapes are filled and outlined unless their style says otherwise.
        if n.name != "frame" { for k in ["draw:fill", "draw:stroke"] where l[k] == nil { l.values[k] = "solid" } }
        return l
    }
    private func size(_ n: XNode) -> (w: Double, h: Double) {
        func length(_ k: String) -> Double? { n[k].flatMap(ODFStyles.points) }
        if n.name == "line" || n.name == "connector" || n.name == "measure" { return (abs((length("svg:x2") ?? 0) - (length("svg:x1") ?? 0)), abs((length("svg:y2") ?? 0) - (length("svg:y1") ?? 0))) }
        return (min(max(length("svg:width") ?? length("fo:min-width") ?? 0, 0), 14_400), min(max(length("svg:height") ?? n.elements.lazy.compactMap { $0["fo:min-height"].flatMap(ODFStyles.points) }.first ?? 0, 0), 14_400))
    }

    /// A drawing in running text, either within the line or beside it.
    private func anchored(_ n: XNode, _ c: Context) -> (inline: String, block: String) {
        guard c.depth < 40 else { return ("", "") }
        if n.name == "a" { return n.elements.first.map { anchored($0, c) } ?? ("", "") }
        let look = graphicLook(n), anchor = n["text:anchor-type"] ?? "paragraph"
        var s = size(n)
        // Boxes around a picture and its caption grow with their content.
        let isBox = n.name == "frame" && n.first("text-box") != nil
        var share = ""
        if s.w <= 0, let r = n["style:rel-width"], r.hasSuffix("%") { s.w = c.width * (Double(r.dropLast()) ?? 100) / 100; share = r }
        let x = n["svg:x"].flatMap(ODFStyles.points) ?? (n["svg:x1"].flatMap(ODFStyles.points).map { min($0, n["svg:x2"].flatMap(ODFStyles.points) ?? $0) }) ?? 0
        let y = n["svg:y"].flatMap(ODFStyles.points) ?? (n["svg:y1"].flatMap(ODFStyles.points).map { min($0, n["svg:y2"].flatMap(ODFStyles.points) ?? $0) }) ?? 0
        let inner = isBox && n["draw:transform"] == nil ? box(n, look, s.w, s.h, c) : figure(n, s.w, s.h, c, look: look)
        guard !inner.isEmpty else { return ("", "") }
        let size = "width:\(share.isEmpty ? HTML.pt(max(s.w, 1)) : share)" + (isBox ? "" : ";height:\(HTML.pt(max(s.h, 1)))")
        if anchor == "as-char" {
            return ("<div style=\"display:inline-block;position:relative;vertical-align:\(look["style:vertical-pos"] == "middle" ? "middle" : "bottom");text-indent:0;\(size)\">\(inner)</div>", "")
        }
        let wrap = look["style:wrap"] ?? "none", place = look["style:horizontal-pos"] ?? "from-left"
        func margin(_ k: String) -> Double { min(max(look["fo:margin-\(k)"].flatMap(ODFStyles.points) ?? 0, 0), 200) }
        if wrap == "run-through" || (n.name != "frame" && look["style:wrap"] == nil) {
            let behind = look["style:run-through"] == "background"
            return ("", "<div style=\"position:absolute;z-index:\(behind ? -1 : 1);text-indent:0;left:\(HTML.pt(place == "center" ? (c.width - s.w) / 2 : place == "right" ? c.width - s.w : x));top:\(HTML.pt(anchor == "page" ? (first ? y : 0) : y));\(size)\">\(inner)</div>")
        }
        if wrap != "none", s.w < c.width * 0.8 {
            let right = place == "right" || (place.hasPrefix("from") && x + s.w / 2 > c.width / 2)
            return ("", "<div style=\"float:\(right ? "right" : "left");position:relative;text-indent:0;margin:\(HTML.pt(margin("top"))) \(HTML.pt(right ? 0 : max(margin("right"), 5))) \(HTML.pt(margin("bottom"))) \(HTML.pt(right ? max(margin("left"), 5) : place.hasPrefix("from") ? max(x, 0) : 0));\(size)\">\(inner)</div>")
        }
        let side = place == "center" ? "margin-left:auto;margin-right:auto" : place == "right" ? "margin-left:auto" : "margin-left:\(HTML.pt(min(max(x, 0), max(c.width - s.w, 0))))"
        return ("", "<div style=\"position:relative;clear:both;text-indent:0;max-width:100%;\(side);\(size)\">\(inner)</div>")
    }

    /// A text box that takes the height it needs.
    private func box(_ n: XNode, _ look: Look, _ w: Double, _ h: Double, _ c: Context) -> String {
        var css = CSS()
        ODFStyles.boxCSS(look, into: &css)
        if look["draw:fill"] == "solid", let f = look["draw:fill-color"].flatMap({ RGBA(hex: $0) }) { css["background"] = f.hex }
        if look["draw:fill"] == "none" { css["background"] = nil }
        css["box-sizing"] = "border-box"
        if h > 0 { css["min-height"] = HTML.pt(min(h, 700)) }
        var inner = c
        inner.depth += 1; inner.width = max(w, 40); inner.plain = true
        return "<div\(css.attribute)>\(blocks(n.first("text-box")?.elements ?? [], inner))</div>"
    }

    private func gradient(_ g: XNode, _ list: [(at: Double, color: RGBA)]) -> Drawing.Paint? {
        var stops = list
        func share(_ k: String) -> Double? { g[k].flatMap { Double($0.dropLast()) }.map { $0 / 100 } }
        if let b = share("draw:border"), b > 0, b < 1 { stops = stops.map { (b + $0.at * (1 - b), $0.color) } }
        let kind = g["draw:style"] ?? "linear", radial = kind != "linear" && kind != "axial"
        if kind == "axial" { stops = stops.reversed().map { ((1 - $0.at) / 2, $0.color) } + stops.map { (0.5 + $0.at / 2, $0.color) } }
        // Round gradients are written from the outside in.
        if radial { stops = stops.reversed().map { (1 - $0.at, $0.color) } }
        let raw: String = g["draw:angle"] ?? "0"
        let turn: Double
        if raw.hasSuffix("deg") { turn = Double(raw.dropLast(3)) ?? 0 }
        else if raw.hasSuffix("rad") { let radians: Double = Double(raw.dropLast(3)) ?? 0; turn = radians * 180 / Double.pi }
        else { let tenths: Double = Double(raw) ?? 0; turn = tenths / 10 }
        return drawing.gradient(stops, angle: 90 - turn, radial: radial, center: (share("draw:cx") ?? 0.5, share("draw:cy") ?? 0.5))
    }
    private func paint(_ l: Look) -> Drawing.Paint? {
        let alpha = l["draw:opacity"].flatMap { Double($0.dropLast()) }.map { min(max($0 / 100, 0), 1) } ?? 1
        func color(_ v: String?) -> RGBA? { v.flatMap { RGBA(hex: $0) }.map { RGBA(r: $0.r, g: $0.g, b: $0.b, a: alpha) } }
        switch l["draw:fill"] ?? "none" {
        case "solid":
            if let o = l["draw:opacity-name"].flatMap({ styles.named["opacity|\($0)"] }), let c = color(l["draw:fill-color"] ?? "#729fcf") {
                // One color that fades out.
                func part(_ k: String) -> RGBA { var p = c; p.a = min(max((o[k].flatMap { Double($0.dropLast()) } ?? 100) / 100, 0), 1); return p }
                return gradient(o, [(0, part("draw:start")), (1, part("draw:end"))])
            }
            return color(l["draw:fill-color"] ?? "#729fcf").map { .init(value: $0.css, solid: $0) }
        case "gradient":
            guard let g = l["draw:fill-gradient-name"].flatMap({ styles.named["gradient|\($0)"] }) else { return color(l["draw:fill-color"]).map { .init(value: $0.css, solid: $0) } }
            func part(_ c: String, _ i: String) -> RGBA { let v = RGBA(hex: g[c] ?? "") ?? RGBA(r: 1, g: 1, b: 1), k = (g[i].flatMap { Double($0.dropLast()) } ?? 100) / 100; return RGBA(r: v.r * k, g: v.g * k, b: v.b * k, a: alpha) }
            var stops = g.all("gradient-stop").compactMap { s in s.double("svg:offset").flatMap { o in RGBA(hex: s["loext:color-value"] ?? "").map { (at: o, color: RGBA(r: $0.r, g: $0.g, b: $0.b, a: alpha)) } } }
            if stops.count < 2 { stops = [(0, part("draw:start-color", "draw:start-intensity")), (1, part("draw:end-color", "draw:end-intensity"))] }
            // Transparency can run along the gradient too.
            if let o = l["draw:opacity-name"].flatMap({ styles.named["opacity|\($0)"] }) {
                let from = o["draw:start"].flatMap { Double($0.dropLast()) } ?? 100, to = o["draw:end"].flatMap { Double($0.dropLast()) } ?? 100
                stops = stops.map { s in var c = s.color; c.a = min(max((from + (to - from) * s.at) / 100, 0), 1); return (s.at, c) }
            }
            return gradient(g, stops)
        case "bitmap":
            guard let i = l["draw:fill-image-name"].flatMap({ styles.named["fill-image|\($0)"] }), let path = picture(i) else { return nil }
            var p = Drawing.Paint(value: "none", image: path, opacity: alpha)
            if l["style:repeat"] == "repeat" || l["style:repeat"] == nil, let s = drawing.store.files.files[path].flatMap({ Picture.size($0) }) {
                let w = l["draw:fill-image-width"].flatMap(ODFStyles.points) ?? 0, h = l["draw:fill-image-height"].flatMap(ODFStyles.points) ?? 0
                p.tile = (max(w > 0 ? w : Double(s.width) * 0.75, 4), max(h > 0 ? h : Double(s.height) * 0.75, 4), 0, 0)
            }
            return p
        case "hatch":
            guard let h = l["draw:fill-hatch-name"].flatMap({ styles.named["hatch|\($0)"] }), let c = color(h["draw:color"]) else { return nil }
            return drawing.hatch(c, over: l["draw:fill-hatch-solid"] == "true" ? color(l["draw:fill-color"]) : nil, distance: h["draw:distance"].flatMap(ODFStyles.points) ?? 4, angle: h["draw:rotation"].flatMap { Double($0.replacingOccurrences(of: "deg", with: "")) }.map { h["draw:rotation"]?.hasSuffix("deg") == true ? $0 : $0 / 10 } ?? 0, ways: ["double": 2, "triple": 3][h["draw:style"] ?? ""] ?? 1)
        default: return nil
        }
    }
    private func stroke(_ l: Look) -> Drawing.Stroke? {
        guard let kind = l["draw:stroke"], kind != "none" else { return nil }
        var c = RGBA(hex: l["svg:stroke-color"] ?? "#3465a4") ?? RGBA(r: 0, g: 0, b: 0)
        c.a = l["svg:stroke-opacity"].flatMap { Double($0.dropLast()) }.map { min(max($0 / 100, 0), 1) } ?? 1
        let w = max(l["svg:stroke-width"].flatMap(ODFStyles.points) ?? 0, 0.5)
        var dash = ""
        if kind == "dash" {
            let d = l["draw:stroke-dash"].flatMap { styles.named["stroke-dash|\($0)"] }
            func length(_ k: String) -> Double? { d?[k].flatMap { v in v.hasSuffix("%") ? Double(v.dropLast()).map { $0 / 100 * w } : ODFStyles.points(v) } }
            let gap = length("draw:distance") ?? w * 2
            for (n, k) in [("draw:dots1", "draw:dots1-length"), ("draw:dots2", "draw:dots2-length")] { for _ in 0..<min(d?.int(n) ?? 0, 4) { dash += "\(HTML.n(max(length(k) ?? w, 0.3))) \(HTML.n(max(gap, 0.3))) " } }
            if dash.isEmpty { dash = "\(HTML.n(w * 3)) \(HTML.n(w * 2))" }
            dash = dash.trimmingCharacters(in: .whitespaces)
        }
        return .init(color: c, width: w, dash: dash, head: l["draw:marker-start"].map { !$0.isEmpty } ?? false, tail: l["draw:marker-end"].map { !$0.isEmpty } ?? false)
    }

    private func picture(_ n: XNode) -> String? {
        if let b = n.first("binary-data") {
            pictureCount += 1
            return drawing.store.files.add("binary \(pictureCount)") { Data(base64Encoded: b.string, options: .ignoreUnknownCharacters) }
        }
        guard let link = n["xlink:href"], !link.contains("://") else { return nil }
        let path = OfficePackage.resolve(link.removingPercentEncoding ?? link, from: "")
        return drawing.store.files.add(path) { [package] in package?.zip.optional(path) }
    }

    /// The content of a shape that is `w` by `h`, placed from its top left corner.
    private func figure(_ n: XNode, _ w: Double, _ h: Double, _ c: Context, look: Look) -> String {
        guard c.depth < 40 else { return "" }
        var body = ""
        switch n.name {
        case "g":
            // Members say where they are on the page, or next to the group's anchor.
            let x = n["svg:x"].flatMap(ODFStyles.points) ?? 0, y = n["svg:y"].flatMap(ODFStyles.points) ?? 0
            var inner = c
            inner.depth += 1
            return n.elements.map { shape($0, inner, dx: -x, dy: -y) }.joined()
        case "frame":
            if let t = n.first("table") { return blocks([t], shapeContext(n, c, w)) }
            if let o = n.first("object") ?? n.first("object-ole") {
                if let s = embedded(o, w, h) { return s }
                if let p = n.all("image").lazy.compactMap({ self.picture($0) }).first { return Drawing.cropped(p, nil, w, h) }
                return Drawing.missing(w, h, "Object that can't be shown")
            }
            if n.first("image") != nil {
                guard let path = n.all("image").lazy.compactMap({ self.picture($0) }).first else { return Drawing.missing(w, h) }
                var crop: XNode?
                if let clip = look["fo:clip"], clip.hasPrefix("rect("), let s = drawing.store.files.files[path].flatMap({ Picture.size($0) }), s.width > 0, s.height > 0 {
                    // The clip counts in the picture's own size, taken at 96 dots per inch.
                    let v = clip.dropFirst(5).split { ", )".contains($0) }.map { ODFStyles.points(String($0)) ?? 0 }
                    if v.count == 4, v.contains(where: { abs($0) > 0.1 }) { crop = XNode("srcRect", [], [("t", v[0] / (Double(s.height) * 0.75)), ("r", v[1] / (Double(s.width) * 0.75)), ("b", v[2] / (Double(s.height) * 0.75)), ("l", v[3] / (Double(s.width) * 0.75))].map { ($0.0, "\($0.1 * 100_000)") }) }
                }
                body = Drawing.cropped(path, crop, w, h)
                var css = CSS()
                // Pictures on slides have no space or border around them.
                if c.shape == nil { ODFStyles.boxCSS(look, into: &css) }
                css["background"] = nil
                if let a = look["draw:image-opacity"].flatMap({ Double($0.dropLast()) }), a < 100 { css["opacity"] = HTML.n(a / 100) }
                if let m = look["style:mirror"], m.contains("horizontal") { css["transform"] = "scaleX(-1)" }
                if !css.isEmpty { css["box-sizing"] = "border-box"; body = "<div\(css.attribute)>\(body)</div>" }
                return body
            }
            if n.first("text-box") != nil { body = drawing.svg(.init(path: "M0 0H\(HTML.n(w))V\(HTML.n(h))H0Z"), w, h, fill: paint(look), stroke: stroke(look)) }
            else if let p = n.first("plugin") ?? n.first("applet") ?? n.first("floating-frame") { _ = p; return Drawing.missing(w, h, "Object that can't be shown") }
            return body + text(n.first("text-box")?.elements ?? [], n, look, w, h, (0, 0, 0, 0), c)
        case "line", "connector", "measure":
            func v(_ k: String) -> Double { n[k].flatMap(ODFStyles.points) ?? 0 }
            let x1 = v("svg:x1"), y1 = v("svg:y1"), x2 = v("svg:x2"), y2 = v("svg:y2"), l = min(x1, x2), t = min(y1, y2)
            var path = "M\(HTML.n(x1 - l)) \(HTML.n(y1 - t))L\(HTML.n(x2 - l)) \(HTML.n(y2 - t))"
            if n.name == "connector", let d = n["svg:d"] {
                // The path is in hundredths of a millimeter from the corner of the page.
                var f = ODFOutline.Fit(nil, 0, 0)
                f.kx = 72 / 2540; f.ky = f.kx; f.x = l / f.kx; f.y = t / f.ky
                let p = ODFOutline.path(d, f)
                if !p.isEmpty { path = p }
            }
            return drawing.svg(.init(path: path, open: true), w, h, fill: nil, stroke: stroke(look))
        case "polyline", "polygon":
            let p = ODFOutline.points(n["draw:points"] ?? "", .init(n["svg:viewBox"], w, h), close: n.name == "polygon")
            body = drawing.svg(.init(path: p, open: n.name == "polyline"), w, h, fill: n.name == "polyline" ? nil : paint(look), stroke: stroke(look))
        case "path": let p = ODFOutline.path(n["svg:d"] ?? "", .init(n["svg:viewBox"], w, h)); body = drawing.svg(.init(path: p, open: !p.contains("Z")), w, h, fill: paint(look), stroke: stroke(look))
        case "ellipse", "circle":
            let kind = ["arc": "arc", "section": "pie", "cut": "chord"][n["draw:kind"] ?? ""]
            var outline = Geometry.preset(kind ?? "ellipse", w, h, kind == nil ? [:] : ["adj1": (360 - (n.double("draw:end-angle") ?? 0)) * 60000, "adj2": (360 - (n.double("draw:start-angle") ?? 0)) * 60000])
            outline.inset = kind == nil ? outline.inset : (0, 0, 0, 0)
            body = drawing.svg(outline, w, h, fill: paint(look), stroke: stroke(look))
            return body + text(n.elements, n, look, w, h, outline.inset, c)
        case "regular-polygon":
            let count = min(max(n.int("draw:corners") ?? 5, 3), 60), sharp = n["draw:concave"] == "true" ? 1 - (n["draw:sharpness"].flatMap { Double($0.dropLast()) } ?? 50) / 100 : 1
            let total = sharp < 1 ? count * 2 : count
            body = drawing.svg(.init(path: Geometry.polygon((0..<total).map { i in let a = Double(i) * 2 * .pi / Double(total) - .pi / 2, r = i % 2 == 1 && sharp < 1 ? sharp : 1; return (w / 2 + w / 2 * r * cos(a), h / 2 + h / 2 * r * sin(a)) })), w, h, fill: paint(look), stroke: stroke(look))
        case "custom-shape":
            let outline = n.first("enhanced-geometry").map { ODFOutline.custom($0, w, h) } ?? .init(path: "M0 0H\(HTML.n(w))V\(HTML.n(h))H0Z")
            body = drawing.svg(outline, w, h, fill: paint(look), stroke: stroke(look))
            return body + text(n.elements, n, look, w, h, outline.inset, c)
        case "rect":
            let r = min(n["draw:corner-radius"].flatMap(ODFStyles.points) ?? 0, min(w, h) / 2)
            body = drawing.svg(r > 0 ? Geometry.preset("roundRect", w, h, ["adj": r / max(min(w, h), 1) * 100_000]) : .init(path: "M0 0H\(HTML.n(w))V\(HTML.n(h))H0Z"), w, h, fill: paint(look), stroke: stroke(look))
        default: return ""
        }
        return body + text(n.elements, n, look, w, h, (0, 0, 0, 0), c)
    }

    private func shapeContext(_ n: XNode, _ c: Context, _ w: Double) -> Context {
        var inner = c
        inner.depth += 1; inner.width = max(w, 20)
        let isPresentation = n.attributes.contains { $0.name == "presentation:style-name" }, family = isPresentation ? "presentation" : "graphic", style = isPresentation ? n["presentation:style-name"] : n["draw:style-name"]
        var text = styles.look("graphic", nil, "text-properties"), para = styles.look("graphic", nil, "paragraph-properties")
        text.add(styles.look(family, style, "text-properties", defaults: false)); para.add(styles.look(family, style, "paragraph-properties", defaults: false))
        inner.shape = (text, para)
        inner.outline = nil
        if n["presentation:class"] == "outline", let p = styles.chain(family, style).lazy.compactMap({ $0["style:name"] }).first(where: { $0.hasSuffix("-outline1") }) { inner.outline = String(p.dropLast()) }
        return inner
    }

    private func text(_ nodes: [XNode], _ n: XNode, _ look: Look, _ w: Double, _ h: Double, _ inset: (Double, Double, Double, Double), _ c: Context) -> String {
        let content = nodes.filter { ["p", "h", "list", "table"].contains($0.name) }
        guard content.contains(where: { !$0.string.isEmpty || $0.find("frame") != nil || $0.find("page-number") != nil || $0.find("footer") != nil || $0.find("date-time") != nil }) else { return "" }
        func pad(_ k: String, _ standard: Double) -> Double { min(max(look["fo:padding-\(k)"].flatMap(ODFStyles.points) ?? standard, 0), 500) }
        let p = (pad("left", 7.09) + inset.0, pad("top", 3.54) + inset.1, pad("right", 7.09) + inset.2, pad("bottom", 3.54) + inset.3)
        var inner = shapeContext(n, c, w - p.0 - p.2)
        if let s = look["draw:fit-to-size-font-scale"] ?? look["loext:fit-to-size-scale"], let v = Double(s.hasSuffix("%") ? String(s.dropLast()) : s), v > 5, v < 100 { inner.scale = v / 100 }
        if look["style:wrap"] == nil, c.shape == nil, base["font-size"] != nil, n["presentation:style-name"] == nil, pageNumber.isEmpty { inner.shape = inner.shape.map { s in var t = styles.look("paragraph", nil, "text-properties"); t.add(s.text); return (t, s.paragraph) } }
        let html = blocks(content, inner)
        var css = CSS()
        css["position"] = "absolute"; css["left"] = "0"; css["top"] = "0"; css["width"] = "100%"; css["height"] = "100%"; css["box-sizing"] = "border-box"; css["display"] = "flex"; css["flex-direction"] = "column"
        css["padding"] = [p.1, p.2, p.3, p.0].map { HTML.pt($0) }.joined(separator: " ")
        switch look["draw:textarea-vertical-align"] { case "middle": css["justify-content"] = "center"; case "bottom": css["justify-content"] = "flex-end"; default: break }
        var width = CSS()
        width["flex"] = "none"
        if n.name == "frame" ? look["draw:auto-grow-width"] == "true" : look["fo:wrap-option"] == "no-wrap" {
            width["white-space"] = "pre"; width["width"] = "max-content"; width["min-width"] = "100%"
            switch look["draw:textarea-horizontal-align"] { case "center", "justify": css["align-items"] = "center"; case "right": css["align-items"] = "flex-end"; default: break }
        }
        if look["style:writing-mode"]?.hasPrefix("tb") == true { css["writing-mode"] = "vertical-rl" }
        return "<div\(css.attribute)><div\(width.attribute)>\(html)</div></div>"
    }

    /// A shape at its place on a slide or in a group.
    private func shape(_ n: XNode, _ c: Context, dx: Double = 0, dy: Double = 0) -> String {
        guard c.depth < 40 else { return "" }
        if n.name == "a" { return n.elements.map { shape($0, c, dx: dx, dy: dy) }.joined() }
        if n.name == "g" { var inner = c; inner.depth += 1; return n.elements.map { shape($0, inner, dx: dx, dy: dy) }.joined() }
        guard ["frame", "rect", "ellipse", "circle", "line", "polyline", "polygon", "path", "custom-shape", "connector", "regular-polygon", "measure"].contains(n.name) else { return "" }
        let look = graphicLook(n), s = size(n)
        if look["draw:visible"] == "false" || n["draw:display"] == "none" { return "" }
        let inner = figure(n, s.w, s.h, c, look: look)
        guard !inner.isEmpty else { return "" }
        func v(_ k: String) -> Double? { n[k].flatMap(ODFStyles.points) }
        var css = CSS()
        css["position"] = "absolute"
        css["left"] = HTML.pt((v("svg:x") ?? v("svg:x1").map { min($0, v("svg:x2") ?? $0) } ?? 0) + dx)
        css["top"] = HTML.pt((v("svg:y") ?? v("svg:y1").map { min($0, v("svg:y2") ?? $0) } ?? 0) + dy)
        css["width"] = HTML.pt(s.w); css["height"] = HTML.pt(s.h)
        if let t = n["draw:transform"] {
            // Applied from left to right, which CSS writes the other way round.
            var parts: [String] = []
            for piece in t.split(separator: ")") {
                guard let open = piece.firstIndex(of: "(") else { continue }
                let name = piece[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,")), a = piece[piece.index(after: open)...].split { $0 == " " || $0 == "," }.map(String.init)
                let x = a.first ?? "0"
                switch name {
                case "rotate": parts.append("rotate(\(HTML.n(-(Double(x) ?? 0) * 180 / .pi))deg)")
                case "skewX": parts.append("skewX(\(HTML.n(-(Double(x) ?? 0) * 180 / .pi))deg)")
                case "skewY": parts.append("skewY(\(HTML.n((Double(x) ?? 0) * 180 / .pi))deg)")
                case "translate": parts.append("translate(\(HTML.pt(ODFStyles.points(x) ?? 0)),\(HTML.pt(a.count > 1 ? ODFStyles.points(a[1]) ?? 0 : 0)))")
                case "scale": parts.append("scale(\(HTML.n(Double(x) ?? 1)),\(HTML.n(a.count > 1 ? Double(a[1]) ?? 1 : Double(x) ?? 1)))")
                default: break
                }
            }
            if !parts.isEmpty { css["transform-origin"] = "0 0"; css["transform"] = parts.reversed().joined(separator: " ") }
        }
        return "<div\(css.attribute)>\(inner)</div>"
    }

    // MARK: Embedded objects

    private func embedded(_ o: XNode, _ w: Double, _ h: Double) -> String? {
        var x = o.elements.first { ["document", "math"].contains($0.name) }
        if x == nil, let link = o["xlink:href"], !link.contains("://") { x = package?.optionalXML(OfficePackage.resolve(link, from: "") + "/content.xml") }
        guard let x else { return nil }
        if x.name == "math" { return "<div style=\"white-space:normal\">\(ODFPage.mathML(x, 0))</div>" }
        guard let chart = x.first("body")?.first("chart")?.first("chart") else { return nil }
        return ODFChart.svg(chart, styles: ODFStyles(content: x, styles: nil), w, h, drawing: drawing)
    }
    private static let mathNames: Set<String> = ["math", "mrow", "mi", "mn", "mo", "mtext", "ms", "mspace", "mfrac", "msqrt", "mroot", "mstyle", "merror", "mpadded", "mphantom", "mfenced", "menclose", "msub", "msup", "msubsup", "munder", "mover", "munderover", "mmultiscripts", "mprescripts", "none", "mtable", "mtr", "mtd", "semantics"]
    static func mathML(_ n: XNode, _ depth: Int) -> String {
        if n.name.isEmpty { return HTML.escape(n.text) }
        guard mathNames.contains(n.name), depth < 60 else { return "" }
        let kept = n.attributes.filter { ["mathvariant", "stretchy", "fence", "form", "separator", "accent", "accentunder", "displaystyle", "linethickness", "open", "close", "notation", "columnalign", "rowspacing", "columnspacing", "width", "display", "mathcolor"].contains($0.name) }.map { " \($0.name)=\"\(HTML.escape($0.value))\"" }.joined()
        return "<\(n.name)\(kept)>" + n.children.map { mathML($0, depth + 1) }.joined() + "</\(n.name)>"
    }

    // MARK: Presentations

    func presentation(_ body: XNode) throws -> HTMLBundle {
        let all = body.all("page")
        guard !all.isEmpty else { throw FormatError(.unsupported, "The presentation has no slides.") }
        func pageSize(_ p: XNode) -> (Double, Double)? {
            guard let l = p["draw:master-page-name"].flatMap({ styles.masters[$0] })?["style:page-layout-name"].flatMap({ styles.pages[$0] })?.first("page-layout-properties"), let w = l["fo:page-width"].flatMap(ODFStyles.points), let h = l["fo:page-height"].flatMap(ODFStyles.points), w > 10, h > 10 else { return nil }
            return (min(w, 14_400), min(h, 14_400))
        }
        let (width, height) = all.lazy.compactMap(pageSize).first ?? (720, 540)
        let visible = all.enumerated().filter { styles.look("drawing-page", $0.element["draw:style-name"], "drawing-page-properties")["presentation:visibility"] != "hidden" }
        var decls: [String: String] = [:]
        for d in body.elements where d.name.hasSuffix("-decl") { decls["\(d.name)|\(d["presentation:name"] ?? "")"] = d.string }
        let slides = (visible.isEmpty ? Array(all.enumerated()) : visible).map { i, p -> String in
            pageNumber = "\(i + 1)"; pageName = p["draw:name"] ?? ""
            drawing.idPrefix = "g\(i + 1)-"
            declarations = [:]
            for k in ["footer", "header", "date-time"] { if let use = p["presentation:use-\(k)-name"], let t = decls["\(k)-decl|\(use)"] { declarations[k] = t } }
            let look = styles.look("drawing-page", p["draw:style-name"], "drawing-page-properties"), master = p["draw:master-page-name"].flatMap { styles.masters[$0] }
            var out = "", fill = paint(look), c = Context(width: width)
            c.shape = (Look(), Look())
            styles.inMaster = true
            let below = styles.look("drawing-page", master?["draw:style-name"], "drawing-page-properties")
            if look["draw:fill"] == nil || look["presentation:background-visible"] == "true" && fill == nil { fill = paint(below) }
            if let fill { out += drawing.svg(.init(path: "M0 0H\(HTML.n(width))V\(HTML.n(height))H0Z"), width, height, fill: fill, stroke: nil) }
            if look["presentation:background-objects-visible"] != "false" {
                for n in master?.elements ?? [] {
                    let kind = n["presentation:class"] ?? ""
                    // Placeholders only show on a slide if the slide fills them.
                    if ["title", "outline", "subtitle", "text", "graphic", "object", "chart", "table", "notes", "page"].contains(kind) || n["presentation:placeholder"] == "true" { continue }
                    if ["footer", "date-time", "page-number", "header"].contains(kind), look["presentation:display-\(kind)"] != "true" { continue }
                    out += shape(n, c)
                }
            }
            styles.inMaster = false
            // A placeholder nobody filled shows a hint in the editor only.
            for n in p.elements where n["presentation:placeholder"] != "true" || n.find("p").map({ !$0.string.isEmpty }) == true { out += shape(n, c) }
            return out
        }
        let font = styles.fontFamily(styles.look("graphic", nil, "text-properties")) ?? "Liberation Sans"
        return SlidesReader.document(slides, width: width, height: height, title: title, resources: drawing.store.files.files, font: font, notes: package?.zip.damageNotes() ?? [])
    }

    // MARK: Spreadsheets

    func spreadsheet(_ body: XNode) throws -> HTMLBundle {
        base = styles.textCSS(styles.look("table-cell", "Default", "text-properties"))
        if base["font-size"] == nil { base["font-size"] = "10pt" }
        if base["font-family"] == nil { base["font-family"] = HTML.font("Liberation Sans") }
        var html = "", classes: [String: String] = [:], rules = "", cells = 0
        for t in body.all("table") {
            if styles.look("table", t["table:style-name"], "table-properties")["table:display"] == "false" { continue }
            // 'Sheet name'.A1:'Sheet name'.B2
            let written = ODFStyles.addresses(t["table:print-ranges"] ?? ""), areas = written.compactMap(ODFPage.area)
            if areas.count < written.count { remark("The print range of \(t["table:name"] ?? "a sheet") couldn't be read, so the whole sheet is shown.") }
            let s = try areas.isEmpty || areas.count < written.count ? sheet(t, nil, [], &classes, &rules, &cells) : areas.map { try sheet(t, $0, areas, &classes, &rules, &cells) }.filter { !$0.isEmpty }.joined(separator: "<div style=\"break-before:page;page-break-before:always\"></div>\n")
            if s.isEmpty { continue }
            html += "<h2\(html.isEmpty ? "" : " class=\"b\"")>\(HTML.escape(t["table:name"] ?? ""))</h2>\n\(s)\n"
        }
        guard !html.isEmpty else { throw FormatError(.unsupported, remarks.isEmpty ? "The spreadsheet is empty." : "The print range is empty. Clear it in the spreadsheet, then try again.") }
        let css = "body{\(base.text);line-height:1.2}\nh2{font:bold 13pt/1.3 -apple-system,Helvetica,Arial,sans-serif;color:#1b1a1c;margin:0 0 8pt;break-after:avoid;page-break-after:avoid}\nh2.b{break-before:page;page-break-before:always}\ntable{border-collapse:collapse;table-layout:fixed;border-spacing:0}\ntd{position:relative;padding:1pt 2pt;vertical-align:bottom;white-space:pre;overflow-wrap:anywhere;box-sizing:border-box}\ntable.g td{border:.5pt solid #d9d9dd}\np{margin:0}\na{color:#0563c1}\nsup,sub{line-height:0;font-size:65%}\n" + rules
        return HTMLBundle(html: HTML.document(title: title, css: css, body: html), resources: drawing.store.files.files, title: title, notes: (package?.zip.damageNotes() ?? []) + remarks)
    }

    private static func area(_ address: String) -> Workbook.Area? {
        Workbook.area(address.split(separator: ":").compactMap { $0.split(separator: ".").last }.joined(separator: ":").replacingOccurrences(of: "$", with: ""))
    }

    /// Formats that depend on the value of a cell.
    private struct Conditions {
        /// Some rules ask for more than can be worked out here.
        private(set) var skipsRules = false
        private var rules: [(area: (top: Int, left: Int, bottom: Int, right: Int), node: XNode, points: [(at: Double, color: RGBA)])] = []
        init(_ t: XNode, _ values: [[Double?]], _ starts: [Int]) {
            for f in (t.first("conditional-formats")?.all("conditional-format") ?? []).prefix(200) {
                for part in ODFStyles.addresses(f["calcext:target-range-address"] ?? "").prefix(50) {
                    guard let area = ODFPage.area(part) else { continue }
                    for n in f.elements {
                        guard n.name == "color-scale" else {
                            let rest = ["value()", "cell-content()", "not-between", "between"].reduce(n["calcext:value"] ?? "formula") { $0.replacingOccurrences(of: $1, with: "") }
                            if n.name == "condition", !rest.contains(where: { $0.isLetter || $0 == "\"" }) { rules.append((area, n, [])) } else { skipsRules = true }
                            continue
                        }
                        var found: [Double] = []
                        for r in values.indices where starts[r] >= area.top && starts[r] <= area.bottom { for (i, v) in values[r].enumerated() where i >= area.left && i <= area.right { if let v { found.append(v) } } }
                        found.sort()
                        guard let low = found.first, let high = found.last else { continue }
                        let points = n.all("color-scale-entry").compactMap { e -> (at: Double, color: RGBA)? in
                            guard let c = e["calcext:color"].flatMap({ RGBA(hex: $0) }) else { return nil }
                            let k = e.double("calcext:value") ?? 0
                            switch e["calcext:type"] {
                            case "minimum", "auto-minimum": return (low, c)
                            case "maximum", "auto-maximum": return (high, c)
                            case "percent": return (low + (high - low) * k / 100, c)
                            case "percentile": let at = Double(found.count - 1) * min(max(k, 0), 100) / 100, i = Int(at); return (found[i] + (found[min(i + 1, found.count - 1)] - found[i]) * (at - Double(i)), c)
                            default: return (k, c)
                            }
                        }
                        if points.count > 1 { rules.append((area, n, points)) }
                    }
                }
            }
        }
        func css(_ r: Int, _ c: Int, _ v: Double, _ styles: ODFStyles, _ base: CSS) -> CSS {
            for rule in rules where r >= rule.area.top && r <= rule.area.bottom && c >= rule.area.left && c <= rule.area.right {
                var css = CSS()
                if rule.points.isEmpty {
                    guard ODFStyles.holds(rule.node["calcext:value"] ?? "", v), let name = rule.node["calcext:apply-style-name"] else { continue }
                    css = styles.textCSS(styles.look("table-cell", name, "text-properties", defaults: false)).minus(base)
                    ODFStyles.boxCSS(styles.look("table-cell", name, "table-cell-properties", defaults: false), into: &css)
                } else if let last = rule.points.last {
                    let i = rule.points.firstIndex { v <= $0.at } ?? rule.points.count - 1, b = i == rule.points.count - 1 && v > last.at ? last : rule.points[i], a = i > 0 ? rule.points[i - 1] : b
                    let k = b.at > a.at ? min(max((v - a.at) / (b.at - a.at), 0), 1) : 1
                    css["background"] = RGBA(r: a.color.r + (b.color.r - a.color.r) * k, g: a.color.g + (b.color.g - a.color.g) * k, b: a.color.b + (b.color.b - a.color.b) * k).css
                }
                return css
            }
            return CSS()
        }
    }

    private struct SheetCell { var node: XNode?; var style: String?; var text = ""; var spanC = 1, spanR = 1; var covered = false }
    /// Lays out one sheet, or one of its print ranges.
    private func sheet(_ t: XNode, _ range: Workbook.Area?, _ ranges: [Workbook.Area], _ classes: inout [String: String], _ rules: inout String, _ cells: inout Int) throws -> String {
        var columns: [(width: Double, style: String?)] = [], rows: [(height: Double, cells: [SheetCell], copies: Int, header: Bool)] = []
        let hiddenKinds: Set<String> = ["collapse", "filter"]
        var stack = 0
        func gatherColumns(_ n: XNode) {
            for e in n.elements {
                if e.name == "table-column" {
                    let w = hiddenKinds.contains(e["table:visibility"] ?? "") ? 0 : styles.look("table-column", e["table:style-name"], "table-column-properties")["style:column-width"].flatMap(ODFStyles.points) ?? 64
                    for _ in 0..<min(max(e.int("table:number-columns-repeated") ?? 1, 1), 16_384 - min(columns.count, 16_384)) { columns.append((min(max(w, 0), 2000), e["table:default-cell-style-name"])) }
                } else if ["table-columns", "table-header-columns", "table-column-group"].contains(e.name), stack < 20 { stack += 1; gatherColumns(e); stack -= 1 }
            }
        }
        gatherColumns(t)
        var hasShapes = t.first("shapes") != nil
        func gatherRows(_ n: XNode, header: Bool) throws {
            for e in n.elements {
                switch e.name {
                case "table-header-rows": try gatherRows(e, header: true)
                case "table-rows", "table-row-group": stack += 1; if stack < 20 { try gatherRows(e, header: header) }; stack -= 1
                case "table-row":
                    var line: [SheetCell] = []
                    for x in e.elements where x.name == "table-cell" || x.name == "covered-table-cell" {
                        let repeated = min(max(x.int("table:number-columns-repeated") ?? 1, 1), 16_384), empty = x.elements.isEmpty
                        // Long empty stretches up to the edge of the sheet only matter for their style.
                        var c = SheetCell(node: x, style: x["table:style-name"] ?? e["table:default-cell-style-name"])
                        c.text = x.all("p").map(\.string).joined(separator: "\n")
                        c.spanC = min(max(x.int("table:number-columns-spanned") ?? 1, 1), 1000); c.spanR = min(max(x.int("table:number-rows-spanned") ?? 1, 1), 100_000); c.covered = x.name == "covered-table-cell"
                        if x.first("frame") != nil || x.elements.contains(where: { $0.name == "custom-shape" }) { hasShapes = true }
                        for _ in 0..<(empty && repeated > 1000 ? 1 : repeated) { line.append(c) }
                        cells += empty ? 1 : repeated
                        guard cells <= SheetReader.cellLimit else { throw FormatError(.tooLarge, "The spreadsheet has more than a million cells. Delete what isn't needed, then try again.") }
                    }
                    let l = styles.look("table-row", e["table:style-name"], "table-row-properties")["style:row-height"].flatMap(ODFStyles.points) ?? 12.8
                    rows.append((hiddenKinds.contains(e["table:visibility"] ?? "") ? 0 : min(max(l, 1), 1000), line, min(max(e.int("table:number-rows-repeated") ?? 1, 1), 1_048_576), header))
                default: break
                }
            }
        }
        try gatherRows(t, header: false)
        if let range {
            // Equal rows are stored once, so they are split where the range begins and ends.
            var start = 0, split: [(height: Double, cells: [SheetCell], copies: Int, header: Bool)] = []
            for row in rows {
                var from = start, end = start + row.copies
                start = end
                let edges = ([from, end - 1] + ranges.flatMap { [$0.top - 1, $0.bottom + 1] }).filter { $0 >= from && $0 < end }
                if row.height > 0, !row.header, row.cells.enumerated().contains(where: { i, x in !x.text.isEmpty && columns[safe: i]?.width != 0 && edges.contains { r in !ranges.contains { r >= $0.top && r <= $0.bottom && i >= $0.left && i <= $0.right } } }) { remark("Cells outside the print range were left out.") }
                for edge in [range.top, range.bottom + 1] where edge > from && edge < end { split.append((row.height, row.cells, edge - from, row.header)); from = edge }
                end -= from
                split.append((row.height, row.cells, end, row.header))
            }
            rows = split
        }

        struct Skin { var css: CSS; var hasBox: Bool; var wrap: Bool; var align: String?; var size: Double; var bold: Bool; var rotation: Double }
        var skins: [String: Skin] = [:]
        func skin(_ name: String?) -> Skin {
            if let k = skins[name ?? ""] { return k }
            let text = styles.look("table-cell", name, "text-properties"), cell = styles.look("table-cell", name, "table-cell-properties"), para = styles.look("table-cell", name, "paragraph-properties")
            var css = styles.textCSS(text).minus(base), box = CSS()
            ODFStyles.boxCSS(cell, into: &box)
            let hasBox = box.items.contains { $0.key.hasPrefix("border") || $0.key == "background" }
            for i in box.items { css[i.key] = i.value }
            switch cell["style:vertical-align"] { case "top": css["vertical-align"] = "top"; case "middle": css["vertical-align"] = "middle"; default: break }
            let fixed = cell["style:text-align-source"] == "fix", align = fixed ? ["center": "center", "end": "right", "right": "right", "start": "left", "left": "left", "justify": "justify"][para["fo:text-align"] ?? "start"] : nil
            if let l = para["fo:margin-left"].flatMap(ODFStyles.points), l > 0 { css["padding-left"] = HTML.pt(min(l, 300) + 2) }
            if let align { css["text-align"] = align }
            let wrap = cell["fo:wrap-option"] == "wrap"
            if wrap { css["white-space"] = "pre-wrap" }
            let k = Skin(css: css, hasBox: hasBox, wrap: wrap, align: align, size: text["fo:font-size"].flatMap(ODFStyles.points) ?? 10, bold: css["font-weight"] == "bold", rotation: cell["style:rotation-angle"].flatMap { Double($0.replacingOccurrences(of: "deg", with: "")) } ?? 0)
            skins[name ?? ""] = k
            return k
        }

        // The last row and column with content, and formatting that touches it.
        while let l = rows.last, l.cells.allSatisfy({ $0.text.isEmpty && $0.node?.elements.isEmpty != false && !$0.covered }), l.copies > 200 || !l.cells.contains(where: { skin($0.style).hasBox }) { rows.removeLast() }
        var last = -1
        for r in rows { for (i, x) in r.cells.enumerated() where i > last && (!x.text.isEmpty || x.covered || x.node?.elements.isEmpty == false) { last = i } }
        guard last >= 0 || hasShapes else { return "" }
        while rows.contains(where: { r in r.copies < 200 && last + 1 < r.cells.count && skin(r.cells[last + 1].style).hasBox }) { last += 1 }
        // Text that runs on, and pictures, need more columns than the cells use.
        var spare = 0.0
        for r in rows { if let x = r.cells[safe: last], !x.text.isEmpty, x.spanC == 1, !skin(x.style).wrap { spare = max(spare, TextWidth.of(x.text, size: skin(x.style).size) + 6 - (columns[safe: last]?.width ?? 64)) } }
        while columns.count <= last { columns.append((64, nil)) }
        while spare > 0, last < columns.count - 1 || columns.count < 100, last < 300 { last += 1; if last >= columns.count { columns.append((64, nil)) }; spare -= columns[last].width }
        var shapes: [(row: Int, column: Int, x: Double, y: Double, w: Double, h: Double, html: String)] = []
        var reach = 0.0, bottom = 0.0
        var c = Context()
        c.shape = (Look(), Look())
        for n in t.first("shapes")?.elements ?? [] {
            let html = shape(n, c)
            if !html.isEmpty { shapes.append((0, 0, 0, 0, 0, 0, html)); let s = size(n); reach = max(reach, (n["svg:x"].flatMap(ODFStyles.points) ?? 0) + s.w); bottom = max(bottom, (n["svg:y"].flatMap(ODFStyles.points) ?? 0) + s.h) }
        }
        var top = 0.0
        for (r, row) in rows.enumerated() {
            for (i, x) in row.cells.enumerated() where i <= last {
                for n in x.node?.elements ?? [] where ["frame", "custom-shape", "g", "rect", "ellipse", "line", "polygon", "path", "connector", "polyline"].contains(n.name) {
                    let html = shape(n, c)
                    if html.isEmpty { continue }
                    let s = size(n), left = columns[..<min(i, columns.count)].reduce(0) { $0 + $1.width }
                    shapes.append((r, i, 0, 0, s.w, s.h, html))
                    reach = max(reach, left + (n["svg:x"].flatMap(ODFStyles.points) ?? 0) + s.w); bottom = max(bottom, top + (n["svg:y"].flatMap(ODFStyles.points) ?? 0) + s.h)
                }
            }
            top += row.height * Double(min(row.copies, 60))
        }
        if last < 0 { last = 0 }
        if columns.isEmpty { columns = [(64, nil)] }
        while columns[...min(last, columns.count - 1)].reduce(0, { $0 + $1.width }) < reach, last < 1000 { last += 1; if last >= columns.count { columns.append((64, nil)) } }
        guard last < 4000 else { throw FormatError(.tooLarge, "The sheet has too many columns to lay out.") }
        while top < bottom, rows.count < 20_000 { rows.append((12.8, [], 1, false)); top += 12.8 }

        if let range {
            var start = 0
            for r in rows.indices { if !rows[r].header, start < range.top || start > range.bottom { rows[r].height = 0 }; start += rows[r].copies }
            for c in columns.indices where c < range.left || c > range.right { columns[c].width = 0 }
            guard rows.contains(where: { r in r.height > 0 && r.cells.enumerated().contains { columns[safe: $0.offset]?.width ?? 0 > 0 && (!$0.element.text.isEmpty || $0.element.node?.elements.isEmpty == false) } }) || hasShapes else { return "" }
        }
        let visible = (0...last).filter { columns[$0].width > 0 }
        guard !visible.isEmpty else { return "" }
        // Numbers are never cut, so their column grows.
        for r in rows where r.height > 0 { for (i, x) in r.cells.enumerated() where i <= last && columns[i].width > 0 && x.spanC == 1 && !x.text.isEmpty {
            guard let kind = x.node?["office:value-type"], kind != "string", !skin(x.style).wrap else { continue }
            let need = TextWidth.of(x.text, size: skin(x.style).size, bold: skin(x.style).bold) + 5
            if need > columns[i].width, need < 400 { columns[i].width = need }
        } }
        let hasBorders = rows.contains { $0.cells.contains { skin($0.style).css.items.contains { $0.key.hasPrefix("border") } } }
        func name(_ css: CSS, _ classes: inout [String: String], _ rules: inout String) -> String {
            let s = css.text
            if s.isEmpty { return "" }
            if let k = classes[s] { return k }
            let k = "s\(classes.count)"
            classes[s] = k; rules += "td.\(k){\(s)}\n"
            return k
        }

        var out = "<table\(hasBorders ? "" : " class=\"g\"") style=\"width:\(HTML.pt(visible.reduce(0) { $0 + columns[$1].width }))\(styles.look("table", t["table:style-name"], "table-properties")["style:writing-mode"]?.hasPrefix("rl") == true ? ";direction:rtl" : "")\"><colgroup>" + visible.map { "<col style=\"width:\(HTML.pt(columns[$0].width))\">" }.joined() + "</colgroup>\n"
        // Equal rows are stored once, so a row's number in the sheet has to be counted.
        var starts: [Int] = [], start = 0
        for r in rows { starts.append(start); start += r.copies }
        let conditions = Conditions(t, rows.map { $0.cells.map { $0.node?["office:value"].flatMap { Double($0) } } }, starts)
        if conditions.skipsRules { remark("Some colors or icons that follow rules in the sheet were left out.") }
        var inHead = false, blank = 0, written = 0
        for (r, row) in rows.enumerated() where row.height > 0 {
            if row.header, !inHead, r == 0 { out += "<thead>"; inHead = true } else if !row.header, inHead { out += "</thead><tbody>"; inHead = false }
            let isBlank = row.cells.allSatisfy { $0.text.isEmpty && $0.node?.elements.isEmpty != false && !$0.covered }
            blank = isBlank ? blank : 0
            for copy in 0..<row.copies {
                if isBlank { blank += 1; if blank > 60 { break } }
                written += visible.count
                guard written < SheetReader.cellLimit * 2 else { throw FormatError(.tooLarge, "The sheet is too large to lay out. Delete what isn't needed, then try again.") }
                out += "<tr style=\"height:\(HTML.pt(row.height))\">"
                var i = 0
                while i < visible.count {
                    let k = visible[i], x = row.cells[safe: k] ?? SheetCell()
                    if x.covered { i += 1; continue }
                    let look = skin(x.style ?? columns[k].style)
                    var css = look.css, span = x.spanC > 1 ? visible.filter { $0 >= k && $0 < k + x.spanC }.count : 1
                    let kind = x.node?["office:value-type"] ?? "string", value = x.node?["office:value"].flatMap { Double($0) }
                    if !x.text.isEmpty { if let c = styles.numberColor(x.style ?? columns[k].style, value) { css["color"] = c } }
                    if let value { for i in conditions.css(starts[r] + copy, k, value, styles, base).items { css[i.key] = i.value } }
                    if look.align == nil, !x.text.isEmpty { if kind == "boolean" { css["text-align"] = "center" } else if kind != "string" { css["text-align"] = "right" } }
                    var html = ""
                    if !x.text.isEmpty, let node = x.node {
                        paragraphCSS = styles.textCSS(styles.look("table-cell", x.style ?? columns[k].style, "text-properties"))
                        html = node.all("p").map { p in
                            var state = Inline(css: paragraphCSS), pieces: [Piece] = []
                            inline(p.children, &state, Context(), &pieces)
                            return pieces.map { switch $0 { case .html(let h, _): return h; case .tab: return "\t"; case .outside(let h): return h } }.joined()
                        }.joined(separator: "<br>")
                        paragraphCSS = CSS()
                        if look.rotation != 0 { html = look.rotation == 90 || look.rotation == 270 ? "<div style=\"writing-mode:vertical-rl;\(look.rotation == 90 ? "transform:rotate(180deg);" : "")display:inline-block\">\(html)</div>" : "<div style=\"transform:rotate(\(HTML.n(-look.rotation))deg);display:inline-block\">\(html)</div>" } else if kind == "string", !look.wrap, x.spanC == 1 {
                            var width = columns[k].width
                            let need = TextWidth.of(x.text, size: look.size, bold: look.bold) + 4
                            if need > width {
                                if look.align == nil || look.align == "left", !x.text.contains("\n") {
                                    var j = i + 1
                                    while j < visible.count, need > width {
                                        let other = row.cells[safe: visible[j]]
                                        if let other, !other.text.isEmpty || other.covered || skin(other.style).hasBox || other.node?.elements.isEmpty == false { break }
                                        width += columns[visible[j]].width; j += 1
                                    }
                                    span = j - i
                                }
                                if need > width { css["white-space"] = "pre-wrap" }
                            }
                        }
                    }
                    if copy == 0 {
                        for s in shapes where s.row == r && s.column == k { html += "<div style=\"position:absolute;z-index:1;left:0;top:0;width:\(HTML.pt(max(s.w, 1)));white-space:normal;text-align:left\">\(s.html)</div>" }
                    }
                    // Merged rows can reach past rows that aren't shown.
                    var rowsDown = 1
                    if x.spanR > 1 {
                        var down = 0, j = r
                        while j < rows.count, starts[j] < starts[r] + x.spanR { if rows[j].height > 0 { down += min(rows[j].copies, starts[r] + x.spanR - starts[j]) }; j += 1 }
                        rowsDown = max(down, 1)
                    }
                    let cls = name(css, &classes, &rules)
                    out += "<td\(cls.isEmpty ? "" : " class=\"\(cls)\"")\(span > 1 ? " colspan=\"\(span)\"" : "")\(rowsDown > 1 ? " rowspan=\"\(rowsDown)\"" : "")>\(html)</td>"
                    i += max(span, 1)
                }
                out += "</tr>\n"
            }
        }
        return out + (inHead ? "</thead>" : "") + "</table>"
    }
}
