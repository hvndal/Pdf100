import Foundation

/// PowerPoint presentations, one page per slide. Hidden slides, notes and animations are left out.
public enum SlidesReader {
    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        let package = try OfficePackage(data, name: name)
        let part = package.target(of: "", type: "officeDocument") ?? "ppt/presentation.xml"
        guard package.zip.contains(part) else { throw FormatError.damaged(name) }
        let x = try package.xml(part)
        guard x.name == "presentation" else { throw FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) isn't a PowerPoint presentation.") }
        return try Slides(package, part: part, presentation: x).page(name: name)
    }

    static func document(_ slides: [String], width: Double, height: Double, title: String, resources: [String: Data], font: String, notes: [String] = []) -> HTMLBundle {
        let css = "body{font-family:\(HTML.font(font));font-size:18pt;line-height:1.2}\n.s{position:relative;overflow:hidden;box-sizing:border-box;width:\(HTML.pt(width));height:\(HTML.pt(height));break-after:page;page-break-after:always;break-inside:avoid;background:#fff}\n.s:last-child{break-after:auto;page-break-after:auto}\np,h1,h2,h3,h4,h5,h6{margin:0;font-size:inherit;font-weight:inherit;white-space:pre-wrap;overflow-wrap:break-word}\ntable{border-collapse:collapse}\nsup,sub{line-height:0;font-size:inherit}\na{color:inherit}\n"
        let body = slides.map { "<div class=\"s\">\($0)</div>" }.joined(separator: "\n")
        return HTMLBundle(html: HTML.document(title: title, css: css, body: body), resources: resources, title: title, pageSize: (width, height), notes: notes)
    }
}

private final class Slides {
    let package: OfficePackage, part: String, presentation: XNode
    let store = Drawing.Store()
    let tableStyles: XNode?
    var width = 720.0, height = 540.0
    private var parts: [String: XNode] = [:]
    private var themes: [String: Theme] = [:]

    init(_ package: OfficePackage, part: String, presentation: XNode) {
        self.package = package; self.part = part; self.presentation = presentation
        tableStyles = package.optionalXML(package.target(of: part, type: "tableStyles"))
        if let s = presentation.first("sldSz"), let w = s.double("cx"), let h = s.double("cy"), w > 0, h > 0 { width = min(max(w / 12700, 36), 14400); height = min(max(h / 12700, 36), 14400) }
    }
    private func xml(_ path: String?) -> XNode? {
        guard let path else { return nil }
        if let x = parts[path] { return x }
        let x = package.optionalXML(path)
        parts[path] = x
        return x
    }

    func page(name: String) throws -> HTMLBundle {
        let links = package.links(of: part)
        let all = (presentation.first("sldIdLst")?.all("sldId") ?? []).map { $0["r:id"].flatMap { links[$0]?.target } ?? "" }
        guard !all.isEmpty else { throw FormatError(.unsupported, "The presentation has no slides.") }
        let first = presentation.int("firstSlideNum") ?? 1
        let slides = all.enumerated().compactMap { i, path in package.optionalXML(path).map { (number: first + i, path: path, x: $0) } }
        guard !slides.isEmpty else { throw FormatError.damaged(name) }
        let read = Set(slides.map(\.number)), lost = all.indices.map { first + $0 }.filter { !read.contains($0) }
        let told = lost.isEmpty ? [] : [lost.count == 1 ? "Slide \(lost[0]) couldn't be read and is missing." : "\(lost.count) slides couldn't be read and are missing: \(lost.prefix(20).map(String.init).joined(separator: ", "))\(lost.count > 20 ? " and more" : "")."]
        let shown = slides.filter { !["0", "false"].contains($0.x["show"]) }
        var font = ""
        let html = (shown.isEmpty ? slides : shown).map { s -> String in
            let r = slide(s.x, s.path, number: s.number)
            if font.isEmpty { font = r.font }
            return r.html
        }
        let title = package.coreTitle.isEmpty || package.coreTitle == "PowerPoint Presentation" ? (name as NSString).deletingPathExtension : package.coreTitle
        return SlidesReader.document(html, width: width, height: height, title: title, resources: store.files.files, font: font.isEmpty ? "Calibri" : font, notes: told + package.zip.damageNotes(except: Set(all)))
    }

    private func slide(_ x: XNode, _ path: String, number: Int) -> (html: String, font: String) {
        let layoutPath = package.target(of: path, type: "slideLayout"), layout = xml(layoutPath)
        let masterPath = layoutPath.flatMap { package.target(of: $0, type: "slideMaster") }, master = xml(masterPath)
        let themePath = masterPath.flatMap { package.target(of: $0, type: "theme") } ?? ""
        if themes[themePath] == nil { themes[themePath] = Theme(xml(themePath)) }
        let drawing = Drawing(package: package, store: store, theme: themes[themePath] ?? Theme(), part: path)
        var map: [String: String] = [:]
        for m in [master?.first("clrMap"), layout?.at("clrMapOvr", "overrideClrMapping"), x.at("clrMapOvr", "overrideClrMapping")] { for a in m?.attributes ?? [] { map[a.name] = a.value } }
        drawing.colorMap = map
        // Every drawing on the page needs its own names for gradients.
        drawing.idPrefix = "g\(number)-"

        var out = ""
        // The nearest background wins.
        for (node, source) in [(x, path), (layout, layoutPath ?? ""), (master, masterPath ?? "")] {
            guard let bg = node?.at("cSld", "bg") else { continue }
            var paint: Drawing.Paint?
            if let p = bg.first("bgPr") { paint = drawing.paint(p.elements.first { Drawing.fillNames.contains($0.name) }, in: source) } else if let ref = bg.first("bgRef") {
                let c = drawing.color(ref), i = ref.int("idx") ?? 0
                let fill = i >= 1001 ? drawing.theme.backgrounds.dropFirst(i - 1001).first : i > 0 ? drawing.theme.fills.dropFirst(i - 1).first : nil
                paint = fill.flatMap { drawing.paint($0, placeholder: c, in: themePath) } ?? c.map { Drawing.Paint(value: $0.css, solid: $0) }
            }
            if let paint { out += drawing.svg(Geometry.Outline(path: "M0 0H\(HTML.n(width))V\(HTML.n(height))H0Z"), width, height, fill: paint, stroke: nil) }
            break
        }

        let hooks = hooks(drawing, layout: layout, master: master, number: number, path: path)
        func shapes(_ node: XNode?, _ source: String?, all: Bool) {
            guard let tree = node?.at("cSld", "spTree"), let source else { return }
            drawing.part = source
            for n in tree.elements where all || Slides.placeholder(n) == nil { out += drawing.render(n, Drawing.Space(), hooks: hooks) }
        }
        let hides = { (n: XNode?) in ["0", "false"].contains(n?["showMasterSp"]) }
        if !hides(x) {
            if !hides(layout) { shapes(master, masterPath, all: false) }
            shapes(layout, layoutPath, all: false)
        }
        shapes(x, path, all: true)
        return (out, drawing.theme.minorFont)
    }

    static func placeholder(_ n: XNode) -> XNode? { (n.first("nvSpPr") ?? n.first("nvPicPr") ?? n.first("nvGraphicFramePr"))?.at("nvPr", "ph") }

    /// The matching placeholders on the layout and the master.
    private func ancestors(_ n: XNode, _ layout: XNode?, _ master: XNode?) -> [XNode] {
        guard let ph = Slides.placeholder(n) else { return [] }
        let type = ph["type"] ?? "obj", index = ph["idx"]
        func kind(_ t: String) -> String { ["ctrTitle": "title", "subTitle": "body", "obj": "body", "tbl": "body", "chart": "body", "pic": "body", "dgm": "body", "media": "body", "clipArt": "body"][t] ?? t }
        func list(_ x: XNode?) -> [(node: XNode, ph: XNode)] { (x?.at("cSld", "spTree")?.elements ?? []).compactMap { n in Slides.placeholder(n).map { (n, $0) } } }
        let onLayout = list(layout)
        let one = onLayout.first { index != nil && $0.ph["idx"] == index } ?? onLayout.first { ($0.ph["type"] ?? "obj") == type && index == nil } ?? onLayout.first { kind($0.ph["type"] ?? "obj") == kind(type) && kind(type) != "body" }
        let wanted = kind(one?.ph["type"] ?? type)
        let two = list(master).first { kind($0.ph["type"] ?? "obj") == wanted }
        return [one?.node, two?.node].compactMap { $0 }
    }

    private func hooks(_ drawing: Drawing, layout: XNode?, master: XNode?, number: Int, path: String) -> Drawing.Hooks {
        var hooks = Drawing.Hooks()
        hooks.properties = { [self] n in ([n] + ancestors(n, layout, master)).compactMap { $0.first("spPr") } }
        let styles = master?.first("txStyles"), standard = presentation.first("defaultTextStyle")
        hooks.text = { [self] n, w, h, outline in
            guard let body = n.first("txBody") else { return "" }
            let parents = ancestors(n, layout, master)
            var text = ShapeText(drawing: drawing)
            let type = (Slides.placeholder(n) ?? XNode("ph"))["type"]
            if Slides.placeholder(n) != nil {
                let kind = parents.last.flatMap { Slides.placeholder($0)?["type"] } ?? type ?? "body"
                text.lists = [standard, styles?.first(kind == "title" || kind == "ctrTitle" ? "titleStyle" : ["dt", "ftr", "sldNum"].contains(kind) ? "otherStyle" : "bodyStyle")].compactMap { $0 }
            } else { text.lists = [standard ?? styles?.first("otherStyle")].compactMap { $0 } }
            text.lists += parents.reversed().compactMap { $0.at("txBody", "lstStyle") }
            text.bodies = ([n] + parents).compactMap { $0.at("txBody", "bodyPr") }
            let own = drawing.color(n.at("style", "fontRef"))
            text.styled = own != nil
            text.color = own ?? drawing.theme.colors[drawing.colorMap["tx1"] ?? "dk1"]
            if let f = n.at("style", "fontRef")?["idx"] { text.font = f == "major" ? "+mj-lt" : "+mn-lt" }
            text.number = "\(number)"
            return text.html(body, height: h, width: w, inset: outline.inset)
        }
        hooks.frame = { [self] n, b in
            if let t = n.at("graphic", "graphicData", "tbl") { return Drawing.place(b, table(t, drawing, number: number, width: b.w)) }
            // An embedded file shows the picture saved with it.
            if let p = n.at("graphic", "graphicData")?.find("pic") { return Drawing.place(b, drawing.pictureHTML(p.first("blipFill"), p.first("spPr"), b.w, b.h)) }
            return n.at("graphic", "graphicData")?.elements.isEmpty == false ? Drawing.place(b, Drawing.missing(b.w, b.h, "Object that can't be shown")) : ""
        }
        return hooks
    }

    private func table(_ t: XNode, _ drawing: Drawing, number: Int, width: Double) -> String {
        let pr = t.first("tblPr"), id = pr?.first("tableStyleId")?.string ?? ""
        let style = tableStyles?.all("tblStyle").first { $0["styleId"] == id } ?? Slides.builtIn(id)
        func uses(_ k: String) -> Bool { ["1", "true"].contains(pr?[k]) }
        let columns = (t.first("tblGrid")?.all("gridCol") ?? []).map { ($0.double("w") ?? 0) / 12700 }, rows = t.all("tr")
        guard !columns.isEmpty, columns.count <= 200, rows.count <= 2000 else { return "" }
        var out = "<table style=\"table-layout:fixed;width:\(HTML.pt(columns.reduce(0, +)))\"><colgroup>" + columns.map { "<col style=\"width:\(HTML.pt($0))\">" }.joined() + "</colgroup>"
        func border(_ n: XNode?) -> String? {
            guard let n else { return nil }
            let line = n.name.hasPrefix("ln") ? n : n.first("ln") ?? n
            if let ref = n.first("lnRef"), let s = drawing.stroke(nil, style: XNode("style", [ref])) { return "\(HTML.pt(s.width)) solid \(s.color.css)" }
            guard let s = drawing.stroke(line, style: nil) else { return line.first("noFill") != nil ? "none" : nil }
            return "\(HTML.pt(s.width)) \(s.dash.isEmpty ? "solid" : "dashed") \(s.color.css)"
        }
        for (r, row) in rows.enumerated() {
            out += "<tr style=\"height:\(HTML.pt((row.double("h") ?? 0) / 12700))\">"
            for (c, cell) in row.all("tc").enumerated() where c < columns.count {
                if ["1", "true"].contains(cell["hMerge"]) || ["1", "true"].contains(cell["vMerge"]) { continue }
                let spanC = min(max(cell.int("gridSpan") ?? 1, 1), columns.count - c), spanR = min(max(cell.int("rowSpan") ?? 1, 1), rows.count - r)
                let isFirst = uses("firstRow") && r == 0, isLast = uses("lastRow") && r == rows.count - 1, isLeft = uses("firstCol") && c == 0, isRight = uses("lastCol") && c == columns.count - 1
                var names = ["wholeTbl"]
                if uses("bandRow"), !isFirst, !isLast { names.append((r - (uses("firstRow") ? 1 : 0)) % 2 == 0 ? "band1H" : "band2H") }
                if uses("bandCol"), !isLeft, !isRight { names.append((c - (uses("firstCol") ? 1 : 0)) % 2 == 0 ? "band1V" : "band2V") }
                if isRight { names.append("lastCol") }; if isLeft { names.append("firstCol") }; if isLast { names.append("lastRow") }; if isFirst { names.append("firstRow") }
                let layers = names.compactMap { style?.first($0) }
                var css = CSS(), text = ShapeText(drawing: drawing)
                text.color = drawing.theme.colors[drawing.colorMap["tx1"] ?? "dk1"]
                var fill: Drawing.Paint?
                for l in layers {
                    let s = l.first("tcStyle")
                    if let f = s?.first("fill")?.elements.first { fill = drawing.paint(f) } else if let ref = s?.first("fillRef") { fill = drawing.fillPaint(nil, style: XNode("style", [ref])) }
                    for (side, k, atEdge) in [("top", "top", r == 0), ("bottom", "bottom", r + spanR == rows.count), ("left", "left", c == 0), ("right", "right", c + spanC == columns.count)] {
                        let b = s?.first("tcBdr"), outer = atEdge || !l.name.hasPrefix("wholeTbl")
                        if let v = border(outer ? b?.first(k) : b?.first(side == "top" || side == "bottom" ? "insideH" : "insideV")) { css["border-" + side] = v }
                    }
                    let tx = l.first("tcTxStyle")
                    if ["on", "1"].contains(tx?["b"]) { text.bold = true } else if tx?["b"] == "off" { text.bold = false }
                    if let v = drawing.color(tx) { text.color = v; text.styled = true }
                }
                let own = cell.first("tcPr")
                if let f = own?.elements.first(where: { Drawing.fillNames.contains($0.name) }) { fill = drawing.paint(f) }
                if let f = fill { if let image = f.image { css["background"] = "url('\(HTML.path(image))') center/100% 100%" } else if let s = f.solid { css["background"] = s.css } }
                for (side, k) in [("left", "lnL"), ("right", "lnR"), ("top", "lnT"), ("bottom", "lnB")] { if let v = border(own?.first(k)) { css["border-" + side] = v } }
                func margin(_ k: String, _ standard: Double) -> String { HTML.pt(own?.double(k).map { $0 / 12700 } ?? standard) }
                css["padding"] = [margin("marT", 3.6), margin("marR", 7.2), margin("marB", 3.6), margin("marL", 7.2)].joined(separator: " ")
                css["vertical-align"] = own?["anchor"] == "ctr" ? "middle" : own?["anchor"] == "b" ? "bottom" : "top"
                text.lists = [presentation.first("defaultTextStyle")].compactMap { $0 }
                text.number = "\(number)"
                var inner = cell.first("txBody").map { text.paragraphs($0) } ?? ""
                if let v = own?["vert"], v != "horz" { inner = "<div style=\"writing-mode:vertical-rl;\(v == "vert270" ? "transform:rotate(180deg);" : "")margin:auto\">\(inner)</div>" }
                out += "<td\(spanC > 1 ? " colspan=\"\(spanC)\"" : "")\(spanR > 1 ? " rowspan=\"\(spanR)\"" : "")\(css.attribute)>\(inner)</td>"
            }
            out += "</tr>"
        }
        return out + "</table>"
    }

    /// The looks PowerPoint knows without writing them to the file. All others are in tableStyles.xml.
    private static func builtIn(_ id: String) -> XNode? {
        let accents = ["{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}": "accent1", "{21E4AEA4-8DFA-4A89-87EB-49C32662AFE0}": "accent2", "{F5AB1C69-6EDB-4FF4-983F-18BD219EF322}": "accent3", "{00A15C55-8517-42AA-B614-E9B94910E393}": "accent4", "{7DF18680-E054-41AD-8BC1-D1AEF772440D}": "accent5", "{93296810-A885-4BE3-A3E7-6D5BEEA58F35}": "accent6", "{073A0DAA-6AF3-43AB-8588-CEC1D06C72B9}": "dk1"]
        func color(_ v: String, tint: String? = nil) -> XNode { XNode("schemeClr", tint.map { [XNode("tint", [], [("val", $0)])] } ?? [], [("val", v)]) }
        func line(_ side: String, _ c: String, _ w: String) -> XNode { XNode(side, [XNode("ln", [XNode("solidFill", [color(c)])], [("w", w)])]) }
        if id == "{5940675A-B579-460E-94D1-54222C63F5DA}" {
            return XNode("tblStyle", [XNode("wholeTbl", [XNode("tcStyle", [XNode("tcBdr", ["left", "right", "top", "bottom", "insideH", "insideV"].map { line($0, "tx1", "12700") })])])])
        }
        guard let a = accents[id] else { return nil }
        func part(_ name: String, fill: XNode, text: String? = nil, borders: [XNode] = []) -> XNode {
            XNode(name, [XNode("tcTxStyle", text.map { [color($0)] } ?? [], text != nil ? [("b", "on")] : []), XNode("tcStyle", [XNode("tcBdr", borders), XNode("fill", [XNode("solidFill", [fill])])])])
        }
        return XNode("tblStyle", [
            part("wholeTbl", fill: color(a, tint: "20000"), borders: ["left", "right", "top", "bottom", "insideH", "insideV"].map { line($0, "lt1", "12700") }),
            part("band1H", fill: color(a, tint: "40000")), part("band1V", fill: color(a, tint: "40000")),
            part("lastCol", fill: color(a), text: "lt1"), part("firstCol", fill: color(a), text: "lt1"),
            part("lastRow", fill: color(a), text: "lt1", borders: [line("top", "lt1", "38100")]), part("firstRow", fill: color(a), text: "lt1", borders: [line("bottom", "lt1", "38100")]),
        ])
    }
}
