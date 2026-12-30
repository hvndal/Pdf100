import Foundation

/// Draws DrawingML shapes, pictures and groups as absolutely positioned HTML. Used by slides, and by drawings in documents and sheets.
final class Drawing {
    /// Files shared by everything drawn for one document.
    final class Store { var files = Resources() }
    /// What differs between documents, sheets and slides.
    struct Hooks {
        /// The text inside a shape of the given size.
        var text: (XNode, Double, Double, Geometry.Outline) -> String = { _, _, _, _ in "" }
        /// Property lists to look through, the shape's own first. Slides add those of the placeholder.
        var properties: (XNode) -> [XNode] = { n in n.first("spPr").map { [$0] } ?? [] }
        /// A table or anything else in a frame.
        var frame: (XNode, Box) -> String = { _, _ in "" }
    }
    struct Box { var x, y, w, h: Double; var rotation = 0.0; var flipH = false, flipV = false }
    /// Maps the coordinates inside a group to points on the page.
    struct Space {
        var sx = 1 / 12700.0, sy = 1 / 12700.0, dx = 0.0, dy = 0.0
    }
    let package: OfficePackage
    let store: Store
    var theme: Theme
    var colorMap: [String: String] = [:]
    /// Finds cell values for charts that come without them.
    var cells: ((String) -> [(number: Double?, text: String)])?
    /// The part whose relationship ids are being read.
    var part: String
    private var ids = 0
    var idPrefix = "g"

    init(package: OfficePackage, store: Store, theme: Theme, part: String) { self.package = package; self.store = store; self.theme = theme; self.part = part }

    /// Path of the picture behind a relationship id.
    func picture(_ id: String) -> String? { picture(id, in: part) }
    func picture(_ id: String, in part: String) -> String? {
        guard let link = package.links(of: part)[id], !link.external else { return nil }
        return store.files.add(link.target) { package.zip.optional(link.target) }
    }

    func color(_ n: XNode?, placeholder: RGBA? = nil) -> RGBA? { theme.color(in: n, map: colorMap, placeholder: placeholder) }

    static func box(_ xfrm: XNode?, _ s: Space) -> Box? {
        guard let xfrm, let off = xfrm.first("off"), let ext = xfrm.first("ext") else { return nil }
        let x = off.double("x") ?? 0, y = off.double("y") ?? 0, w = ext.double("cx") ?? 0, h = ext.double("cy") ?? 0
        return Box(x: s.dx + x * s.sx, y: s.dy + y * s.sy, w: abs(w * s.sx), h: abs(h * s.sy), rotation: (xfrm.double("rot") ?? 0) / 60000, flipH: ["1", "true"].contains(xfrm["flipH"]), flipV: ["1", "true"].contains(xfrm["flipV"]))
    }
    static func inner(_ xfrm: XNode?, _ s: Space) -> Space {
        guard let xfrm, let b = box(xfrm, s), let off = xfrm.first("chOff"), let ext = xfrm.first("chExt"), let cw = ext.double("cx"), let ch = ext.double("cy"), cw > 0, ch > 0 else { return s }
        let sx = b.w / cw, sy = b.h / ch
        return Space(sx: sx, sy: sy, dx: b.x - (off.double("x") ?? 0) * sx, dy: b.y - (off.double("y") ?? 0) * sy)
    }

    // MARK: Fill and line

    struct Paint { var value: String; var defs = ""; var image: String?; var tile: (w: Double, h: Double, x: Double, y: Double)?; var opacity = 1.0; var solid: RGBA? }

    static let fillNames: Set<String> = ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "grpFill"]

    /// The paint for a fill element. Nil means nothing is painted.
    func paint(_ fill: XNode?, placeholder: RGBA? = nil, in source: String? = nil) -> Paint? {
        guard let fill else { return nil }
        switch fill.name {
        case "solidFill":
            guard let c = color(fill, placeholder: placeholder) else { return nil }
            return Paint(value: c.css, solid: c)
        case "gradFill":
            let stops = (fill.first("gsLst")?.all("gs") ?? []).compactMap { g in color(g, placeholder: placeholder).map { ((g.double("pos") ?? 0) / 1000, $0) } }.sorted { $0.0 < $1.0 }
            guard let first = stops.first else { return nil }
            if stops.count == 1 { return Paint(value: first.1.css, solid: first.1) }
            ids += 1
            let id = "\(idPrefix)\(ids)"
            let body = stops.map { "<stop offset=\"\(HTML.n($0.0))%\" stop-color=\"\($0.1.hex)\"\($0.1.a < 1 ? " stop-opacity=\"\(HTML.n($0.1.a))\"" : "")/>" }.joined()
            if let path = fill.first("path") {
                let to = path.first("fillToRect"), k = { (n: String) in (to?.double(n) ?? 50_000) / 100_000 }, center = (x: (k("l") + 1 - k("r")) / 2, y: (k("t") + 1 - k("b")) / 2)
                return Paint(value: "url(#\(id))", defs: "<radialGradient id=\"\(id)\" cx=\"\(HTML.n(center.x * 100))%\" cy=\"\(HTML.n(center.y * 100))%\" r=\"71%\">\(body)</radialGradient>", solid: first.1)
            }
            let angle = (fill.first("lin")?.double("ang") ?? 5_400_000) / 60000 * .pi / 180
            let reach = (abs(cos(angle)) + abs(sin(angle))) / 2, x = cos(angle) * reach * 100, y = sin(angle) * reach * 100
            return Paint(value: "url(#\(id))", defs: "<linearGradient id=\"\(id)\" x1=\"\(HTML.n(50 - x))%\" y1=\"\(HTML.n(50 - y))%\" x2=\"\(HTML.n(50 + x))%\" y2=\"\(HTML.n(50 + y))%\">\(body)</linearGradient>", solid: first.1)
        case "blipFill":
            guard let id = fill.first("blip")?["r:embed"], let path = picture(id, in: source ?? part) else { return nil }
            let alpha = fill.first("blip")?.first("alphaModFix")?.double("amt").map { $0 / 100_000 } ?? 1
            var paint = Paint(value: "none", image: path, opacity: alpha)
            if let t = fill.first("tile"), let size = store.files.files[path].flatMap({ Picture.size($0) }), size.width > 0, size.height > 0 {
                func scale(_ k: String) -> Double { min(max((t.double(k) ?? 100_000) / 100_000, 0.01), 100) }
                // Very small tiles would mean thousands of copies.
                paint.tile = (max(Double(size.width) * 0.75 * scale("sx"), 4), max(Double(size.height) * 0.75 * scale("sy"), 4), (t.double("tx") ?? 0) / 12700, (t.double("ty") ?? 0) / 12700)
            }
            return paint
        case "pattFill":
            // A fine pattern reads as the mix of its two colors.
            let f = color(fill.first("fgClr"), placeholder: placeholder) ?? RGBA(r: 0, g: 0, b: 0), b = color(fill.first("bgClr"), placeholder: placeholder) ?? RGBA(r: 1, g: 1, b: 1)
            let share = Double((fill["prst"] ?? "").drop { !$0.isNumber }) ?? 40
            let k = (fill["prst"] ?? "").hasPrefix("pct") ? share / 100 : 0.4
            let mix = RGBA(r: b.r + (f.r - b.r) * k, g: b.g + (f.g - b.g) * k, b: b.b + (f.b - b.b) * k)
            return Paint(value: mix.css, solid: mix)
        default: return nil
        }
    }
    /// A gradient from plain numbers, for formats that don't write DrawingML.
    func gradient(_ stops: [(at: Double, color: RGBA)], angle: Double, radial: Bool, center: (x: Double, y: Double) = (0.5, 0.5)) -> Paint? {
        guard let first = stops.first else { return nil }
        ids += 1
        let id = "\(idPrefix)\(ids)", a = angle * .pi / 180, reach = (abs(cos(a)) + abs(sin(a))) / 2, x = cos(a) * reach * 100, y = sin(a) * reach * 100
        let body = stops.map { "<stop offset=\"\(HTML.n($0.at * 100))%\" stop-color=\"\($0.color.hex)\"\($0.color.a < 1 ? " stop-opacity=\"\(HTML.n($0.color.a))\"" : "")/>" }.joined()
        return Paint(value: "url(#\(id))", defs: radial ? "<radialGradient id=\"\(id)\" cx=\"\(HTML.n(center.x * 100))%\" cy=\"\(HTML.n(center.y * 100))%\" r=\"71%\">\(body)</radialGradient>" : "<linearGradient id=\"\(id)\" x1=\"\(HTML.n(50 - x))%\" y1=\"\(HTML.n(50 - y))%\" x2=\"\(HTML.n(50 + x))%\" y2=\"\(HTML.n(50 + y))%\">\(body)</linearGradient>", solid: first.color)
    }
    /// Fine lines, one, two or three ways, over an optional solid color.
    func hatch(_ color: RGBA, over solid: RGBA?, distance: Double, angle: Double, ways: Int) -> Paint {
        ids += 1
        let id = "\(idPrefix)\(ids)", d = min(max(distance, 1), 100), n = HTML.n(d)
        let lines = "M0 0H\(n)" + (ways > 1 ? "M0 0V\(n)" : "") + (ways > 2 ? "M0 0L\(n) \(n)" : "")
        return Paint(value: "url(#\(id))", defs: "<pattern id=\"\(id)\" width=\"\(n)\" height=\"\(n)\" patternUnits=\"userSpaceOnUse\" patternTransform=\"rotate(\(HTML.n(-angle)))\">\(solid.map { "<rect width=\"\(n)\" height=\"\(n)\" fill=\"\($0.css)\"/>" } ?? "")<path d=\"\(lines)\" stroke=\"\(color.css)\" stroke-width=\"0.75\"/></pattern>", solid: solid ?? color.tinted(0.6))
    }
    func fillPaint(_ spPr: XNode?, style: XNode?, group: XNode? = nil) -> Paint? {
        if let f = spPr?.elements.first(where: { Drawing.fillNames.contains($0.name) }) {
            return f.name == "grpFill" ? paint(group?.elements.first { Drawing.fillNames.contains($0.name) }) : paint(f)
        }
        guard let ref = style?.first("fillRef"), let i = ref.int("idx"), i > 0 else { return nil }
        let c = color(ref)
        let node = i >= 1001 ? theme.backgrounds.dropFirst(i - 1001).first : theme.fills.dropFirst(i - 1).first
        return node.map { paint($0, placeholder: c) } ?? c.map { Paint(value: $0.css, solid: $0) }
    }

    struct Stroke { var color: RGBA; var gradient: Paint? = nil; var width: Double; var dash: String; var head = false, tail = false }
    func stroke(_ ln: XNode?, style: XNode?) -> Stroke? {
        var base: XNode?, reference: RGBA?
        if let ref = style?.first("lnRef"), let i = ref.int("idx"), i > 0 { base = theme.lines.dropFirst(i - 1).first; reference = color(ref) }
        func fill(_ n: XNode?) -> XNode? { n?.elements.first { Drawing.fillNames.contains($0.name) } }
        guard ln != nil || base != nil else { return nil }
        let f = fill(ln) ?? fill(base)
        guard let f, f.name != "noFill" else {
            // A line with a reference but no paint of its own takes the reference color.
            guard f == nil, let reference else { return nil }
            return Stroke(color: reference, width: (ln?.double("w") ?? 9525) / 12700, dash: "")
        }
        guard let painted = paint(f, placeholder: reference), let c = painted.solid else { return nil }
        let width = max((ln?.double("w") ?? base?.double("w") ?? 9525) / 12700, 0.25)
        let dash: String = switch (ln?.first("prstDash") ?? base?.first("prstDash"))?["val"] ?? "solid" {
        case "dash", "sysDash": "\(HTML.n(width * 4)) \(HTML.n(width * 3))"
        case "dot", "sysDot": "\(HTML.n(width)) \(HTML.n(width * 1.5))"
        case "lgDash": "\(HTML.n(width * 8)) \(HTML.n(width * 3))"
        case "dashDot", "sysDashDot", "lgDashDot": "\(HTML.n(width * 4)) \(HTML.n(width * 3)) \(HTML.n(width)) \(HTML.n(width * 3))"
        case "lgDashDotDot", "sysDashDotDot": "\(HTML.n(width * 8)) \(HTML.n(width * 3)) \(HTML.n(width)) \(HTML.n(width * 3)) \(HTML.n(width)) \(HTML.n(width * 3))"
        default: ""
        }
        func arrow(_ name: String) -> Bool { (ln?.first(name)?["type"]).map { $0 != "none" } ?? false }
        return Stroke(color: c, gradient: painted.defs.isEmpty ? nil : painted, width: width, dash: dash, head: arrow("headEnd"), tail: arrow("tailEnd"))
    }

    // MARK: Shapes

    /// The shape's outline with its fill and line. Empty when nothing is visible.
    func svg(_ outline: Geometry.Outline, _ w: Double, _ h: Double, fill: Paint?, stroke: Stroke?) -> String {
        guard fill != nil || stroke != nil, !outline.path.isEmpty else { return "" }
        var defs = fill?.defs ?? "", body = ""
        let path = outline.path
        if let image = fill?.image, !outline.open {
            ids += 1
            let id = "\(idPrefix)\(ids)"
            defs += "<clipPath id=\"\(id)\"><path d=\"\(path)\" clip-rule=\"evenodd\"/></clipPath>"
            if let t = fill?.tile {
                let pattern = id + "p"
                defs += "<pattern id=\"\(pattern)\" patternUnits=\"userSpaceOnUse\" x=\"\(HTML.n(t.x))\" y=\"\(HTML.n(t.y))\" width=\"\(HTML.n(t.w))\" height=\"\(HTML.n(t.h))\"><image href=\"\(HTML.path(image))\" width=\"\(HTML.n(t.w))\" height=\"\(HTML.n(t.h))\" preserveAspectRatio=\"none\"/></pattern>"
                body += "<path d=\"\(path)\" fill-rule=\"evenodd\" fill=\"url(#\(pattern))\"\((fill?.opacity ?? 1) < 1 ? " opacity=\"\(HTML.n(fill?.opacity ?? 1))\"" : "")/>"
            } else { body += "<image href=\"\(HTML.path(image))\" width=\"\(HTML.n(w))\" height=\"\(HTML.n(h))\" preserveAspectRatio=\"none\" clip-path=\"url(#\(id))\"\((fill?.opacity ?? 1) < 1 ? " opacity=\"\(HTML.n(fill?.opacity ?? 1))\"" : "")/>" }
        }
        var line = ""
        if let s = stroke {
            defs += s.gradient?.defs ?? ""
            line = " stroke=\"\(s.gradient?.value ?? s.color.hex)\" stroke-width=\"\(HTML.n(s.width))\"" + (s.color.a < 1 ? " stroke-opacity=\"\(HTML.n(s.color.a))\"" : "") + (s.dash.isEmpty ? "" : " stroke-dasharray=\"\(s.dash)\"")
            if s.head || s.tail {
                ids += 1
                let id = "\(idPrefix)\(ids)"
                defs += "<marker id=\"\(id)\" viewBox=\"0 0 10 10\" refX=\"8\" refY=\"5\" markerWidth=\"\(s.width < 1.5 ? 7 : 4)\" markerHeight=\"\(s.width < 1.5 ? 7 : 4)\" orient=\"auto-start-reverse\"><path d=\"M0 0L10 5L0 10Z\" fill=\"\(s.color.hex)\"/></marker>"
                if s.head { line += " marker-start=\"url(#\(id))\"" }
                if s.tail { line += " marker-end=\"url(#\(id))\"" }
            }
        }
        body += "<path d=\"\(path)\" fill=\"\(outline.open || fill?.image != nil ? "none" : fill?.value ?? "none")\" fill-rule=\"evenodd\"\(line)/>"
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(HTML.n(max(w, 1))) \(HTML.n(max(h, 1)))\" width=\"\(HTML.pt(max(w, 1)))\" height=\"\(HTML.pt(max(h, 1)))\" style=\"position:absolute;left:0;top:0;overflow:visible;max-width:none\">\(defs.isEmpty ? "" : "<defs>\(defs)</defs>")\(body)</svg>"
    }

    /// Wraps content in a positioned box. Text keeps reading the right way when a shape is mirrored.
    static func place(_ b: Box, _ content: String, text: String = "") -> String {
        guard !content.isEmpty || !text.isEmpty else { return "" }
        var css = CSS()
        css["position"] = "absolute"; css["left"] = HTML.pt(b.x); css["top"] = HTML.pt(b.y); css["width"] = HTML.pt(b.w); css["height"] = HTML.pt(b.h)
        if b.rotation != 0 { css["transform"] = "rotate(\(HTML.n(b.rotation))deg)" }
        let flipped = b.flipH || b.flipV ? "<div style=\"position:absolute;left:0;top:0;width:100%;height:100%;transform:scale(\(b.flipH ? -1 : 1),\(b.flipV ? -1 : 1))\">\(content)</div>" : content
        return "<div\(css.attribute)>\(flipped)\(text)</div>"
    }

    /// Draws a shape, picture, group or frame and everything in it.
    /// `place` is used for shapes that don't say where they are.
    func render(_ n: XNode, _ s: Space, group: XNode? = nil, place: Box? = nil, hooks: Hooks) -> String {
        switch n.name {
        case "sp", "wsp", "cxnSp", "pic":
            if ["1", "true"].contains(n.elements.first?.first("cNvPr")?["hidden"]) { return "" }
            let lists = hooks.properties(n)
            guard let b = Drawing.box(lists.lazy.compactMap { $0.first("xfrm") }.first, s) ?? place else { return "" }
            // A shape's own style beats what it would inherit from a placeholder.
            let own = (n.first("style") == nil ? lists[...] : lists.prefix(1)).first { $0.elements.contains { Drawing.fillNames.contains($0.name) } }, line = (n.first("style") == nil ? lists[...] : lists.prefix(1)).lazy.compactMap { $0.first("ln") }.first
            let geometry = lists.first { $0.first("prstGeom") != nil || $0.first("custGeom") != nil }
            let outline = Geometry.outline(geometry, b.w, b.h)
            let stroke = stroke(line, style: n.first("style"))
            if n.name == "pic" {
                let picture = pictureHTML(n.first("blipFill"), geometry, b.w, b.h)
                return Drawing.place(b, picture + svg(outline, b.w, b.h, fill: nil, stroke: stroke))
            }
            let fill = n.name == "cxnSp" ? nil : fillPaint(own, style: n.first("style"), group: group)
            return Drawing.place(b, svg(outline, b.w, b.h, fill: fill, stroke: stroke), text: hooks.text(n, b.w, b.h, outline))
        case "grpSp", "wgp", "wpc":
            let p = n.first("grpSpPr"), xfrm = p?.first("xfrm")
            let b = Drawing.box(xfrm, s)
            let fill = p?.elements.contains { Drawing.fillNames.contains($0.name) && $0.name != "grpFill" } == true ? p : group
            guard let b, b.rotation != 0 || b.flipH || b.flipV else {
                return n.elements.map { render($0, Drawing.inner(xfrm, s), group: fill, hooks: hooks) }.joined()
            }
            var local = Drawing.inner(xfrm, s)
            local.dx -= b.x; local.dy -= b.y
            return Drawing.place(b, n.elements.map { render($0, local, group: fill, hooks: hooks) }.joined())
        case "graphicFrame":
            guard let b = Drawing.box(n.first("xfrm"), s) else { return "" }
            if let data = n.at("graphic", "graphicData"), let html = graphic(data, b.w, b.h, hooks: hooks) { return Drawing.place(b, html) }
            return hooks.frame(n, b)
        case "AlternateContent":
            // The second version is a simpler stand-in for programs that don't know the first.
            for option in n.all("Choice").filter({ $0["Requires"]?.hasPrefix("cx") != true }) + n.all("Fallback") {
                let html = option.elements.map { render($0, s, group: group, hooks: hooks) }.joined()
                if !html.isEmpty { return html }
            }
            return ""
        case "lockedCanvas": return n.elements.map { render($0, s, group: group, hooks: hooks) }.joined()
        default: return ""
        }
    }

    /// Charts and diagrams. Nil for other kinds of content.
    func graphic(_ data: XNode, _ w: Double, _ h: Double, hooks: Hooks) -> String? {
        let kind = data["uri"] ?? ""
        if kind.hasSuffix("/chart") {
            guard let id = data.first("chart")?["r:id"], let target = package.links(of: part)[id]?.target, let x = package.optionalXML(target) else { return Drawing.missing(w, h, "Chart that can't be shown") }
            return Chart.svg(x, w, h, drawing: self) ?? Drawing.missing(w, h, "Chart of a kind that can't be shown")
        }
        if kind.hasSuffix("/chartex") { return Drawing.missing(w, h, "Chart of a kind that can't be shown") }
        if kind.hasSuffix("/diagram") {
            // Office saves the finished drawing of a diagram next to its description.
            let drawings = package.links(of: part).values.filter { $0.type == "diagramDrawing" }.map(\.target).sorted()
            let mine = data.first("relIds")?["r:dm"].flatMap { package.links(of: part)[$0]?.target }
            let number = { (s: String) in s.split(separator: "/").last.map { $0.filter(\.isNumber) } ?? "" }
            guard let target = drawings.first(where: { number($0) == number(mine ?? "") }) ?? (drawings.count == 1 ? drawings.first : nil), let x = package.optionalXML(target), let tree = x.first("spTree") else {
                return Drawing.missing(w, h, "Diagram that can't be shown")
            }
            let outer = part
            part = target
            defer { part = outer }
            return tree.elements.map { render($0, Space(), hooks: Hooks(text: hooks.text)) }.joined()
        }
        return nil
    }

    /// A picture filling its box, cropped the way the file says and clipped to the shape's outline.
    func pictureHTML(_ blipFill: XNode?, _ spPr: XNode?, _ w: Double, _ h: Double) -> String {
        guard let blip = blipFill?.first("blip") else { return "" }
        guard let id = blip["r:embed"] ?? blip["r:link"], let path = picture(id) else { return Drawing.missing(w, h) }
        return Drawing.cropped(path, blipFill?.first("srcRect"), w, h, radius: radius(spPr, w, h))
    }
    private func radius(_ spPr: XNode?, _ w: Double, _ h: Double) -> String {
        switch spPr?.first("prstGeom")?["prst"] {
        case "ellipse": return "50%"
        case "roundRect":
            let adjust = spPr?.first("prstGeom")?.first("avLst")?.first("gd")?["fmla"].flatMap { Double($0.dropFirst(4)) } ?? 16667
            return HTML.pt(min(w, h) * min(adjust, 50000) / 100_000)
        default: return ""
        }
    }
    static func cropped(_ path: String, _ crop: XNode?, _ w: Double, _ h: Double, radius: String = "") -> String {
        func side(_ k: String) -> Double { min(max((crop?.double(k) ?? 0) / 100_000, -1), 0.95) }
        let l = side("l"), t = side("t"), r = side("r"), b = side("b")
        let fw = max(1 - l - r, 0.05), fh = max(1 - t - b, 0.05)
        let iw = w / fw, ih = h / fh
        if l == 0, t == 0, r == 0, b == 0 {
            return "<img src=\"\(HTML.path(path))\" alt=\"\" style=\"display:block;\(radius.isEmpty ? "" : "border-radius:\(radius);")width:\(HTML.pt(w));height:auto;aspect-ratio:\(HTML.n(max(w, 0.01)))/\(HTML.n(max(h, 0.01)))\">"
        }
        // A drawing instead of a wide picture in a clipped box: page styles may limit how wide pictures get.
        let round = radius.isEmpty ? "" : "clip-path:inset(0 round \(radius));"
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(HTML.n(w)) \(HTML.n(h))\" style=\"display:block;\(round)width:\(HTML.pt(w));height:auto\"><image href=\"\(HTML.path(path))\" x=\"\(HTML.n(-l * iw))\" y=\"\(HTML.n(-t * ih))\" width=\"\(HTML.n(iw))\" height=\"\(HTML.n(ih))\" preserveAspectRatio=\"none\"/></svg>"
    }
    /// Says that something is there instead of hiding it.
    static func missing(_ w: Double, _ h: Double, _ what: String = "Picture in a format that can't be shown") -> String {
        "<div style=\"box-sizing:border-box;width:\(HTML.pt(w));height:\(HTML.pt(h));border:1px dashed #999;color:#777;font:9px/1.3 sans-serif;padding:4px;overflow:hidden\">\(what)</div>"
    }
}
