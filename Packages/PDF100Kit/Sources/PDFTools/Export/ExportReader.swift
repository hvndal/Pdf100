import FormatKit
import Foundation
import QPDFKit

/// A content stream that was read: the page itself, or a form placed on it.
final class ExportStream {
    /// Nil for the page's own content.
    let form: PDFObject?
    let data: Data
    let ops: [ExportOp]
    /// The instruction that placed this form.
    let parent: LayoutSource?
    init(form: PDFObject?, data: Data, ops: [ExportOp], parent: LayoutSource?) { self.form = form; self.data = data; self.ops = ops; self.parent = parent }
}

/// A picture on a page.
struct ExportPicture {
    var id: String
    /// The image object, or nil for one written straight into the content.
    var object: PDFObject?
    /// Places the unit square on the upright page, measured from the bottom left.
    var matrix: PDFMatrix
    var source: LayoutSource
    var isMask: Bool
    /// "#RRGGBB" for stencils.
    var color: String?
    var inline: ExportOp?
}

/// What one page holds.
struct ExportPage {
    var layout: LayoutPage
    /// Element 0 is the page's own content.
    var streams: [ExportStream]
    var pictures: [ExportPicture]
    /// Parts of the page best kept as a picture: drawings, and pictures cut into strips.
    var regions: [LayoutImage]
    /// Drawings made of shapes, and how many of them are not among `regions`.
    var drawings = 0, missingDrawings = 0
    var glyphs = 0
    /// Letters the file gives no meaning for.
    var unknown = 0
    /// How the text of each instruction is drawn, for changing it later. 0 is plain filled text, 3 is invisible.
    var modes: [LayoutSource: Int] = [:]
    /// Object numbers of the forms that were placed, once for each time.
    var forms: [Int] = []
    /// Fonts, with whether they draw something visible.
    var fonts: [(font: ExportFont, visible: Bool)] = []
}

final class ExportReader {
    struct Options {
        /// Look for drawings and leave their labels to the picture.
        var figures = false
        /// Keep the parsed instructions, for changing them later.
        var keepStreams = false
        /// Skip text that is drawn invisibly, which scanned pages have.
        var skipInvisible = false
        init(figures: Bool = false, keepStreams: Bool = false, skipInvisible: Bool = false) { self.figures = figures; self.keepStreams = keepStreams; self.skipInvisible = skipInvisible }
    }
    let document: QPDFDocument
    let options: Options
    private var fonts: [String: ExportFont] = [:]
    private var hiddenGroups: Set<Int> = []
    private var colors: [String: (String?) ] = [:]

    init(_ document: QPDFDocument, options: Options = Options()) {
        self.document = document
        self.options = options
        let config = document.root["/OCProperties"]?["/D"]
        for g in config?["/OFF"]?.array ?? [] { hiddenGroups.insert(g.objectID) }
        if config?["/BaseState"]?.name == "/OFF" {
            for g in document.root["/OCProperties"]?["/OCGs"]?.array ?? [] { hiddenGroups.insert(g.objectID) }
            for g in config?["/ON"]?.array ?? [] { hiddenGroups.remove(g.objectID) }
        }
    }

    // MARK: State

    private struct State {
        var ctm: PDFMatrix
        var font: ExportFont?
        var size = 0.0, charSpace = 0.0, wordSpace = 0.0, scale = 1.0, leading = 0.0, rise = 0.0, mode = 0
        var fill: String? = "#000000", stroke: String? = "#000000"
        var fillSpace: PDFObject?, strokeSpace: PDFObject?
        var line = 1.0
        /// Visible part of the page, from the bottom left.
        var clip: LayoutRect
    }
    private struct Work {
        var geometry: PageGeometry
        var page: ExportPage
        var glyphs: [LayoutGlyph] = []
        var rules: [LayoutRule] = []
        var shapes: [Shape] = []
        var fonts: [ObjectIdentifier: Int] = [:]
        var steps = 0
    }
    /// The box of a painted shape. `drawn` has curves or slanted lines, `filled` is a plain box.
    private struct Shape { var rect: LayoutRect; var drawn, filled: Bool }
    /// A cluster of shapes. `sure` is one that looks like a drawing even with text inside.
    private struct Drawing { var rect: LayoutRect; var sure: Bool }
    private struct Marked { var hidden: Bool; var artifact: Bool; var actual: String?; var firstGlyph: Int }

    func read(_ index: Int) throws -> ExportPage {
        let page = document.page(index)
        let g = PageGeometry(page: page)
        let content = page.pageContent ?? Data()
        let layout = LayoutPage(index: index, width: g.displayWidth, height: g.displayHeight)
        var work = Work(geometry: g, page: ExportPage(layout: layout, streams: [], pictures: [], regions: []))
        let state = State(ctm: g.toDisplay, clip: LayoutRect(x: 0, y: 0, width: g.displayWidth, height: g.displayHeight))
        try run(content, form: nil, parent: nil, resources: page.inherited("/Resources"), state: state, work: &work, depth: 0, hidden: false, artifact: false, active: [])
        var out = work.page
        out.layout.links = links(page, g)
        let h = g.displayHeight
        var rules: [LayoutRule] = []
        for r in work.rules { let f = LayoutRule(x0: r.x0, y0: h - r.y1, x1: r.x1, y1: h - r.y0); if rules.last != f { rules.append(f) } }
        out.layout.rules = rules
        out.layout.glyphs = work.glyphs
        settle(&out, shapes: work.shapes)
        if !options.keepStreams { out.streams = [] }
        return out
    }

    private func links(_ page: PDFObject, _ g: PageGeometry) -> [LayoutLink] {
        (page["/Annots"]?.array ?? []).compactMap { a in
            guard a["/Subtype"]?.name == "/Link", let url = a["/A"]?["/URI"]?.string, !url.isEmpty, let r = a["/Rect"]?.numbers, r.count == 4 else { return nil }
            let t = g.fromTop(r)
            return LayoutLink(rect: LayoutRect(x: t.left, y: t.top, width: t.width, height: t.height), url: url)
        }
    }

    // MARK: Running the instructions

    private func run(_ data: Data, form: PDFObject?, parent: LayoutSource?, resources: PDFObject?, state start: State, work: inout Work, depth: Int, hidden: Bool, artifact: Bool, active: Set<Int>) throws {
        let ops = ExportLexer.ops(data)
        let id = work.page.streams.count
        if let form { work.page.forms.append(form.objectID) }
        work.page.streams.append(ExportStream(form: form, data: options.keepStreams ? data : Data(), ops: options.keepStreams ? ops : [], parent: parent))
        var s = start
        var stack: [State] = []
        var tm = PDFMatrix.identity, line = PDFMatrix.identity
        var marks: [Marked] = []
        var fontNames: [String: ExportFont?] = [:]
        // The path being built, in page coordinates.
        var lines: [(Double, Double, Double, Double)] = [], box: LayoutRect?, at = (x: 0.0, y: 0.0), from = (x: 0.0, y: 0.0), drawn = false, clips = false

        func isHidden() -> Bool { hidden || marks.contains(where: \.hidden) }
        func isArtifact() -> Bool { artifact || marks.contains(where: \.artifact) }
        func touch(_ x: Double, _ y: Double) {
            let r = LayoutRect(x: x, y: y, width: 0, height: 0)
            box = box?.union(r) ?? r
        }
        func segment(_ x: Double, _ y: Double) {
            lines.append((at.x, at.y, x, y))
            if abs(x - at.x) > 0.6, abs(y - at.y) > 0.6 { drawn = true }
            at = (x, y); touch(x, y)
        }
        func endPath() {
            if clips, let b = box { s.clip = s.clip.intersection(b) ?? LayoutRect(x: 0, y: 0, width: 0, height: 0) }
            lines = []; box = nil; drawn = false; clips = false
        }
        func paint(stroke: Bool, fill: Bool) {
            defer { endPath() }
            guard let b = box, !isHidden(), lines.count < 20_000 else { return }
            let seen = b.grown(0.5).intersection(s.clip.grown(0.5))
            guard let seen else { return }
            if !(fill && !stroke && s.fill == "#FFFFFF") { work.shapes.append(Shape(rect: seen, drawn: drawn, filled: fill && !drawn)) }
            if stroke {
                for l in lines {
                    let flat = abs(l.1 - l.3) <= 0.6 && abs(l.0 - l.2) > 2, tall = abs(l.0 - l.2) <= 0.6 && abs(l.1 - l.3) > 2
                    if flat || tall, let r = LayoutRect(left: min(l.0, l.2), top: min(l.1, l.3), right: max(l.0, l.2), bottom: max(l.1, l.3)).grown(0.05).intersection(s.clip.grown(1)) {
                        work.rules.append(flat ? LayoutRule(x0: r.x, y0: r.midY, x1: r.maxX, y1: r.midY) : LayoutRule(x0: r.midX, y0: r.y, x1: r.midX, y1: r.maxY))
                    }
                }
            } else if fill, !drawn {
                // Thin filled boxes are how many programs draw lines. One path can hold several.
                for n in stride(from: 0, to: lines.count - 2, by: 4) {
                    let part = lines[n..<min(n + 4, lines.count)]
                    let l = part.map { min($0.0, $0.2) }.min() ?? 0, r = part.map { max($0.0, $0.2) }.max() ?? 0
                    let t = part.map { min($0.1, $0.3) }.min() ?? 0, e = part.map { max($0.1, $0.3) }.max() ?? 0
                    if min(r - l, e - t) <= 3, max(r - l, e - t) > 2, LayoutRect(left: l, top: t, right: r, bottom: e).grown(0.1).intersection(s.clip) != nil { work.rules.append(LayoutRule(x0: l, y0: t, x1: r, y1: e)) }
                }
            }
        }
        func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            let p = [s.ctm.apply(x, y), s.ctm.apply(x + w, y), s.ctm.apply(x + w, y + h), s.ctm.apply(x, y + h)]
            at = p[0]; from = p[0]; touch(p[0].x, p[0].y)
            for q in [p[1], p[2], p[3], p[0]] { segment(q.x, q.y) }
        }
        func font(_ name: String) -> ExportFont? {
            if let f = fontNames[name] { return f }
            let f = resources?["/Font"]?["/" + name].flatMap { $0.isDictionary ? self.font($0) : nil }
            fontNames[name] = f
            return f
        }
        func show(_ items: [ExportOperand], op: Int) {
            if options.keepStreams { work.page.modes[LayoutSource(stream: id, op: op)] = s.mode }
            guard let font = s.font else { return }
            let visible = s.mode != 3 && s.mode != 7
            let key = ObjectIdentifier(font)
            if let n = work.fonts[key] { if visible { work.page.fonts[n].visible = true } } else { work.fonts[key] = work.page.fonts.count; work.page.fonts.append((font, visible)) }
            let quiet = isHidden() || (!visible && options.skipInvisible)
            let art = isArtifact()
            // Text space to the page. The size and direction stay the same for the whole string.
            let unit = PDFMatrix(s.size * s.scale, 0, 0, s.size, 0, s.rise)
            let whole = unit.then(tm).then(s.ctm)
            let up = (whole.c * whole.c + whole.d * whole.d).squareRoot()
            let along = (whole.a * whole.a + whole.b * whole.b).squareRoot()
            var angle = -atan2(whole.b, whole.a) * 180 / .pi
            if along < 1e-6 { angle = 0 }
            if abs(angle) < 0.01 { angle = 0 }
            let shear = along > 0 && !font.isType3 ? (whole.a * whole.c + whole.b * whole.d) / (along * max(up, 1e-9)) : 0
            let points = up * font.emScale
            var style = LayoutStyle(font: font.family, size: (points * 100).rounded() / 100, bold: font.bold || s.mode == 2, italic: font.italic || shear > 0.12, color: visible ? (s.mode == 1 ? s.stroke : s.fill) : nil)
            if style.color == "#000000" { style.color = nil }
            let source = LayoutSource(stream: id, op: op)
            let h = work.geometry.displayHeight
            for item in items {
                if let n = item.number {
                    if font.vertical { tm = PDFMatrix(1, 0, 0, 1, 0, -n / 1000 * s.size).then(tm) } else { tm = PDFMatrix(1, 0, 0, 1, -n / 1000 * s.size * s.scale, 0).then(tm) }
                    continue
                }
                guard let bytes = item.string else { continue }
                for g in font.glyphs(bytes) {
                    let spacing = s.charSpace + (g.isSpaceCode ? s.wordSpace : 0)
                    let now = unit.then(tm).then(s.ctm)
                    let width = font.isType3 ? g.width * font.matrix.a : g.width
                    var x = now.e, y = now.f, advance = width * along, turn = angle
                    if font.vertical {
                        // Letters stand upright below each other. The line they form runs down through their middle.
                        let o = now.apply(-g.originX + width / 2, 0)
                        x = o.x - 0.35 * up; y = o.y; advance = abs(g.vertical) * up; turn = angle + 90
                    }
                    if !quiet {
                        work.page.glyphs += 1
                        if !g.known { work.page.unknown += 1 }
                        let mid = advance / 2, r = turn * .pi / 180
                        let cx = x + mid * cos(r), cy = y - mid * sin(r)
                        if points > 0.5, cx > s.clip.x - 3, cx < s.clip.maxX + 3, cy > s.clip.y - 3 - points / 2, cy < s.clip.maxY + 3 {
                            var ascent = font.ascent, descent = font.descent
                            if font.vertical { ascent = 0.75; descent = 0.15 }
                            work.glyphs.append(LayoutGlyph(g.known ? Self.clean(g.text) : "\u{FFFD}", x: x, y: h - y, advance: advance, ascent: ascent * points, descent: descent * points, angle: turn, style: style, source: source, artifact: art))
                        }
                    }
                    if font.vertical { tm = PDFMatrix(1, 0, 0, 1, 0, g.vertical * s.size - spacing).then(tm) }
                    else { tm = PDFMatrix(1, 0, 0, 1, (width * s.size + spacing) * s.scale, 0).then(tm) }
                }
            }
        }

        for (n, op) in ops.enumerated() {
            work.steps += 1
            if work.steps % 4096 == 0 { try Task.checkCancellation() }
            let o = op.operands
            func num(_ i: Int) -> Double { i < o.count ? o[i].number ?? 0 : 0 }
            switch op.name {
            case "q": if stack.count < 512 { stack.append(s) }
            case "Q": if let last = stack.popLast() { s = last }
            case "cm": if o.count >= 6 { s.ctm = PDFMatrix(num(0), num(1), num(2), num(3), num(4), num(5)).then(s.ctm) }
            case "w": s.line = num(0)
            case "gs":
                if let name = o.first?.name, let g = resources?["/ExtGState"]?["/" + name] {
                    if let f = g["/Font"]?.array, f.count == 2 { s.font = self.font(f[0]); s.size = f[1].double ?? s.size }
                }
            // Text
            case "BT": tm = .identity; line = .identity
            case "Tc": s.charSpace = num(0)
            case "Tw": s.wordSpace = num(0)
            case "Tz": s.scale = num(0) / 100
            case "TL": s.leading = num(0)
            case "Ts": s.rise = num(0)
            case "Tr": s.mode = Int(exactly: num(0).rounded(.towardZero)) ?? 0
            case "Tf": if let name = o.first?.name { s.font = font(name) }; s.size = num(1)
            case "Td": line = PDFMatrix(1, 0, 0, 1, num(0), num(1)).then(line); tm = line
            case "TD": s.leading = -num(1); line = PDFMatrix(1, 0, 0, 1, num(0), num(1)).then(line); tm = line
            case "Tm": if o.count >= 6 { line = PDFMatrix(num(0), num(1), num(2), num(3), num(4), num(5)); tm = line }
            case "T*": line = PDFMatrix(1, 0, 0, 1, 0, -s.leading).then(line); tm = line
            case "Tj": if let v = o.last { show([v], op: n) }
            case "TJ": if let a = o.last?.array { show(a, op: n) }
            case "'": line = PDFMatrix(1, 0, 0, 1, 0, -s.leading).then(line); tm = line; if let v = o.last { show([v], op: n) }
            case "\"":
                s.wordSpace = num(0); s.charSpace = num(1)
                line = PDFMatrix(1, 0, 0, 1, 0, -s.leading).then(line); tm = line
                if let v = o.last { show([v], op: n) }
            // Paths
            case "m": at = s.ctm.apply(num(0), num(1)); from = at; touch(at.x, at.y)
            case "l": let p = s.ctm.apply(num(0), num(1)); segment(p.x, p.y)
            case "c", "v", "y":
                drawn = true
                for k in stride(from: 0, to: o.count - 1, by: 2) { let p = s.ctm.apply(num(k), num(k + 1)); touch(p.x, p.y); at = p }
            case "h": if lines.count % 4 != 0 || at.x != from.x || at.y != from.y { segment(from.x, from.y) }
            case "re": rectangle(num(0), num(1), num(2), num(3))
            case "W", "W*": clips = true
            case "S": paint(stroke: true, fill: false)
            case "s": segment(from.x, from.y); paint(stroke: true, fill: false)
            case "f", "F", "f*": paint(stroke: false, fill: true)
            case "B", "B*": paint(stroke: true, fill: true)
            case "b", "b*": segment(from.x, from.y); paint(stroke: true, fill: true)
            case "n": endPath()
            // Colors
            case "g": s.fill = Self.color([num(0)]); s.fillSpace = nil
            case "G": s.stroke = Self.color([num(0)]); s.strokeSpace = nil
            case "rg": s.fill = Self.color([num(0), num(1), num(2)]); s.fillSpace = nil
            case "RG": s.stroke = Self.color([num(0), num(1), num(2)]); s.strokeSpace = nil
            case "k": s.fill = Self.color([num(0), num(1), num(2), num(3)]); s.fillSpace = nil
            case "K": s.stroke = Self.color([num(0), num(1), num(2), num(3)]); s.strokeSpace = nil
            case "cs": s.fillSpace = o.first?.name.flatMap { space($0, resources) }; s.fill = "#000000"
            case "CS": s.strokeSpace = o.first?.name.flatMap { space($0, resources) }; s.stroke = "#000000"
            case "sc", "scn": s.fill = color(o.compactMap(\.number), space: s.fillSpace)
            case "SC", "SCN": s.stroke = color(o.compactMap(\.number), space: s.strokeSpace)
            // Marked parts
            case "BMC": marks.append(Marked(hidden: false, artifact: o.first?.name == "Artifact", actual: nil, firstGlyph: work.glyphs.count))
            case "BDC":
                let tag = o.first?.name
                var hide = false, actual: String?
                if let name = o.last?.name, o.count > 1, let p = resources?["/Properties"]?["/" + name] {
                    if tag == "OC" { hide = isOff(p) }
                    actual = p["/ActualText"]?.string
                } else if let d = o.last?.dictionary, let t = d["ActualText"]?.string { actual = Self.text(t) }
                marks.append(Marked(hidden: hide, artifact: tag == "Artifact", actual: actual, firstGlyph: work.glyphs.count))
            case "EMC":
                if let m = marks.popLast(), let text = m.actual, m.firstGlyph < work.glyphs.count {
                    // The file says what these letters read as, for example around a hyphen or a drawn ligature.
                    let part = m.firstGlyph..<work.glyphs.count
                    // Accents can be drawn first, above or below the line. The text goes to the first glyph on the line the widest one stands on.
                    let line = part.max { work.glyphs[$0].advance < work.glyphs[$1].advance }.map { work.glyphs[$0].y } ?? 0
                    let carrier = part.first { abs(work.glyphs[$0].y - line) < 0.5 } ?? m.firstGlyph
                    for k in part { work.glyphs[k].text = k == carrier ? Self.clean(text) : "" }
                }
            // Pictures and forms
            case "Do":
                guard let name = o.first?.name, let x = resources?["/XObject"]?["/" + name], x.isStream else { continue }
                if let oc = x["/OC"], isOff(oc) { continue }
                if isHidden() { continue }
                switch x["/Subtype"]?.name {
                case "/Image": picture(x, nil, matrix: s.ctm, clip: s.clip, color: s.fill, source: LayoutSource(stream: id, op: n), work: &work)
                case "/Form":
                    guard depth < 24, !active.contains(x.objectID) || x.objectID == 0, let d = x.streamData(), work.page.streams.count < 5000 else { continue }
                    var inner = s
                    if let m = x["/Matrix"]?.numbers, m.count == 6 { inner.ctm = PDFMatrix(m[0], m[1], m[2], m[3], m[4], m[5]).then(s.ctm) }
                    if let b = x["/BBox"]?.numbers, b.count == 4 {
                        let c = [inner.ctm.apply(b[0], b[1]), inner.ctm.apply(b[2], b[1]), inner.ctm.apply(b[2], b[3]), inner.ctm.apply(b[0], b[3])]
                        let r = LayoutRect(left: c.map(\.x).min() ?? 0, top: c.map(\.y).min() ?? 0, right: c.map(\.x).max() ?? 0, bottom: c.map(\.y).max() ?? 0)
                        inner.clip = s.clip.intersection(r) ?? LayoutRect(x: 0, y: 0, width: 0, height: 0)
                    }
                    try run(d, form: x, parent: LayoutSource(stream: id, op: n), resources: x["/Resources"] ?? resources, state: inner, work: &work, depth: depth + 1, hidden: isHidden(), artifact: isArtifact(), active: active.union([x.objectID]))
                default: break
                }
            case "BI": if !isHidden() { picture(nil, op, matrix: s.ctm, clip: s.clip, color: s.fill, source: LayoutSource(stream: id, op: n), work: &work) }
            default: break
            }
        }
    }

    private func isOff(_ p: PDFObject) -> Bool {
        if p["/Type"]?.name == "/OCMD" {
            let groups = p["/OCGs"].map { $0.array ?? [$0] } ?? []
            guard !groups.isEmpty else { return false }
            switch p["/P"]?.name {
            case "/AllOn": return groups.contains { hiddenGroups.contains($0.objectID) }
            case "/AnyOff": return !groups.contains { hiddenGroups.contains($0.objectID) }
            case "/AllOff": return !groups.allSatisfy { hiddenGroups.contains($0.objectID) }
            default: return groups.allSatisfy { hiddenGroups.contains($0.objectID) }
            }
        }
        return hiddenGroups.contains(p.objectID)
    }

    /// Writes down what the letters of every font read so far mean, where the file left that open.
    func nameLetters() {
        for f in fonts.values {
            guard let t = f.letterTable() else { continue }
            f.object.put("/ToUnicode", document.makeIndirect(document.newStream(t)))
        }
    }

    func font(_ object: PDFObject) -> ExportFont {
        let key = object.isIndirect ? "\(object.objectID)" : object.syntax
        if let f = fonts[key] { return f }
        let f = ExportFont(object)
        fonts[key] = f
        return f
    }

    static func text(_ b: [UInt8]) -> String {
        if b.starts(with: [0xFE, 0xFF]) { return String(decoding: stride(from: 2, to: b.count - 1, by: 2).map { UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]) }, as: UTF16.self) }
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: b.dropFirst(3), as: UTF8.self) }
        return b.map { ExportEncodings.winAnsi[Int($0)] }.joined()
    }

    /// Ligature characters become the letters they stand for, radicals the characters they look like, and odd spaces become plain ones.
    static func clean(_ raw: String) -> String {
        let s = CJKRadicals.fold(raw)
        guard s.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0xA0).contains($0.value) || (0x2000...0x200B).contains($0.value) || (0xFB00...0xFB06).contains($0.value) || $0.value == 0x3000 || $0.value == 0xFEFF }) else { return s }
        var out = ""
        for u in s.unicodeScalars {
            switch u.value {
            case 0xFB00: out += "ff"; case 0xFB01: out += "fi"; case 0xFB02: out += "fl"; case 0xFB03: out += "ffi"; case 0xFB04: out += "ffl"; case 0xFB05, 0xFB06: out += "st"
            case 9, 10, 13, 0xA0, 0x2000...0x200A, 0x3000: out += " "
            case 0..<0x20, 0x7F...0x9F, 0x200B, 0xFEFF: break
            default: out.unicodeScalars.append(u)
            }
        }
        return out
    }

    // MARK: Colors

    static func color(_ v: [Double]) -> String? {
        func c(_ x: Double) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        switch v.count {
        case 1: return String(format: "#%02X%02X%02X", c(v[0]), c(v[0]), c(v[0]))
        case 3: return String(format: "#%02X%02X%02X", c(v[0]), c(v[1]), c(v[2]))
        case 4: return String(format: "#%02X%02X%02X", c((1 - v[0]) * (1 - v[3])), c((1 - v[1]) * (1 - v[3])), c((1 - v[2]) * (1 - v[3])))
        default: return nil
        }
    }
    private func space(_ name: String, _ resources: PDFObject?) -> PDFObject? { resources?["/ColorSpace"]?["/" + name] }

    private func color(_ v: [Double], space: PDFObject?) -> String? {
        guard !v.isEmpty else { return "#000000" } // patterns
        guard let a = space?.array, let kind = a.first?.name else { return Self.color(v) }
        switch kind {
        case "/Lab":
            guard v.count == 3 else { return nil }
            let l = (v[0] + 16) / 116, m = l + v[1] / 500, n = l - v[2] / 200
            func g(_ x: Double) -> Double { x > 6.0 / 29 ? x * x * x : 108.0 / 841 * (x - 4.0 / 29) }
            let x = 0.9505 * g(m), y = g(l), z = 1.089 * g(n)
            func s(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(max(0, c), 1 / 2.4) - 0.055 }
            return Self.color([s(3.2406 * x - 1.5372 * y - 0.4986 * z), s(-0.9689 * x + 1.8758 * y + 0.0415 * z), s(0.0557 * x - 0.204 * y + 1.057 * z)])
        case "/Separation", "/DeviceN":
            guard a.count >= 4 else { return nil }
            if let out = tint(a[3], v) { return color(out, space: a[2].isArray ? a[2] : nil) }
            // Inks whose recipe can't be read come out as shades of gray.
            return Self.color([1 - (v.max() ?? 1)])
        case "/Indexed":
            guard a.count >= 4, let t = a[3].isStream ? a[3].streamData() : a[3].bytes, let i = v.first.flatMap({ Int(exactly: $0.rounded(.towardZero)) }) else { return nil }
            let base = a[1], parts = base.name == "/DeviceGray" ? 1 : base.name == "/DeviceCMYK" ? 4 : base[1]["/N"]?.int ?? 3
            guard (1...32).contains(parts), i >= 0, i < t.count, (i + 1) * parts <= t.count else { return nil }
            return color((0..<parts).map { Double(t[t.startIndex + i * parts + $0]) / 255 }, space: base.isArray ? base : nil)
        default: return Self.color(v)
        }
    }
    private func tint(_ f: PDFObject, _ v: [Double]) -> [Double]? {
        guard let x = v.first else { return nil }
        switch f["/FunctionType"]?.int {
        case 2:
            let c0 = f["/C0"]?.numbers ?? [0], c1 = f["/C1"]?.numbers ?? [1], n = f["/N"]?.double ?? 1
            return zip(c0, c1).map { $0 + pow(x, n) * ($1 - $0) }
        case 0:
            guard v.count == 1, let d = f.streamData(), let size = f["/Size"]?[0].int, size > 0, f["/BitsPerSample"]?.int == 8, let range = f["/Range"]?.numbers else { return nil }
            let parts = range.count / 2, i = min(size - 1, max(0, Int((x * Double(size - 1)).rounded())))
            guard (i + 1) * parts <= d.count else { return nil }
            return (0..<parts).map { k in range[2 * k] + Double(d[d.startIndex + i * parts + k]) / 255 * (range[2 * k + 1] - range[2 * k]) }
        default: return nil
        }
    }

    // MARK: Pictures

    private func picture(_ x: PDFObject?, _ inline: ExportOp?, matrix m: PDFMatrix, clip: LayoutRect, color: String?, source: LayoutSource, work: inout Work) {
        let c = [m.apply(0, 0), m.apply(1, 0), m.apply(1, 1), m.apply(0, 1)]
        let r = LayoutRect(left: c.map(\.x).min() ?? 0, top: c.map(\.y).min() ?? 0, right: c.map(\.x).max() ?? 0, bottom: c.map(\.y).max() ?? 0)
        guard r.width > 0.5, r.height > 0.5, let seen = r.intersection(clip) else { return }
        let n = work.page.pictures.count
        let mask: Bool
        if let x { mask = x["/ImageMask"]?.bool == true } else if case .bool(true)? = inline?.operands.first?["ImageMask"] ?? inline?.operands.first?["IM"] { mask = true } else { mask = false }
        let h = work.geometry.displayHeight
        let flipped = LayoutRect(x: seen.x, y: h - seen.maxY, width: seen.width, height: seen.height)
        // Something cut off by the page keeps only what is seen, and so does anything turned at an angle.
        let whole = seen.area > 0.93 * r.area && (abs(m.b) + abs(m.c) < 0.01 * (abs(m.a) + abs(m.d))) && m.a > 0 && m.d > 0
        let id: String
        if whole, let x, x.objectID != 0, !mask { id = "image\(x.objectID)" } else { id = "part\(work.page.layout.index + 1)-\(n + 1)" }
        work.page.pictures.append(ExportPicture(id: id, object: x, matrix: m, source: source, isMask: mask, color: color, inline: inline))
        work.page.layout.images.append(LayoutImage(id: id, rect: flipped, source: source))
    }

    /// Decides which parts of the page to keep as pictures of the page instead of single images.
    private func settle(_ page: inout ExportPage, shapes: [Shape]) {
        let width = page.layout.width, height = page.layout.height
        var images = page.layout.images
        // Pictures that were saved in strips or tiles.
        var group = Array(images.indices)
        func root(_ i: Int) -> Int { var i = i; while group[i] != i { i = group[i] }; return i }
        if images.count > 1, images.count < 3000 {
            for i in images.indices {
                for j in images.indices where j > i {
                    let a = images[i].rect, b = images[j].rect
                    let stacked = abs(a.x - b.x) < 1 && abs(a.width - b.width) < 1 && (abs(a.maxY - b.y) < 0.8 || abs(b.maxY - a.y) < 0.8)
                    let side = abs(a.y - b.y) < 1 && abs(a.height - b.height) < 1 && (abs(a.maxX - b.x) < 0.8 || abs(b.maxX - a.x) < 0.8)
                    let same = abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
                    if stacked || side || same { group[root(j)] = root(i) }
                }
            }
        }
        var regions: [LayoutImage] = []
        var gone: Set<Int> = []
        for (r, list) in Dictionary(grouping: images.indices, by: root) where list.count > 1 {
            var rect = images[r].rect
            for i in list { rect = rect.union(images[i].rect); gone.insert(i) }
            regions.append(LayoutImage(id: "", rect: rect))
        }
        for i in images.indices where !gone.contains(i) && images[i].id.hasPrefix("part") { regions.append(LayoutImage(id: "", rect: images[i].rect)); gone.insert(i) }
        images = images.enumerated().filter { !gone.contains($0.offset) }.map(\.element)

        /// How many letters stand on a part of the page.
        func letters(_ box: LayoutRect) -> Int { page.layout.glyphs.reduce(0) { $0 + (box.contains($1.x + $1.advance / 2, $1.y - $1.ascent / 2) ? 1 : 0) } }
        func turned(_ r: LayoutRect) -> LayoutRect { LayoutRect(x: r.x, y: height - r.maxY, width: r.width, height: r.height) }
        for d in drawings(shapes, width: width, height: height, isFree: { letters(turned($0)) < 20 }) {
            let box = turned(d.rect), inside = letters(box)
            // A frame around running text is not a drawing.
            guard inside < 500, Double(inside) < 0.4 * Double(max(page.layout.glyphs.count, 1)) || page.layout.glyphs.count < 60 else { continue }
            // A few shapes around some words are the background of these words.
            guard d.sure || inside < 20 else { continue }
            page.drawings += 1
            guard options.figures else { page.missingDrawings += 1; continue }
            var rect = box
            for n in regions.indices.reversed() where regions[n].rect.intersection(rect) != nil { rect = rect.union(regions[n].rect); regions.remove(at: n) }
            images.removeAll { rect.contains($0.rect.midX, $0.rect.midY) }
            regions.append(LayoutImage(id: "", rect: rect))
            page.layout.glyphs.removeAll { rect.contains($0.x + $0.advance / 2, $0.y - $0.ascent / 2) }
            page.layout.rules.removeAll { rect.contains(($0.x0 + $0.x1) / 2, ($0.y0 + $0.y1) / 2) }
        }
        regions.sort { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }
        for n in regions.indices { regions[n].id = "region\(page.layout.index + 1)-\(n + 1)" }
        page.regions = regions
        page.layout.images = images + regions
    }

    /// Finds clusters of shapes that form a drawing or chart. Works on a grid, so maps with many thousand lines stay fast.
    private func drawings(_ shapes: [Shape], width: Double, height: Double, isFree: (LayoutRect) -> Bool) -> [Drawing] {
        let bars = Self.bars(shapes)
        guard !bars.isEmpty || shapes.filter(\.drawn).count >= 2 else { return [] }
        let step = 5.0, across = max(1, Int(width / step) + 1), down = max(1, Int(height / step) + 1)
        guard across * down < 4_000_000 else { return [] }
        var cells = [Int32](repeating: -1, count: across * down) // -1 empty, -2 inked, otherwise the cluster
        let used = shapes.filter { $0.rect.area < 0.85 * width * height }
        func span(_ r: LayoutRect) -> (Swift.Range<Int>, Swift.Range<Int>) {
            let a = max(0, min(across - 1, Int(r.x / step))), b = max(a, min(across - 1, Int(r.maxX / step)))
            let c = max(0, min(down - 1, Int(r.y / step))), d = max(c, min(down - 1, Int(r.maxY / step)))
            return (a..<(b + 1), c..<(d + 1))
        }
        for s in used { let (xs, ys) = span(s.rect); for y in ys { for x in xs { cells[y * across + x] = -2 } } }
        var count: Int32 = 0
        for start in cells.indices where cells[start] == -2 {
            var queue = [start]
            cells[start] = count
            while let c = queue.popLast() {
                let x = c % across, y = c / across
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, nx < across, ny >= 0, ny < down, cells[ny * across + nx] == -2 { cells[ny * across + nx] = count; queue.append(ny * across + nx) }
                }
            }
            count += 1
        }
        var boxes = [LayoutRect?](repeating: nil, count: Int(count)), drawn = [Int](repeating: 0, count: Int(count))
        for s in used {
            let (xs, ys) = span(s.rect)
            let c = Int(cells[ys.lowerBound * across + xs.lowerBound])
            boxes[c] = boxes[c]?.union(s.rect) ?? s.rect
            if s.drawn { drawn[c] += 1 }
        }
        let page = LayoutRect(x: 0, y: 0, width: width, height: height)
        var out: [Drawing] = [], few: [(rect: LayoutRect, count: Int)] = []
        for (b, d) in zip(boxes, drawn) {
            guard let b, d > 0, b.area < 0.9 * page.area else { continue }
            if d >= 6, b.width >= 40, b.height >= 40 { if let r = b.grown(2).intersection(page) { out.append(Drawing(rect: r, sure: true)) } }
            // A few large shapes can be an illustration, such as hills and a sun, or a row of colors.
            else if min(b.width, b.height) >= 20, isFree(b) { few.append((b, d)) }
        }
        var n = 0
        // Hundreds of separate shapes are a pattern, not an illustration.
        while n < few.count, few.count <= 200 {
            if let m = few.indices.first(where: { $0 > n && few[$0].rect.grown(8).intersection(few[n].rect.grown(8)) != nil && isFree(few[$0].rect.union(few[n].rect)) }) {
                few[n] = (few[n].rect.union(few[m].rect), few[n].count + few[m].count)
                few.remove(at: m)
                n = 0
            } else { n += 1 }
        }
        for f in few where f.count >= 2 && f.rect.width >= 80 && f.rect.height >= 60 && f.rect.area < 0.9 * page.area { if let r = f.rect.grown(2).intersection(page) { out.append(Drawing(rect: r, sure: false)) } }
        for list in bars {
            // With the axis and grid lines they touch.
            var all = list[0]
            for r in list {
                let (xs, ys) = span(r)
                all = all.union(r)
                if r.area < 0.85 * page.area, let b = boxes[Int(cells[ys.lowerBound * across + xs.lowerBound])], b.area < 0.5 * page.area { all = all.union(b) }
            }
            guard all.width >= 40, all.height >= 40, all.area < 0.9 * page.area, !out.contains(where: { $0.rect.intersection(all) != nil }), let rect = all.grown(2).intersection(page) else { continue }
            out.append(Drawing(rect: rect, sure: false))
        }
        return out
    }

    /// Plain boxes that stand on one line, are equally wide and differ in height, upright or lying: the bars of a chart.
    /// The cells of a table are never like that.
    private static func bars(_ shapes: [Shape]) -> [[LayoutRect]] {
        struct Foot: Hashable { var upright: Bool; var line, width: Int }
        var groups: [Foot: [LayoutRect]] = [:]
        for s in shapes where s.filled && min(s.rect.width, s.rect.height) > 4 {
            let r = s.rect
            groups[Foot(upright: true, line: Int(r.y.rounded()), width: Int(r.width.rounded())), default: []].append(r)
            groups[Foot(upright: false, line: Int(r.x.rounded()), width: Int(r.height.rounded())), default: []].append(r)
        }
        return groups.filter { foot, list in list.count >= 3 && Set(list.map { Int((foot.upright ? $0.height : $0.width).rounded()) }).count >= 3 }.map(\.value).sorted { ($0[0].y, $0[0].x) < ($1[0].y, $1[0].x) }
    }
}
