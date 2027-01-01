import Foundation

/// Word documents as one long page. The header comes first and the footer last, and notes stand at the end of the text.
public enum WordReader {
    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        let package = try OfficePackage(data, name: name)
        let part = package.target(of: "", type: "officeDocument") ?? "word/document.xml"
        guard package.zip.contains(part) else { throw FormatError.damaged(name) }
        let x = try package.xml(part)
        guard let body = x.first("body") else { throw FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) isn't a Word document.") }
        return try WordPage(package, part: part, name: name).page(body)
    }
}

final class WordPage {
    /// Pieces of a line. Every piece of text closes its own tags, so a line can be cut between any two.
    private enum Piece { case text(css: CSS, link: String?, html: String), raw(String), tab(CSS), pageBreak, columnBreak }
    private struct Field { var code = "", inResult = false, link: String?, box: String? }
    private struct Context { var style: WordProps?; var run: WordProps?; var width: Double; var inTable = false; var depth = 0 }
    private struct Notes { var kind, part: String; var x: XNode?; var used: [String] = [] }

    private let package: OfficePackage, part: String, name: String
    private let styles: WordStyles, numbering: WordNumbering, theme: Theme
    private let drawing: Drawing
    private var fields: [Field] = []
    private var footnotes: Notes, endnotes: Notes
    private var breakNext = false
    private var paragraphs = 0
    private var sawPageBreak = false
    private var margins = PageMargins(), inMargin = false
    /// How far pictures reach down that float in the header.
    private var hang = 0.0
    private var page = (width: 612.0, height: 792.0, left: 72.0, top: 72.0, right: 72.0)
    private let base: CSS
    private let baseSize: Double

    init(_ package: OfficePackage, part: String, name: String) {
        self.package = package; self.part = part; self.name = name
        theme = Theme(package.optionalXML(package.target(of: part, type: "theme")))
        styles = WordStyles(package.optionalXML(package.target(of: part, type: "styles")), theme: theme)
        numbering = WordNumbering(package.optionalXML(package.target(of: part, type: "numbering")))
        drawing = Drawing(package: package, store: Drawing.Store(), theme: theme, part: part)
        let foot = package.target(of: part, type: "footnotes") ?? "", end = package.target(of: part, type: "endnotes") ?? ""
        footnotes = Notes(kind: "fn", part: foot, x: package.optionalXML(foot)); endnotes = Notes(kind: "en", part: end, x: package.optionalXML(end))
        var r = styles.defaults.r
        r.add(styles.resolved(styles.defaultParagraph).r)
        baseSize = r.nodes["sz"]?.double("val").map { $0 / 2 } ?? 10
        base = WordPage.css(r, theme, baseSize: nil)
    }

    // MARK: Page

    func page(_ body: XNode) throws -> HTMLBundle {
        // The settings of a section stand at its end.
        var sections: [(nodes: [XNode], settings: XNode?)] = [([], nil)]
        for n in body.elements {
            if n.name == "sectPr" { sections[sections.count - 1].settings = n; continue }
            sections[sections.count - 1].nodes.append(n)
            if n.name == "p", let s = n.at("pPr", "sectPr") { sections[sections.count - 1].settings = s; sections.append(([], nil)) }
        }
        var html = "", isFirst = true
        for s in sections where !s.nodes.isEmpty {
            let size = s.settings?.first("pgSz"), margin = s.settings?.first("pgMar")
            func points(_ n: XNode?, _ k: String, _ standard: Double) -> Double { n?[k].flatMap(WordUnits.points) ?? standard }
            page = (points(size, "w", 612), points(size, "h", 792), points(margin, "left", 72), abs(points(margin, "top", 72)), points(margin, "right", 72))
            let width = max(page.width - page.left - page.right, 72)
            if !isFirst, s.settings?.first("type")?["val"] != "continuous" { breakNext = true }
            isFirst = false
            let cols = s.settings?.first("cols"), count = max(cols?.int("num") ?? 1, cols?.all("col").count ?? 1)
            if count > 1, count < 10 {
                let gap = points(cols, "space", 36), starts = breakNext
                breakNext = false
                let inner = blocks(s.nodes, Context(width: (width - gap * Double(count - 1)) / Double(count)))
                html += "<div style=\"\(starts ? "break-before:page;" : "")column-count:\(count);column-gap:\(HTML.pt(gap))\">\(inner)</div>\n"
            } else { html += blocks(s.nodes, Context(width: width)) }
        }
        html += notes(footnotes) { footnotes } + notes(endnotes) { endnotes }
        readMargins(sections.map(\.settings))
        html = margins.around(html)
        let title = package.coreTitle.isEmpty ? (name as NSString).deletingPathExtension : package.coreTitle
        var css = base
        css["line-height"] = "1.2"
        let sheet = "body,.x{\(css.text)}\nh1,h2,h3,h4,h5,h6{font:inherit;margin:0;break-after:avoid;page-break-after:avoid}\np,.p{margin:0;white-space:pre-wrap;tab-size:36pt;orphans:2;widows:2}\n.p{position:relative}\ntable{border-collapse:collapse;border-spacing:0;font-size:inherit}\ntd{padding:0;vertical-align:top;overflow-wrap:break-word}\na{color:inherit;text-decoration:inherit}\nsup,sub{line-height:0;font-size:65%}\nimg{vertical-align:bottom}\n"
        let language = styles.defaults.r.attributes["lang"]?["val"] ?? ""
        return HTMLBundle(html: HTML.document(title: title, language: language, css: sheet, body: html), resources: drawing.store.files.files, title: title, notes: package.zip.damageNotes() + margins.notes)
    }

    /// The header and footer of the first page.
    private func readMargins(_ sections: [XNode?]) {
        guard let index = sections.firstIndex(where: { $0 != nil }), let own = sections[index] else { return }
        func file(_ r: XNode) -> String? { r["r:id"].flatMap { package.links(of: part)[$0] }.flatMap { $0.external ? nil : $0.target } }
        let isOwn = own.first("titlePg")?.isOn == true
        func versions(_ kind: String) -> [String] {
            (isOwn ? ["first", "default"] : ["default"]).compactMap { type in own.all(kind + "Reference").first { ($0["type"] ?? "default") == type }.flatMap(file) }
        }
        inMargin = true
        var shown = Set<String>()
        defer { drawing.part = part; inMargin = false; fields = []; breakNext = false }
        let size = own.first("pgSz"), margin = own.first("pgMar")
        let width = (size?["w"].flatMap(WordUnits.points) ?? 612) - (margin?["left"].flatMap(WordUnits.points) ?? 72) - (margin?["right"].flatMap(WordUnits.points) ?? 72)
        func read(_ p: String) -> String {
            shown.insert(p); drawing.part = p; fields = []; breakNext = false
            return blocks(package.optionalXML(p)?.elements ?? [], Context(width: max(width, 72)))
        }
        hang = 0
        let header = PageMargins.first(versions("header"), read), logo = hang, footer = PageMargins.first(versions("footer"), read)
        margins.header = header; margins.footer = footer
        margins.room = min(max(abs(margin?["top"].flatMap(WordUnits.points) ?? 72) - (margin?["header"].flatMap(WordUnits.points) ?? 36), 28, logo), 200)
        // Other pages and sections can have some of their own, often with the same words.
        func words(_ p: String) -> String { (package.optionalXML(p)?.findAll("t") ?? []).map(\.string).joined().filter(\.isLetter) }
        let known = Set(shown.map(words) + [""])
        let all = Set(sections.compactMap { $0 }.flatMap { $0.all("headerReference") + $0.all("footerReference") }.compactMap(file))
        margins.hasOthers = all.subtracting(shown).contains { !known.contains(words($0)) && words($0).count > 12 }
    }

    private func notes(_ n: Notes, _ now: () -> Notes) -> String {
        guard !n.used.isEmpty else { return "" }
        var out = "<div style=\"margin-top:18pt;border-top:.75pt solid #808080;width:144pt\"></div>\n"
        drawing.part = n.part
        defer { drawing.part = part }
        var i = 0
        // A note can refer to another one, so the list may grow on the way.
        while i < now().used.count, i < 50_000 {
            let id = now().used[i]
            let note = n.x?.elements.first { $0["id"] == id }
            out += "<div id=\"\(n.kind)\(i + 1)\">" + blocks(note?.elements ?? [], Context(width: page.width - page.left - page.right)) + "</div>\n"
            i += 1
        }
        return out
    }
    private func noteLabel(_ n: Notes, _ i: Int) -> String { n.kind == "fn" ? "\(i)" : WordNumbering.roman(i) }

    // MARK: Blocks

    private func blocks(_ nodes: [XNode], _ c: Context) -> String {
        var out = "", after = 0.0, last: (style: String, contextual: Bool, border: String)?
        guard c.depth < 60 else { return "" }
        // Paragraphs with the same borders share one box.
        var framed = false
        func close() { if framed { out += "</div>\n"; framed = false } }
        func walk(_ nodes: [XNode]) {
            for n in nodes {
                switch n.name {
                case "p":
                    let r = paragraph(n, c, previous: last, space: after)
                    guard !r.html.isEmpty else { continue }
                    if r.key?.border != last?.border {
                        close()
                        if !r.frame.isEmpty { out += "<div\(r.frame.attribute)>"; framed = true }
                    }
                    out += r.html; after = r.after; last = r.key
                case "tbl":
                    close()
                    let html = table(n, c)
                    if after > 0 { out += "<div style=\"height:\(HTML.pt(after))\"></div>" }
                    out += html; after = 0; last = nil
                case "sdt": walk(n.first("sdtContent")?.elements ?? [])
                case "customXml", "ins", "moveTo", "smartTag": walk(n.elements)
                case "AlternateContent": walk((n.first("Fallback") ?? n.first("Choice"))?.elements ?? [])
                case "altChunk": out += Drawing.missing(c.width, 40, "Part of the document that was linked from another file")
                case "oMathPara", "oMath": out += "<div class=\"p\">\(MathML.html(n, block: true))</div>\n"; after = 0
                default: break
                }
            }
        }
        walk(nodes)
        close()
        if after > 0, c.inTable { out += "<div style=\"height:\(HTML.pt(after))\"></div>" }
        return out
    }

    private func paragraph(_ n: XNode, _ c: Context, previous: (style: String, contextual: Bool, border: String)?, space: Double) -> (html: String, after: Double, key: (style: String, contextual: Bool, border: String)?, frame: CSS) {
        paragraphs += 1
        let direct = n.first("pPr")
        let styleID = direct?.first("pStyle")?["val"] ?? styles.defaultParagraph
        let style = styles.resolved(styleID)
        var p = styles.defaults.p, r = styles.defaults.r
        if let s = c.style { p.add(s) }
        if let s = c.run { r.add(s) }
        // List settings of the paragraph itself beat its style. A style's own beat the list it names.
        var number = direct?.first("numPr"), fromStyle = false
        if number == nil { number = style.p.nodes["numPr"]; fromStyle = number != nil }
        var label: (text: String, level: WordNumbering.Level)?
        var numID = number?.first("numId")?["val"]
        if numID == nil, number != nil { numID = style.p.nodes["numPr"]?.first("numId")?["val"] }
        var levelProps: XNode?
        if let id = numID, id != "0" {
            let i = min(max(number?.first("ilvl")?.int("val") ?? styles.chain(styleID).reversed().lazy.compactMap { [numbering] in numbering.level(of: self.id(of: $0), id) }.first ?? 0, 0), 8)
            if let l = numbering.level(id, i) {
                levelProps = l.pPr
                if let t = numbering.next(id, i) { label = (t, l) }
            }
        }
        if fromStyle { p.add(levelProps); p.add(style.p) } else { p.add(style.p); p.add(levelProps) }
        p.add(direct)
        r.add(style.r)

        var pieces = inline(n.elements, r, c)
        if n.at("pPr", "rPr", "vanish")?.isOn == true, pieces.isEmpty { return ("", space, previous, CSS()) }
        let baseCSS = WordPage.css(r, theme, baseSize: baseSize)

        // Look of the paragraph
        var css = baseCSS.minus(base)
        let size = r.nodes["sz"]?.double("val").map { $0 / 2 } ?? 10
        let rtl = p.on("bidi")
        if rtl { css["direction"] = "rtl" }
        switch p.nodes["jc"]?["val"] {
        case "center": css["text-align"] = "center"
        case "right": css["text-align"] = rtl ? "left" : "right"
        case "end": css["text-align"] = "end"
        case "both", "distribute", "lowKashida", "mediumKashida", "highKashida", "thaiDistribute": css["text-align"] = "justify"
        case "left" where rtl: css["text-align"] = "right"
        default: break
        }
        if let line = p.attributes["spacing"]?["line"], let v = WordUnits.points(line) {
            switch p.attributes["spacing"]?["lineRule"] {
            case "exact": css["line-height"] = HTML.pt(v)
            case "atLeast": css["line-height"] = "max(\(HTML.pt(v)),1.2em)"
            default: if abs(v / 12 - 1) > 0.01 { css["line-height"] = HTML.n(max(v / 12, 0.1) * 1.2) }
            }
        }
        func gap(_ side: String) -> Double {
            let s = p.attributes["spacing"]
            if ["1", "true", "on"].contains(s?[side + "Autospacing"]) { return label == nil ? 14 : 0 }
            if let lines = s?[side + "Lines"].flatMap(Double.init), lines > 0 { return lines / 100 * 12 }
            return s?[side].flatMap(WordUnits.points) ?? 0
        }
        let contextual = p.on("contextualSpacing"), same = previous?.style == styleID
        let top = same && contextual ? 0 : gap("before"), above = same && previous?.contextual == true ? 0 : space
        // Between two paragraphs only the larger gap counts.
        let space = max(top, above)
        if space != 0 { css["margin-top"] = HTML.pt(space) }
        if p.on("keepNext") { css["break-after"] = "avoid" }
        if p.on("keepLines") { css["break-inside"] = "avoid" }
        if p.on("pageBreakBefore") { breakNext = true }

        let ind = p.attributes["ind"]
        func indent(_ a: String, _ b: String) -> Double { (ind?[a] ?? ind?[b]).flatMap(WordUnits.points) ?? 0 }
        let left = indent("start", "left"), right = indent("end", "right")
        let first = (ind?["firstLine"]).flatMap(WordUnits.points) ?? -((ind?["hanging"]).flatMap(WordUnits.points) ?? 0)
        if left != 0 { css["margin-inline-start"] = HTML.pt(left) }
        if right != 0 { css["margin-inline-end"] = HTML.pt(right) }
        if first != 0 { css["text-indent"] = HTML.pt(first) }

        // Borders between paragraphs that look alike become one box.
        let borders = p.nodes["pBdr"], borderKey = (borders?.elements.map { $0.name + $0.attributes.map(\.value).joined() }.joined() ?? "") + (borders == nil ? "" : "|\(left)|\(right)")
        let joins = borders != nil && previous?.border == borderKey
        var frame = CSS()
        if borders != nil {
            for side in ["top", "bottom", "left", "right"] {
                guard let b = borders?.first(side), let line = border(b) else { continue }
                frame["border-" + side] = line
                frame["padding-" + side] = HTML.pt(min(b.double("space") ?? 0, 31))
            }
            frame["margin-inline-start"] = HTML.pt(left + min(first, 0)); frame["margin-inline-end"] = HTML.pt(right)
            css["margin-inline-start"] = first < 0 ? HTML.pt(-first) : nil; css["margin-inline-end"] = nil
            if !joins {
                frame["margin-top"] = css["margin-top"]; css["margin-top"] = nil
                if breakNext { frame["break-before"] = "page"; breakNext = false }
            } else if let between = border(borders?.first("between")) { css["border-top"] = between }
        }
        if let fill = shade(p.nodes["shd"]) { css["background"] = fill }

        let level = c.inTable ? 0 : styles.headingLevel(styleID, p)

        // The label of a list item
        if let label {
            var lr = r
            lr.add(n.at("pPr", "rPr")); lr.add(label.level.rPr)
            // Underlining the text doesn't underline its number.
            if label.level.rPr?.first("u") == nil { lr.nodes["u"] = nil }
            let font = lr.attributes["rFonts"]?["ascii"] ?? ""
            var text = SymbolFont.text(label.text, font: font)
            if label.level.format == "bullet", text.isEmpty { text = " " }
            var look = WordPage.css(lr, theme, baseSize: size, symbol: SymbolFont.isSymbol(font)).minus(baseCSS)
            if SymbolFont.isSymbol(font) { look["font-family"] = "Helvetica,Arial,sans-serif" }
            look["display"] = "inline-block"; look["text-indent"] = "0"
            switch label.level.suffix {
            case "nothing": break
            case "space": look["padding-inline-end"] = ".25em"
            default:
                // The text starts at the hanging indent, or at the next tab stop if there is none.
                let stop = first < 0 ? -first : (p.nodes["tabs"]?.elements.compactMap { $0["pos"].flatMap(WordUnits.points) }.map { $0 - left - first }.filter { $0 > 0 }.min() ?? 18)
                look["min-width"] = HTML.pt(stop)
                look["white-space"] = "pre"
                text += " "
            }
            if label.level.pPr != nil, label.level.suffix == "tab", text.count > 1 { look["box-sizing"] = "border-box" }
            pieces.insert(.raw("<span\(look.attribute)>\(HTML.escape(text))</span>"), at: 0)
        }

        // Cut at page and column breaks
        var parts: [[Piece]] = [[]], breaks: [String] = [breakNext ? "page" : ""]
        breakNext = false
        for q in pieces {
            switch q {
            case .pageBreak: parts.append([]); breaks.append("page"); sawPageBreak = true
            case .columnBreak: parts.append([]); breaks.append("column")
            default: parts[parts.count - 1].append(q)
            }
        }
        // A break at the very end belongs to what follows.
        if parts.count > 1, parts.last?.isEmpty ?? false {
            parts.removeLast()
            if breaks.removeLast() == "page" { breakNext = true }
        }
        var html = ""
        for (i, part) in parts.enumerated() {
            if i == 0, parts.count > 1, part.isEmpty, breaks[0].isEmpty { continue }
            var look = css
            if !breaks[i].isEmpty { look["break-before"] = breaks[i]; if i > 0 { look["margin-top"] = nil } }
            if i > 0, first < 0 || first > 0 { look["text-indent"] = nil }
            var inner = arrange(part, p, left: left, first: i == 0 ? first : 0, width: c.width - left - right)
            let blank = inner.isEmpty
            // A line that only had the page number
            if blank, inMargin, !part.isEmpty { continue }
            if blank { inner = "<br>" }
            let isBlock = inner.contains("<div") || inner.contains("<table")
            if level > 0, !blank { html += "<h\(level) class=\"p\"\(look.attribute)>\(inner)</h\(level)>\n" }
            else if isBlock { html += "<div class=\"p\"\(look.attribute)>\(inner)</div>\n" }
            else { html += "<p\(look.attribute)>\(inner)</p>\n" }
        }
        return (html, gap("after"), (styleID, contextual, borderKey), frame)
    }
    private func id(of s: WordStyles.Style) -> String { s.node["styleId"] ?? "" }

    /// Puts tabs where the paragraph's tab stops are, as far as a web page can.
    private func arrange(_ pieces: [Piece], _ p: WordProps, left: Double, first: Double, width: Double) -> String {
        let count = pieces.reduce(0) { if case .tab = $1 { return $0 + 1 }; return $0 }
        guard count > 0 else { return inMargin ? margins.clean(join(pieces[...])) : join(pieces[...]) }
        let stops = (p.nodes["tabs"]?.elements ?? []).compactMap { t -> TabLayout.Stop? in
            guard let kind = t["val"], kind != "clear", let at = t["pos"].flatMap(WordUnits.points) else { return nil }
            return TabLayout.Stop(at: at - left, kind: kind == "end" ? "right" : kind, leader: t["leader"] ?? "none")
        }
        let tabs = pieces.compactMap { q -> CSS? in if case .tab(let css) = q { return css }; return nil }
        let segments = pieces.split(omittingEmptySubsequences: false) { if case .tab = $0 { return true }; return false }.enumerated().map { i, s in
            TabLayout.Segment(html: inMargin ? margins.clean(join(s)) : join(s), width: s.reduce(0.0) { sum, q in if case .text(_, _, let h) = q { return sum + Double(h.count) * 5 }; return sum }, tab: tabs[safe: i] ?? CSS())
        }
        return TabLayout.arrange(segments, stops, first: first, width: width)
    }

    private func join(_ pieces: ArraySlice<Piece>) -> String {
        var out = "", open: (css: CSS, link: String?, html: String)?
        func flush() {
            guard let o = open else { return }
            open = nil
            let raised = o.css["vertical-align"]
            var css = o.css
            var html = o.html
            if raised == "super" || raised == "sub" {
                css["vertical-align"] = nil
                let tag = raised == "super" ? "sup" : "sub"
                html = "<\(tag)>\(html)</\(tag)>"
            }
            if let l = o.link { out += "<a href=\"\(HTML.escape(l))\"\(css.attribute)>\(html)</a>" } else { out += css.isEmpty ? html : "<span\(css.attribute)>\(html)</span>" }
        }
        for p in pieces {
            switch p {
            case .text(let css, let link, let html):
                if let o = open, o.link == link, o.css.text == css.text { open?.html += html } else { flush(); open = (css, link, html) }
            case .raw(let html): flush(); out += html
            case .tab: flush(); out += "\t"
            case .pageBreak, .columnBreak: break
            }
        }
        flush()
        return out
    }

    // MARK: Text

    private var visible: Bool { fields.allSatisfy { $0.inResult && !isPageNumber($0.code) } }
    /// Page numbers in a header or footer. Those in the text stay as they were saved.
    private func isPageNumber(_ code: String) -> Bool { inMargin && ["PAGE", "NUMPAGES", "SECTIONPAGES"].contains(code.split(separator: " ").first?.uppercased() ?? "") }

    private func inline(_ nodes: [XNode], _ paragraph: WordProps, _ c: Context, link: String? = nil) -> [Piece] {
        var out: [Piece] = []
        for n in nodes {
            switch n.name {
            case "r": out += run(n, paragraph, c, link: link)
            case "hyperlink":
                var target: String?
                if let id = n["r:id"], let l = package.links(of: drawing.part)[id] { target = HTML.link(l.target) }
                if target == nil, let a = n["anchor"], !a.isEmpty { target = "#" + anchor(a) }
                out += inline(n.elements, paragraph, c, link: target ?? link)
            case "fldSimple":
                let code = n["instr"] ?? ""
                if isPageNumber(code) { out.append(.raw(String(PageMargins.number))); break }
                out += inline(n.elements, paragraph, c, link: WordPage.link(code) ?? link)
            case "bookmarkStart": if let b = n["name"], b != "_GoBack", visible { out.append(.raw("<a id=\"\(HTML.escape(anchor(b)))\"></a>")) }
            case "sdt": out += inline(n.first("sdtContent")?.elements ?? [], paragraph, c, link: link)
            case "ins", "moveTo", "smartTag", "customXml", "dir", "bdo": out += inline(n.elements, paragraph, c, link: link)
            case "oMath": if visible { out.append(.raw(MathML.html(n, block: false))) }
            case "oMathPara": if visible { out.append(.raw(MathML.html(n, block: true))) }
            case "AlternateContent": out += inline((n.first("Choice") ?? n.first("Fallback"))?.elements ?? [], paragraph, c, link: link)
            default: break
            }
        }
        return out
    }
    private func anchor(_ s: String) -> String { "b-" + s }
    /// The address in a HYPERLINK field.
    private static func link(_ code: String) -> String? {
        let words = code.trimmingCharacters(in: .whitespaces)
        guard words.uppercased().hasPrefix("HYPERLINK") else { return nil }
        var parts: [String] = [], quoted = false, current = ""
        for ch in words.dropFirst(9) {
            if ch == "\"" || ch == "“" || ch == "”" { quoted.toggle(); if !quoted { parts.append(current); current = "" } } else if ch == " ", !quoted { if !current.isEmpty { parts.append(current); current = "" } } else { current.append(ch) }
        }
        if !current.isEmpty { parts.append(current) }
        if let i = parts.firstIndex(where: { $0.lowercased() == "\\l" }), i + 1 < parts.count, i == 0 { return "#b-" + parts[i + 1] }
        return parts.first { !$0.hasPrefix("\\") }.flatMap(HTML.link)
    }

    private func run(_ n: XNode, _ paragraph: WordProps, _ c: Context, link: String?) -> [Piece] {
        var r = paragraph
        let direct = n.first("rPr")
        if let s = direct?.first("rStyle")?["val"] { r.add(styles.resolved(s).r) }
        r.add(direct)
        if r.on("vanish") && !r.on("specVanish") {
            // Hidden text can still hold the start or end of a field.
            guard n.first("fldChar") != nil || n.first("instrText") != nil else { return [] }
        }
        let font = r.attributes["rFonts"]?["ascii"] ?? r.attributes["rFonts"]?["hAnsi"] ?? ""
        let look = WordPage.css(r, theme, baseSize: paragraph.nodes["sz"]?.double("val").map { $0 / 2 } ?? 10), css = look.minus(WordPage.css(paragraph, theme, baseSize: paragraph.nodes["sz"]?.double("val").map { $0 / 2 } ?? 10))
        var out: [Piece] = []
        func text(_ html: String) { if visible, !html.isEmpty { out.append(.text(css: css, link: fields.last { $0.link != nil }?.link ?? link, html: html)) } }
        func content(_ nodes: [XNode]) {
            for e in nodes {
                switch e.name {
                case "t": text(HTML.escape(SymbolFont.text(e.string, font: font)))
                case "tab", "ptab": if visible { out.append(.tab(look)) }
                case "br":
                    guard visible else { break }
                    switch e["type"] { case "page": out.append(.pageBreak); case "column": out.append(.columnBreak); default: text("<br>") }
                case "cr": text("<br>")
                case "pgNum": if inMargin { text(String(PageMargins.number)) }
                case "noBreakHyphen": text("\u{2011}")
                case "softHyphen": text("\u{AD}")
                case "sym":
                    if let v = e["char"].flatMap({ UInt32($0, radix: 16) }) {
                        let code = v >= 0xF000 && v <= 0xF0FF ? v - 0xF000 : v
                        text(HTML.escape(SymbolFont.character(code, font: e["font"] ?? "") ?? Unicode.Scalar(v).map { String($0) } ?? ""))
                    }
                case "fldChar":
                    switch e["fldCharType"] {
                    case "begin":
                        var f = Field()
                        if let b = e.at("ffData", "checkBox") { f.box = (b.first("checked") ?? b.first("default"))?.isOn == true && (b.first("checked") ?? b.first("default"))?["val"] != "0" ? "☒" : "☐" }
                        if fields.count < 64 { fields.append(f) }
                    case "separate": if !fields.isEmpty { fields[fields.count - 1].inResult = true; fields[fields.count - 1].link = WordPage.link(fields[fields.count - 1].code) }
                    case "end":
                        guard let f = fields.popLast() else { break }
                        if let b = f.box { text(b) }
                        if isPageNumber(f.code) { text(String(PageMargins.number)) }
                    default: break
                    }
                case "instrText": if !fields.isEmpty, fields[fields.count - 1].code.count < 4000 { fields[fields.count - 1].code += e.string }
                case "footnoteReference", "endnoteReference":
                    guard visible, let id = e["id"], !["1", "true", "on"].contains(e["customMarkFollows"]) else { break }
                    let i: Int, isFoot = e.name == "footnoteReference"
                    if isFoot { footnotes.used.append(id); i = footnotes.used.count } else { endnotes.used.append(id); i = endnotes.used.count }
                    let notes = isFoot ? footnotes : endnotes
                    out.append(.raw("<a href=\"#\(notes.kind)\(i)\"><sup>\(noteLabel(notes, i))</sup></a>"))
                case "footnoteRef", "endnoteRef":
                    noteNumbers[e.name, default: 0] += 1
                    out.append(.raw("<sup>\(noteLabel(e.name == "footnoteRef" ? footnotes : endnotes, noteNumbers[e.name] ?? 1))</sup>"))
                case "drawing": if visible { for d in e.elements { out.append(.raw(self.drawing(d, c))) } }
                case "pict", "object": if visible { out.append(.raw(vml(e, c))) }
                case "AlternateContent":
                    // Newer chart kinds come with a picture of themselves, which is the better choice.
                    let choice = e.first("Choice").flatMap { $0["Requires"]?.hasPrefix("cx") == true ? nil : $0.elements } ?? []
                    content(choice.contains { ["drawing", "pict", "t", "sym"].contains($0.name) } ? choice : e.first("Fallback")?.elements ?? [])
                case "ruby":
                    let above = e.first("rt")?.all("r").flatMap { $0.all("t") }.map(\.string).joined() ?? "", under = e.first("rubyBase")?.all("r").flatMap { $0.all("t") }.map(\.string).joined() ?? ""
                    text("<ruby>\(HTML.escape(under))<rt>\(HTML.escape(above))</rt></ruby>")
                default: break
                }
            }
        }
        content(n.elements)
        return out
    }
    private var noteNumbers: [String: Int] = [:]

    /// Text properties as CSS. `baseSize` is the size of the text around it.
    private static func css(_ r: WordProps, _ theme: Theme, baseSize: Double?, symbol: Bool = false) -> CSS {
        var css = CSS()
        let f = r.attributes["rFonts"]
        if !symbol {
            let themed = f?["asciiTheme"] ?? f?["hAnsiTheme"]
            let font = themed.map { $0.hasPrefix("major") ? theme.majorFont : theme.minorFont }.flatMap { $0.isEmpty ? nil : $0 } ?? f?["ascii"] ?? f?["hAnsi"] ?? "Times New Roman"
            if !SymbolFont.isSymbol(font) { css["font-family"] = HTML.font(font) }
        }
        let size = r.nodes["sz"]?.double("val").map { min(max($0 / 2, 1), 1638) } ?? 10
        css["font-size"] = HTML.pt(size)
        css["font-weight"] = r.on("b") ? "bold" : "normal"
        css["font-style"] = r.on("i") ? "italic" : "normal"
        css["color"] = color(r.nodes["color"], theme) ?? "#000000"
        var lines: [String] = [], kind = ""
        if let u = r.nodes["u"], let v = u["val"], v != "none" {
            lines.append("underline")
            kind = v == "double" ? " double" : v.contains("dot") || v.contains("Dot") ? " dotted" : v.contains("ash") ? " dashed" : v.contains("wav") ? " wavy" : ""
            if let c = u["color"], c != "auto", let x = RGBA(hex: c) { kind += " " + x.hex }
        }
        if r.on("strike") || r.on("dstrike") { lines.append("line-through") }
        if !lines.isEmpty { css["text-decoration"] = lines.joined(separator: " ") + kind }
        switch r.nodes["vertAlign"]?["val"] { case "superscript": css["vertical-align"] = "super"; case "subscript": css["vertical-align"] = "sub"; default:
            if let p = r.nodes["position"]?.double("val"), p != 0 { css["position"] = "relative"; css["bottom"] = HTML.pt(p / 2) }
        }
        if r.on("caps") { css["text-transform"] = "uppercase" }
        if r.on("smallCaps") { css["font-variant"] = "small-caps" }
        if let s = r.nodes["spacing"]?["val"].flatMap(WordUnits.points) ?? r.twips("spacing", "val"), s != 0 { css["letter-spacing"] = HTML.pt(s) }
        if let h = r.nodes["highlight"]?["val"], h != "none", let c = RGBA(hex: RGBA.named[h] ?? "") { css["background"] = c.hex } else if let s = shade(r.nodes["shd"], theme) { css["background"] = s }
        if r.nodes["bdr"] != nil, r.nodes["bdr"]?["val"] != "none", r.nodes["bdr"]?["val"] != "nil" { css["border"] = ".5pt solid" }
        return css
    }
    private static func color(_ n: XNode?, _ theme: Theme, _ key: String = "val", _ themeKey: String = "themeColor") -> String? {
        guard let n else { return nil }
        if let t = n[themeKey] {
            let names = ["text1": "dk1", "background1": "lt1", "text2": "dk2", "background2": "lt2", "dark1": "dk1", "light1": "lt1", "dark2": "dk2", "light2": "lt2", "hyperlink": "hlink", "followedHyperlink": "folHlink"]
            if var c = theme.colors[names[t] ?? t] {
                let prefix = themeKey == "themeColor" ? "theme" : "themeFill"
                if let s = n[prefix + "Shade"].flatMap({ Int($0, radix: 16) }) { c = c.tinted(Double(s) / 255 - 1) }
                if let s = n[prefix + "Tint"].flatMap({ Int($0, radix: 16) }) { c = c.tinted(1 - Double(s) / 255) }
                return c.hex
            }
        }
        guard let v = n[key], v != "auto" else { return nil }
        return RGBA(hex: v)?.hex
    }
    private func shade(_ n: XNode?) -> String? { WordPage.shade(n, theme) }
    private static func shade(_ n: XNode?, _ theme: Theme) -> String? {
        guard let n else { return nil }
        let fill = color(n, theme, "fill", "themeFill")
        guard let v = n["val"], v != "clear", v != "nil" else { return fill }
        let front = color(n, theme) ?? "#000000"
        if v == "solid" { return front }
        guard v.hasPrefix("pct"), let k = Double(v.dropFirst(3)), let a = RGBA(hex: fill ?? "ffffff"), let b = RGBA(hex: front) else { return fill }
        let m = k / 100
        return RGBA(r: a.r + (b.r - a.r) * m, g: a.g + (b.g - a.g) * m, b: a.b + (b.b - a.b) * m).hex
    }
    private func border(_ b: XNode?) -> String? {
        guard let b, let v = b["val"], v != "nil", v != "none" else { return nil }
        let size = min(max((b.double("sz") ?? 4) / 8, 0.25), 12)
        let style = v == "double" || v == "triple" ? "double" : v == "dotted" ? "dotted" : v.lowercased().contains("dash") ? "dashed" : "solid"
        return "\(HTML.pt(style == "double" ? max(size * 3, 2.25) : size)) \(style) \(WordPage.color(b, theme, "color") ?? "#000000")"
    }

    // MARK: Tables

    private func table(_ t: XNode, _ c: Context) -> String {
        let own = t.first("tblPr"), styleID = own?.first("tblStyle")?["val"] ?? styles.defaultTable
        let chain = styles.chain(styleID)
        let look = own?.first("tblLook")
        let bits = look?["val"].flatMap { Int($0, radix: 16) } ?? 0x04A0
        func uses(_ name: String, _ bit: Int) -> Bool { look?[name].map { ["1", "true", "on"].contains($0) } ?? (bits & bit != 0) }
        let firstRow = uses("firstRow", 0x20), lastRow = uses("lastRow", 0x40), firstColumn = uses("firstColumn", 0x80), lastColumn = uses("lastColumn", 0x100), rowBands = !uses("noHBand", 0x200), columnBands = !uses("noVBand", 0x400)

        // Table properties: the style's, then the table's own.
        var props = WordProps()
        for s in chain { props.add(s.node.first("tblPr")) }
        props.add(own)
        var baseP = WordProps(), baseR = WordProps()
        for s in chain { baseP.add(s.node.first("pPr")); baseR.add(s.node.first("rPr")) }
        let bandSize = max(props.nodes["tblStyleRowBandSize"]?.int("val") ?? 1, 1), columnBandSize = max(props.nodes["tblStyleColBandSize"]?.int("val") ?? 1, 1)
        var conditions: [String: (tc: WordProps, p: WordProps, r: WordProps)] = [:]
        for s in chain {
            for x in s.node.all("tblStylePr") {
                guard let type = x["type"] else { continue }
                var v = conditions[type] ?? (WordProps(), WordProps(), WordProps())
                v.tc.add(x.first("tcPr")); v.p.add(x.first("pPr")); v.r.add(x.first("rPr"))
                conditions[type] = v
            }
            if let x = s.node.first("tcPr") { var v = conditions["wholeTable"] ?? (WordProps(), WordProps(), WordProps()); v.tc.add(x); conditions["wholeTable"] = v }
        }

        var rows: [XNode] = []
        func collect(_ nodes: [XNode]) {
            for n in nodes {
                if n.name == "tr", n.at("trPr", "del") == nil, n.at("trPr", "hidden")?.isOn != true { rows.append(n) }
                else if n.name == "sdt" { collect(n.first("sdtContent")?.elements ?? []) } else if ["customXml", "ins", "moveTo"].contains(n.name) { collect(n.elements) }
            }
        }
        collect(t.elements)
        guard !rows.isEmpty else { return "" }

        struct Cell { var node: XNode; var column: Int; var span: Int; var rows = 1; var continues = false }
        var grid: [[Cell]] = [], above: [Int: (row: Int, cell: Int)] = [:], columns = 0
        for (i, row) in rows.enumerated() {
            var line: [Cell] = [], at = min(max(row.at("trPr", "gridBefore")?.int("val") ?? 0, 0), 200), next: [Int: (row: Int, cell: Int)] = [:]
            func cells(_ nodes: [XNode]) {
                for n in nodes {
                    if n.name == "tc" {
                        let span = min(max(n.at("tcPr", "gridSpan")?.int("val") ?? 1, 1), 200)
                        var cell = Cell(node: n, column: at, span: span)
                        if let m = n.at("tcPr", "vMerge") {
                            if m["val"] != "restart", let top = above[at] { grid[top.row][top.cell].rows += 1; cell.continues = true; next[at] = top } else { next[at] = (i, line.count) }
                        }
                        line.append(cell); at += span
                    } else if n.name == "sdt" { cells(n.first("sdtContent")?.elements ?? []) } else if ["customXml", "ins"].contains(n.name) { cells(n.elements) }
                }
            }
            cells(row.elements)
            grid.append(line); above = next; columns = max(columns, at)
        }

        // Widths
        var widths = (t.first("tblGrid")?.all("gridCol") ?? []).map { $0["w"].flatMap(WordUnits.points) ?? 0 }
        columns = min(max(columns, 1), 1000)
        widths = Array(widths.prefix(columns)) + [Double](repeating: 0, count: max(0, columns - widths.count))
        for line in grid { for x in line where x.span == 1 && x.column < columns && widths[x.column] <= 0 { if let w = x.node.at("tcPr", "tcW"), w["type"] == "dxa" || w["type"] == nil { widths[x.column] = w["w"].flatMap(WordUnits.points) ?? 0 } } }
        var total = widths.reduce(0, +)
        let tableWidth = props.nodes["tblW"]
        var target = total
        if tableWidth?["type"] == "pct", let w = tableWidth?["w"] {
            let share = w.hasSuffix("%") ? (Double(w.dropLast()) ?? 100) / 100 : (Double(w) ?? 5000) / 5000
            target = c.width * min(max(share, 0.02), 2)
        } else if tableWidth?["type"] == "dxa", let w = tableWidth?["w"].flatMap(WordUnits.points), w > 0, total <= 0 { target = w }
        if total > 0, target > 0, widths.allSatisfy({ $0 > 0 }) { widths = widths.map { $0 * target / total }; total = target }
        let fixed = total > 0 && widths.allSatisfy { $0 > 0 }

        var css = CSS()
        if fixed { css["width"] = HTML.pt(total); css["table-layout"] = "fixed" } else if target > 0 { css["width"] = HTML.pt(target) }
        let ind = props.nodes["tblInd"]?["w"].flatMap(WordUnits.points) ?? 0
        switch props.nodes["jc"]?["val"] {
        case "center": css["margin-left"] = "auto"; css["margin-right"] = "auto"
        case "right", "end": css["margin-left"] = "auto"
        default: if ind != 0, !c.inTable { css["margin-left"] = HTML.pt(max(ind, -36)) }
        }
        if props.on("bidiVisual") { css["direction"] = "rtl" }
        if breakNext { css["break-before"] = "page"; breakNext = false }
        let spacing = props.nodes["tblCellSpacing"]?["w"].flatMap(WordUnits.points) ?? 0
        if spacing > 0 { css["border-collapse"] = "separate"; css["border-spacing"] = HTML.pt(spacing * 2) }

        let edges = props.nodes["tblBorders"], margins = props.nodes["tblCellMar"]
        var out = "<table\(css.attribute)>"
        if fixed { out += "<colgroup>" + widths.map { "<col style=\"width:\(HTML.pt($0))\">" }.joined() + "</colgroup>" }
        let headers = rows.prefix { $0.at("trPr", "tblHeader")?.isOn == true }.count
        if headers > 0, headers < rows.count { out += "<thead>" }
        for (i, line) in grid.enumerated() {
            let row = rows[i], exception = row.at("tblPrEx", "tblBorders")
            var rowCSS = CSS()
            if let h = row.at("trPr", "trHeight"), let v = h["val"].flatMap(WordUnits.points), v > 0 { rowCSS["height"] = HTML.pt(v) }
            if row.at("trPr", "cantSplit")?.isOn == true { rowCSS["break-inside"] = "avoid" }
            out += "<tr\(rowCSS.attribute)>"
            if let g = row.at("trPr", "gridBefore")?.int("val"), g > 0 { out += "<td colspan=\"\(min(g, 200))\"></td>" }
            for x in line where !x.continues {
                let tc = x.node.first("tcPr"), bottomRow = i + x.rows - 1, rightColumn = x.column + x.span - 1
                // Which parts of the table style apply here, weakest first.
                var names = ["wholeTable"]
                let isFirst = firstRow && i == 0, isLast = lastRow && i == rows.count - 1 && rows.count > 1, isLeft = firstColumn && x.column == 0, isRight = lastColumn && rightColumn == columns - 1
                if columnBands { let k = (x.column - (firstColumn ? 1 : 0)); if k >= 0 { names.append(k / columnBandSize % 2 == 0 ? "band1Vert" : "band2Vert") } }
                if rowBands, !isFirst, !isLast { let k = i - (firstRow ? 1 : 0); if k >= 0 { names.append(k / bandSize % 2 == 0 ? "band1Horz" : "band2Horz") } }
                if isLeft { names.append("firstCol") }
                if isRight { names.append("lastCol") }
                if isFirst { names.append("firstRow") }
                if isLast { names.append("lastRow") }
                if isFirst, isLeft { names.append("nwCell") }
                if isFirst, isRight { names.append("neCell") }
                if isLast, isLeft { names.append("swCell") }
                if isLast, isRight { names.append("seCell") }
                var cp = baseP, cr = baseR, cell = WordProps()
                for n in names { if let v = conditions[n] { cp.add(v.p); cr.add(v.r); cell.add(v.tc) } }
                let styled = cell.nodes["tcBorders"]
                cell.add(tc)

                var look = CSS()
                func line(_ side: String, _ alternative: String, inner: String, atEdge: Bool) -> XNode? {
                    let direct = tc?.first("tcBorders")
                    if let own = direct?.first(side) ?? direct?.first(alternative) { return own }
                    if let own = styled?.first(side) ?? styled?.first(alternative) { return own }
                    guard atEdge else { return styled?.first(inner) ?? exception?.first(inner) ?? edges?.first(inner) }
                    if let own = exception?.first(side) { return own }
                    return edges?.first(side) ?? edges?.first(alternative)
                }
                if let b = border(line("top", "top", inner: "insideH", atEdge: i == 0)) { look["border-top"] = b }
                if let b = border(line("bottom", "bottom", inner: "insideH", atEdge: bottomRow >= rows.count - 1)) { look["border-bottom"] = b }
                if let b = border(line("left", "start", inner: "insideV", atEdge: x.column == 0)) { look["border-left"] = b }
                if let b = border(line("right", "end", inner: "insideV", atEdge: rightColumn >= columns - 1)) { look["border-right"] = b }
                func margin(_ a: String, _ b: String, _ standard: Double) -> Double { let own = cell.nodes["tcMar"]; return (own?.first(a) ?? own?.first(b) ?? margins?.first(a) ?? margins?.first(b))?["w"].flatMap(WordUnits.points) ?? standard }
                let pad = (margin("top", "top", 0), margin("right", "end", 5.4), margin("bottom", "bottom", 0), margin("left", "start", 5.4))
                look["padding"] = [pad.0, pad.1, pad.2, pad.3].map { HTML.pt(max($0, 0)) }.joined(separator: " ")
                if let f = shade(cell.nodes["shd"]) { look["background"] = f }
                switch cell.nodes["vAlign"]?["val"] { case "center": look["vertical-align"] = "middle"; case "bottom": look["vertical-align"] = "bottom"; default: break }
                if cell.on("noWrap") { look["white-space"] = "nowrap" }
                let width = x.column < widths.count ? widths[x.column..<min(x.column + x.span, widths.count)].reduce(0, +) : 0
                var inner = blocks(x.node.elements, Context(style: cp, run: cr, width: max((width > 0 ? width : c.width / Double(columns)) - pad.1 - pad.3, 20), inTable: true, depth: c.depth + 1))
                if let d = cell.nodes["textDirection"]?["val"], d.hasPrefix("btLr") || d.hasPrefix("tbRl") || d == "tb" || d == "rl" {
                    inner = "<div style=\"writing-mode:vertical-rl;\(d.hasPrefix("btLr") ? "transform:rotate(180deg);" : "")margin:auto\">\(inner)</div>"
                }
                out += "<td\(x.span > 1 ? " colspan=\"\(x.span)\"" : "")\(x.rows > 1 ? " rowspan=\"\(x.rows)\"" : "")\(look.attribute)>\(inner)</td>"
            }
            out += "</tr>"
            if headers > 0, headers < rows.count, i == headers - 1 { out += "</thead><tbody>" }
        }
        return out + (headers > 0 && headers < rows.count ? "</tbody>" : "") + "</table>\n"
    }

    // MARK: Drawings

    private func hooks(_ c: Context) -> Drawing.Hooks {
        var h = Drawing.Hooks()
        h.text = { [self] n, w, h, outline in
            guard let content = n.at("txbx", "txbxContent"), c.depth < 20 else { return "" }
            let b = n.first("bodyPr")
            func inset(_ k: String, _ standard: Double) -> Double { b?.double(k).map { $0 / 12700 } ?? standard }
            let l = inset("lIns", 7.2) + outline.inset.0, t = inset("tIns", 3.6) + outline.inset.1, r = inset("rIns", 7.2) + outline.inset.2, bottom = inset("bIns", 3.6) + outline.inset.3
            let anchor = b?["anchor"] == "ctr" ? "center" : b?["anchor"] == "b" ? "flex-end" : "flex-start"
            let color = drawing.color(n.at("style", "fontRef")).map { "color:\($0.css);" } ?? ""
            var run: WordProps?
            if !color.isEmpty, let v = drawing.color(n.at("style", "fontRef")) { var p = WordProps(); p.add(XNode("rPr", [XNode("color", [], [("val", String(v.hex.dropFirst()))])])); run = p }
            let html = blocks(content.elements, Context(run: run, width: max(w - l - r, 20), inTable: true, depth: c.depth + 1))
            return "<div style=\"position:absolute;box-sizing:border-box;left:0;top:0;width:100%;min-height:\(HTML.pt(h));display:flex;flex-direction:column;justify-content:\(anchor);padding:\([t, r, bottom, l].map { HTML.pt($0) }.joined(separator: " "))\"><div>\(html)</div></div>"
        }
        return h
    }

    private func drawing(_ d: XNode, _ c: Context) -> String {
        guard let e = d.first("extent"), let data = d.at("graphic", "graphicData") else { return "" }
        if ["1", "true"].contains(d.first("docPr")?["hidden"]) { return "" }
        let w = min(max((e.double("cx") ?? 0) / 12700, 0.5), 5000), h = min(max((e.double("cy") ?? 0) / 12700, 0.5), 5000)
        let hooks = hooks(c)
        var inner = ""
        if let picture = data.first("pic"), picture.at("spPr", "xfrm")?["rot"] == nil {
            let flip = picture.at("spPr", "xfrm")
            inner = drawing.pictureHTML(picture.first("blipFill"), picture.first("spPr"), w, h)
            if let s = drawing.stroke(picture.at("spPr", "ln"), style: nil) { inner = "<div style=\"outline:\(HTML.pt(s.width)) solid \(s.color.hex)\">\(inner)</div>" }
            if flip?["flipH"] == "1" || flip?["flipV"] == "1" { inner = "<div style=\"transform:scale(\(flip?["flipH"] == "1" ? -1 : 1),\(flip?["flipV"] == "1" ? -1 : 1))\">\(inner)</div>" }
        } else if let g = drawing.graphic(data, w, h, hooks: hooks) { inner = g } else {
            for n in data.elements {
                // The outermost shape says where it is in its own terms. The page already gave it a place.
                let xfrm = (n.first("grpSpPr") ?? n.first("spPr"))?.first("xfrm")
                var s = Drawing.Space()
                if let off = xfrm?.first("off"), let ext = xfrm?.first("ext"), let cx = ext.double("cx"), let cy = ext.double("cy"), n.name != "wpc" {
                    s.sx = cx > 0 ? w / cx : s.sx; s.sy = cy > 0 ? h / cy : s.sy
                    s.dx = -(off.double("x") ?? 0) * s.sx; s.dy = -(off.double("y") ?? 0) * s.sy
                }
                if n.name == "wpc" { inner += n.elements.map { drawing.render($0, s, hooks: hooks) }.joined() } else { inner += drawing.render(n, s, hooks: hooks) }
            }
        }
        if inner.isEmpty { return "" }
        let box = "width:\(HTML.pt(w));height:\(HTML.pt(h));text-indent:0;white-space:normal;text-align:start;max-width:none"
        guard d.name == "anchor" else { return "<div style=\"display:inline-block;position:relative;vertical-align:bottom;\(box)\">\(inner)</div>" }

        // Floating drawings
        let pageWidth = c.width
        func position(_ n: XNode?, _ size: Double, _ room: Double, _ margin: Double, _ total: Double) -> (offset: Double, align: String?) {
            let from = n?["relativeFrom"] ?? "column", isPage = from == "page"
            if let a = n?.first("align")?.string {
                switch a {
                case "center": return (isPage ? total / 2 - margin - size / 2 : (room - size) / 2, a)
                case "right", "outside", "bottom": return (isPage ? total - margin - size : room - size, a)
                default: return (isPage ? -margin : 0, a)
                }
            }
            let v = (n?.first("posOffset")?.string).flatMap(Double.init).map { $0 / 12700 } ?? 0
            return (isPage ? v - margin : v, nil)
        }
        let x = position(d.first("positionH"), w, pageWidth, page.left, page.width), vertical = d.first("positionV"), y = position(vertical, h, page.height - page.top * 2, page.top, page.height)
        let distance = { (k: String) in (d.double(k) ?? 0) / 12700 }
        let behind = ["1", "true"].contains(d["behindDoc"])
        if d.first("wrapTopAndBottom") != nil {
            return "<div style=\"position:relative;\(box);margin:\(HTML.pt(max(distance("distT"), 0))) 0 \(HTML.pt(max(distance("distB"), 0))) \(HTML.pt(min(max(x.offset, 0), max(pageWidth - w, 0))))\">\(inner)</div>"
        }
        if d.first("wrapNone") == nil {
            let toRight = x.align == "right" || x.align == nil && x.offset + w / 2 > pageWidth / 2
            if w > pageWidth * 0.85 { return "<div style=\"position:relative;\(box);margin:6pt 0\">\(inner)</div>" }
            let side = toRight ? "right" : "left", gapL = max(distance("distL"), 6), gapR = max(distance("distR"), 6)
            let shift = toRight ? max(pageWidth - w - x.offset, 0) : max(x.offset, 0), top = vertical?["relativeFrom"] == "paragraph" ? min(max(y.offset, 0), 200) : 0
            return "<div style=\"float:\(side);position:relative;\(box);margin:\(HTML.pt(top)) \(toRight ? HTML.pt(min(shift, 60)) : HTML.pt(gapR)) 4pt \(toRight ? HTML.pt(gapL) : HTML.pt(min(shift, 60)))\">\(inner)</div>"
        }
        let from = vertical?["relativeFrom"] ?? "paragraph"
        // Nothing can stand above the header, because that is where the page starts.
        let top = inMargin ? max(y.offset, 0) : y.offset
        // Anything larger is a background, and the text runs across it.
        if inMargin, h < 150 { hang = max(hang, top + h) }
        if from == "paragraph" || from == "line" || from == "character" {
            return "<div style=\"position:absolute;left:\(HTML.pt(x.offset));top:\(HTML.pt(top));\(behind ? "z-index:-1;" : "z-index:1;")\(box)\">\(inner)</div>"
        }
        // Fixed to the page. That place is only known on the first page, elsewhere it goes where it is mentioned.
        if !sawPageBreak, paragraphs <= 1 { return "<div style=\"position:absolute;left:\(HTML.pt(x.offset));top:\(HTML.pt(top));\(behind ? "z-index:-1;" : "z-index:1;")\(box)\">\(inner)</div>" }
        let decoration = data.findAll("t").isEmpty && data.first("pic") == nil && data.first("chart") == nil
        if behind || decoration { return "<div style=\"position:absolute;left:\(HTML.pt(x.offset));top:0;z-index:-1;\(box)\">\(inner)</div>" }
        return "<div style=\"position:relative;\(box);margin:6pt 0 6pt \(HTML.pt(min(max(x.offset, 0), max(pageWidth - w, 0))))\">\(inner)</div>"
    }

    /// Drawings from Word 2007 and earlier: pictures, text boxes and simple shapes.
    private func vml(_ e: XNode, _ c: Context) -> String {
        var out = ""
        func style(_ n: XNode) -> [String: String] {
            var d: [String: String] = [:]
            for p in (n["style"] ?? "").split(separator: ";") { let kv = p.split(separator: ":", maxSplits: 1); if kv.count == 2 { d[kv[0].trimmingCharacters(in: .whitespaces).lowercased()] = kv[1].trimmingCharacters(in: .whitespaces) } }
            return d
        }
        func length(_ s: String?) -> Double? {
            guard let s else { return nil }
            let number = s.prefix { "0123456789.-".contains($0) }
            guard let v = Double(number), v.isFinite else { return nil }
            return v * (s.hasSuffix("in") ? 72 : s.hasSuffix("cm") ? 72 / 2.54 : s.hasSuffix("mm") ? 72 / 25.4 : s.hasSuffix("px") || s == String(number) ? 0.75 : 1)
        }
        func pair(_ s: String?) -> (Double, Double)? { s.flatMap { let p = $0.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }; return p.count == 2 && p.allSatisfy(\.isFinite) ? (p[0], p[1]) : nil } }
        func paint(_ v: String?) -> String? { v.flatMap { v in let name = String(v.prefix { $0 != " " }); return (RGBA(hex: name) ?? RGBA.named[name].flatMap { RGBA(hex: $0) })?.hex } }
        /// Shapes in a group measure in the group's own units.
        func shape(_ n: XNode, _ group: (x: Double, y: Double, kx: Double, ky: Double)?, _ depth: Int) {
            let s = style(n)
            if s["visibility"] == "hidden" || depth > 20 { return }
            func size(_ k: String, _ scale: Double) -> Double { min(max(group == nil ? length(s[k]) ?? 0 : (Double(s[k] ?? "") ?? 0) * scale, 0), 2000) }
            let w = size("width", group?.kx ?? 1), h = size("height", group?.ky ?? 1)
            if n.name == "group" {
                guard w > 0, h > 0 else { n.elements.forEach { shape($0, nil, depth + 1) }; return }
                let units = pair(n["coordsize"]) ?? (1000, 1000), origin = pair(n["coordorigin"]) ?? (0, 0)
                let place = group.map { "position:absolute;left:\(HTML.pt(((Double(s["left"] ?? "") ?? 0) - $0.x) * $0.kx));top:\(HTML.pt(((Double(s["top"] ?? "") ?? 0) - $0.y) * $0.ky))" } ?? "position:relative;display:inline-block;vertical-align:bottom;text-indent:0"
                out += "<div style=\"\(place);width:\(HTML.pt(w));height:\(HTML.pt(h))\">"
                n.elements.forEach { shape($0, (origin.0, origin.1, w / max(units.0, 1), h / max(units.1, 1)), depth + 1) }
                out += "</div>"
                return
            }
            guard ["shape", "rect", "roundrect", "oval", "line"].contains(n.name) else { return }
            // Words or a large picture behind the text of every page.
            if inMargin, group == nil, s["position"] == "absolute", n.first("textpath") != nil || n.first("imagedata") != nil && h > 200 && s["z-index"]?.hasPrefix("-") == true {
                margins.lostWatermark = true
                return
            }
            if let g = group {
                if n.name == "line", let a = pair(n["from"]), let b = pair(n["to"]) {
                    let x1 = (a.0 - g.x) * g.kx, y1 = (a.1 - g.y) * g.ky, x2 = (b.0 - g.x) * g.kx, y2 = (b.1 - g.y) * g.ky
                    out += "<svg style=\"position:absolute;left:0;top:0;overflow:visible\" width=\"1pt\" height=\"1pt\" viewBox=\"0 0 1 1\"><path d=\"M\(HTML.n(x1)) \(HTML.n(y1))L\(HTML.n(x2)) \(HTML.n(y2))\" stroke=\"\(paint(n["strokecolor"]) ?? "#000000")\" stroke-width=\".75\"/></svg>"
                    return
                }
                out += "<div style=\"position:absolute;left:\(HTML.pt(((Double(s["left"] ?? "") ?? 0) - g.x) * g.kx));top:\(HTML.pt(((Double(s["top"] ?? "") ?? 0) - g.y) * g.ky))\">"
            }
            defer { if group != nil { out += "</div>" } }
            if ["1", "t", "true"].contains(n["o:hr"]) {
                out += "<div style=\"height:\(HTML.pt(max(min(h, 6), 0.75)));background:\(RGBA(hex: n["fillcolor"] ?? "")?.hex ?? "#a0a0a0")\"></div>"
            } else if let image = n.first("imagedata") {
                guard w > 0, h > 0 else { return }
                let path = (image["r:id"] ?? image["r:pict"] ?? image["o:relid"]).flatMap { drawing.picture($0) }
                func crop(_ k: String) -> Double { guard let v = image[k] else { return 0 }; return v.hasSuffix("f") ? (Double(v.dropLast()) ?? 0) / 65536 : Double(v) ?? 0 }
                let rect = XNode("srcRect", [], [("l", crop("cropleft")), ("t", crop("croptop")), ("r", crop("cropright")), ("b", crop("cropbottom"))].map { ($0.0, String($0.1 * 100_000)) })
                let inner = path.map { Drawing.cropped($0, rect, w, h) } ?? Drawing.missing(w, h)
                out += "<div style=\"display:inline-block;vertical-align:bottom;text-indent:0;width:\(HTML.pt(w))\">\(inner)</div>"
            } else if let text = n.at("textbox", "txbxContent"), c.depth < 20 {
                let fill = ["f", "false", "0"].contains(n["filled"]) ? "" : paint(n["fillcolor"]) ?? "#ffffff"
                let line = ["f", "false", "0"].contains(n["stroked"]) ? "" : "border:.75pt solid \(paint(n["strokecolor"]) ?? "#000000");"
                let width = w > 0 ? min(w, c.width) : c.width
                let inner = blocks(text.elements, Context(width: max(width - 14.4, 20), inTable: true, depth: c.depth + 1))
                out += "<div style=\"\(s["position"] == "absolute" && group == nil ? "" : "display:inline-block;")box-sizing:border-box;text-indent:0;padding:3.6pt 7.2pt;\(line)\(fill.isEmpty ? "" : "background:\(fill);")width:\(HTML.pt(width));min-height:\(HTML.pt(min(h, 700)))\"><div class=\"x\">\(inner)</div></div>"
            } else if let t = n.first("textpath")?["string"], !t.isEmpty, s["position"] != "absolute" {
                out += "<span style=\"font-size:\(HTML.pt(max(min(h, 72), 10)))\">\(HTML.escape(t))</span>"
            } else if group != nil, n.name != "shape" || n["path"] != nil, w > 0, h > 0 {
                let line = ["f", "false", "0"].contains(n["stroked"]) ? "" : "border:.75pt solid \(paint(n["strokecolor"]) ?? "#000000");", fill = ["f", "false", "0"].contains(n["filled"]) ? "" : "background:\(paint(n["fillcolor"]) ?? "#ffffff");"
                out += "<div style=\"box-sizing:border-box;\(line)\(fill)\(n.name == "oval" ? "border-radius:50%;" : n.name == "roundrect" ? "border-radius:\(HTML.pt(min(w, h) * 0.2));" : "")width:\(HTML.pt(w));height:\(HTML.pt(h))\"></div>"
            }
        }
        e.elements.forEach { shape($0, nil, 0) }
        return out
    }
}
