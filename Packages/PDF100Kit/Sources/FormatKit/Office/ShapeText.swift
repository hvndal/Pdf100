import Foundation

/// DrawingML text: paragraphs with bullets and levels, taking what they don't say from the lists they inherit.
struct ShapeText {
    let drawing: Drawing
    /// Inherited lists (lstStyle, titleStyle and so on), weakest first.
    var lists: [XNode] = []
    /// Body settings, the shape's own first.
    var bodies: [XNode] = []
    var color: RGBA?
    /// The color comes from a style and not from the theme's plain text color.
    var styled = false
    var font: String?
    var bold = false
    /// Replaces slide number fields.
    var number: String?
    /// Part whose links the text uses.
    var part: String?
    var standardSize = 18.0

    /// Attributes and children of property elements, merged.
    private struct Props {
        var values: [String: String] = [:], nodes: [String: XNode] = [:]
        mutating func add(_ n: XNode?) {
            guard let n else { return }
            for a in n.attributes { values[a.name] = a.value }
            for e in n.elements where e.name != "defRPr" && e.name != "extLst" {
                // Only one fill and one kind of bullet can apply.
                if Drawing.fillNames.contains(e.name) { nodes["fill"] = e } else if ["buNone", "buChar", "buAutoNum", "buBlip"].contains(e.name) { nodes["bullet"] = e }
                else if e.name == "buClrTx" { nodes["buClr"] = nil } else if e.name == "buFontTx" { nodes["buFont"] = nil } else { nodes[e.name] = e }
            }
        }
        func double(_ k: String) -> Double? { values[k].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
        func on(_ k: String) -> Bool { ["1", "true"].contains(values[k]) }
    }
    private func setting(_ k: String) -> String? { bodies.lazy.compactMap { $0[k] }.first }
    private func inset(_ k: String, _ standard: Double) -> Double { setting(k).flatMap(Double.init).map { min(max($0 / 12700, 0), 2000) } ?? standard }

    /// The text of a shape, placed inside it.
    func html(_ body: XNode, height h: Double, width w: Double, inset edge: (Double, Double, Double, Double) = (0, 0, 0, 0)) -> String {
        guard body.findAll("t").contains(where: { !$0.string.isEmpty }) || body.find("fld") != nil || body.find("oMath") != nil else { return "" }
        let fit = bodies.lazy.compactMap { b in b.elements.first { ["normAutofit", "spAutoFit", "noAutofit"].contains($0.name) } }.first
        let scale = fit?.name == "normAutofit" ? (fit?.double("fontScale") ?? 100_000) / 100_000 : 1, tighter = fit?.name == "normAutofit" ? (fit?.double("lnSpcReduction") ?? 0) / 100_000 : 0
        let text = paragraphs(body, scale: min(max(scale, 0.1), 2), tighter: tighter)
        let pad = [inset("tIns", 3.6) + edge.1, inset("rIns", 7.2) + edge.2, inset("bIns", 3.6) + edge.3, inset("lIns", 7.2) + edge.0]
        var css = CSS()
        css["position"] = "absolute"; css["box-sizing"] = "border-box"; css["left"] = "0"; css["top"] = "0"; css["width"] = "100%"; css["height"] = "100%"
        css["display"] = "flex"; css["flex-direction"] = "column"
        // Text taller than its shape sticks out where the anchor says.
        switch setting("anchor") { case "ctr": css["justify-content"] = "center"; case "b": css["justify-content"] = "flex-end"; default: break }
        css["padding"] = pad.map { HTML.pt($0) }.joined(separator: " ")
        var inner = CSS()
        inner["flex"] = "none"
        if setting("wrap") == "none" { inner["white-space"] = "pre"; inner["width"] = "max-content"; inner["min-width"] = "100%"; css["align-items"] = setting("anchorCtr") == "1" || body.all("p").first?.first("pPr")?["algn"] == "ctr" ? "center" : "flex-start" }
        if setting("anchorCtr") == "1", setting("wrap") != "none" { css["align-items"] = "center" }
        if let n = setting("numCol").flatMap(Int.init), n > 1, n < 17 { inner["column-count"] = String(n); inner["column-gap"] = HTML.pt(inset("spcCol", 0)); inner["max-height"] = HTML.pt(max(h - pad[0] - pad[2], 10)); inner["column-fill"] = "auto" }
        let turn = (setting("rot").flatMap(Double.init) ?? 0) / 60000
        switch setting("vert") {
        case "vert", "eaVert", "wordArtVert", "vert270", "mongolianVert":
            // Turned text is laid out in a box with width and height swapped.
            let back = setting("vert") == "vert270"
            css["width"] = HTML.pt(h); css["height"] = HTML.pt(w); css["left"] = HTML.pt((w - h) / 2); css["top"] = HTML.pt((h - w) / 2)
            css["transform"] = "rotate(\(back ? -90 : 90)deg)"
        default: if turn != 0 { css["transform"] = "rotate(\(HTML.n(turn))deg)" }
        }
        return "<div\(css.attribute)><div\(inner.attribute)>\(text)</div></div>"
    }

    func paragraphs(_ body: XNode, scale: Double = 1, tighter: Double = 0) -> String {
        let all = lists + (body.first("lstStyle").map { [$0] } ?? [])
        var out = "", counters: [Int: Int] = [:], isFirst = true
        for p in body.all("p") {
            let own = p.first("pPr"), level = min(max(own?.int("lvl") ?? 0, 0), 8), name = "lvl\(level + 1)pPr"
            var pp = Props(), rp = Props()
            for (i, l) in all.enumerated() { pp.add(l.first("defPPr")); rp.add(l.at("defPPr", "defRPr")); pp.add(l.first(name)); rp.add(l.first(name)?.first("defRPr"))
                // Color and font from the shape's or table's style beat every inherited list.
                if i == lists.count - 1, styled { rp.nodes["fill"] = nil; if font != nil { rp.nodes["latin"] = nil } }
            }
            pp.add(own)
            var inner = "", largest = 0.0
            let ownEnd = p.first("endParaRPr")
            let base = run(rp, scale)
            for r in p.elements {
                switch r.name {
                case "r", "fld", "br":
                    var x = rp
                    x.add(r.first("rPr"))
                    largest = max(largest, size(x, scale))
                    if r.name == "br" { inner += "<br>"; continue }
                    var t = r.first("t")?.string ?? ""
                    if r.name == "fld", r["type"] == "slidenum", let number { t = number }
                    if t.isEmpty { continue }
                    var css = run(x, scale).minus(base), html = HTML.escape(t)
                    let symbol = SymbolFont.isSymbol(x.nodes["latin"]?["typeface"] ?? "")
                    if symbol { html = HTML.escape(SymbolFont.text(t, font: x.nodes["latin"]?["typeface"] ?? "")) }
                    if let b = css["vertical-align"] { css["vertical-align"] = nil; html = "<\(b)>\(html)</\(b)>" }
                    if let link = x.nodes["hlinkClick"], let id = link["r:id"], !id.isEmpty, let target = drawing.package.links(of: part ?? drawing.part)[id]?.target {
                        // Links to other slides keep their look, though a printed page has nowhere to go.
                        let url = HTML.link(target)
                        if css["color"] == nil, let c = drawing.theme.colors["hlink"] { css["color"] = c.hex }
                        css["text-decoration"] = "underline"
                        inner += url.map { "<a href=\"\(HTML.escape($0))\"\(css.attribute)>\(html)</a>" } ?? "<span\(css.attribute)>\(html)</span>"
                    } else { inner += css.isEmpty ? html : "<span\(css.attribute)>\(html)</span>" }
                case "AlternateContent": if let m = r.find("oMath") { inner += MathML.html(m, block: false) }
                case "m", "oMath", "oMathPara": inner += MathML.html(r, block: false)
                default: break
                }
            }
            let empty = inner.isEmpty
            if empty { var x = rp; x.add(ownEnd); largest = size(x, scale) }
            if largest == 0 { largest = size(rp, scale) }

            var css = base
            css["font-size"] = HTML.pt(largest)
            css["margin"] = "0"
            switch pp.values["algn"] { case "ctr": css["text-align"] = "center"; case "r": css["text-align"] = "right"; case "just", "dist", "justLow", "thaiDist": css["text-align"] = "justify"; default: css["text-align"] = "left" }
            if pp.on("rtl") { css["direction"] = "rtl"; if pp.values["algn"] == "r" { css["text-align"] = "left" } else if pp.values["algn"] == nil || pp.values["algn"] == "l" { css["text-align"] = "right" } }
            func spacing(_ n: XNode?) -> Double? { n?.first("spcPts")?.double("val").map { $0 / 100 } ?? n?.first("spcPct").flatMap { ($0["val"] ?? "").hasSuffix("%") ? Double(($0["val"] ?? "").dropLast()).map { $0 / 100 * largest * 1.2 } : $0.double("val").map { $0 / 100_000 * largest * 1.2 } } }
            if let l = pp.nodes["lnSpc"] {
                if let v = l.first("spcPts")?.double("val") { css["line-height"] = HTML.pt(v / 100 * scale) } else if let v = spacing(l) { css["line-height"] = HTML.n(max(v / largest - tighter * 1.2, 0.3)) }
            } else { css["line-height"] = HTML.n(1.2 * (1 - tighter)) }
            if !isFirst, let v = spacing(pp.nodes["spcBef"]), v > 0 { css["margin-top"] = HTML.pt(v * (scale < 1 ? scale : 1)) }
            if let v = spacing(pp.nodes["spcAft"]), v > 0 { css["margin-bottom"] = HTML.pt(v) }
            isFirst = false
            let left = (pp.double("marL") ?? 0) / 12700, indent = (pp.double("indent") ?? 0) / 12700
            if left != 0 { css["padding-left"] = HTML.pt(max(left, 0)) }
            if indent != 0 { css["text-indent"] = HTML.pt(max(indent, -max(left, 0))) }

            // Bullets
            for k in counters.keys where k > level { counters[k] = nil }
            if !empty, let b = pp.nodes["bullet"], b.name != "buNone" {
                var mark = "•", look = CSS()
                let font = pp.nodes["buFont"]?["typeface"] ?? ""
                if b.name == "buChar" { mark = SymbolFont.text(b["char"] ?? "•", font: font); counters[level] = nil } else if b.name == "buAutoNum" {
                    let n = (counters[level] ?? (b.int("startAt") ?? 1) - 1) &+ 1
                    counters[level] = n
                    mark = ShapeText.number(n, b["type"] ?? "arabicPeriod")
                }
                if let c = drawing.color(pp.nodes["buClr"]) { look["color"] = c.css }
                if let s = pp.nodes["buSzPct"]?.double("val") { look["font-size"] = HTML.n(min(max(s / 100_000, 0.25), 4)) + "em" } else if let s = pp.nodes["buSzPts"]?.double("val") { look["font-size"] = HTML.pt(s / 100) }
                if !font.isEmpty, !SymbolFont.isSymbol(font) { look["font-family"] = HTML.font(drawing.theme.font(font)) }
                look["display"] = "inline-block"; look["text-indent"] = "0"; look["white-space"] = "pre"
                if indent < 0 { look["min-width"] = HTML.pt(min(-indent, max(left, 0))) } else { look["padding-right"] = ".4em" }
                inner = "<span\(look.attribute)>\(HTML.escape(mark))</span>" + inner
            } else if !empty { counters[level] = nil }
            out += "<p\(css.attribute)>\(empty ? "<br>" : inner)</p>"
        }
        return out
    }

    private func size(_ p: Props, _ scale: Double) -> Double { min(max((p.double("sz") ?? standardSize * 100) / 100, 1), 4000) * scale }

    private func run(_ p: Props, _ scale: Double) -> CSS {
        var css = CSS()
        let raised = p.double("baseline") ?? 0
        css["font-size"] = HTML.pt(size(p, scale) * (raised != 0 ? 0.65 : 1))
        let name = drawing.theme.font(p.nodes["latin"]?["typeface"] ?? font ?? "+mn-lt")
        if !name.isEmpty, !SymbolFont.isSymbol(name) { css["font-family"] = HTML.font(name) }
        css["font-weight"] = p.values["b"] == nil ? (bold ? "bold" : "normal") : p.on("b") ? "bold" : "normal"
        css["font-style"] = p.on("i") ? "italic" : "normal"
        var lines: [String] = []
        if let u = p.values["u"], u != "none" { lines.append("underline") }
        if let s = p.values["strike"], s != "noStrike" { lines.append("line-through") }
        if !lines.isEmpty { css["text-decoration"] = lines.joined(separator: " ") }
        let paint = p.nodes["fill"].flatMap { drawing.paint($0) }?.solid
        // Outlined letters without a fill would be invisible.
        let line = p.nodes["fill"]?.name == "noFill" ? p.nodes["ln"].flatMap { drawing.stroke($0, style: nil) }?.color : nil
        if let c = paint ?? line ?? color { css["color"] = c.css }
        if let h = p.nodes["highlight"], let c = drawing.color(h) { css["background"] = c.css }
        if let s = p.double("spc"), s != 0 { css["letter-spacing"] = HTML.pt(s / 100) }
        if p.values["cap"] == "all" { css["text-transform"] = "uppercase" } else if p.values["cap"] == "small" { css["font-variant"] = "small-caps" }
        if raised > 0 { css["vertical-align"] = "sup" } else if raised < 0 { css["vertical-align"] = "sub" }
        return css
    }

    static func number(_ n: Int, _ type: String) -> String {
        let body = type.hasPrefix("alphaLc") ? WordNumbering.letters(n) : type.hasPrefix("alphaUc") ? WordNumbering.letters(n).uppercased() : type.hasPrefix("romanLc") ? WordNumbering.roman(n) : type.hasPrefix("romanUc") ? WordNumbering.roman(n).uppercased() : type.hasPrefix("circle") ? WordNumbering.text(n, "decimalEnclosedCircle") : "\(n)"
        return type.hasSuffix("ParenBoth") ? "(\(body))" : type.hasSuffix("ParenR") ? "\(body))" : type.hasSuffix("Period") ? "\(body)." : body
    }
}
