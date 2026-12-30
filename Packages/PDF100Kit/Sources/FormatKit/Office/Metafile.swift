import Foundation

/// Turns Windows metafiles (WMF and EMF), the vector pictures of older Office files, into SVG.
enum Metafile {
    /// Nil if the file isn't a metafile or draws nothing this can follow.
    static func svg(_ d: Data) -> Data? {
        let v = ByteView(d)
        let text: String?
        if d.hasPrefix([1, 0, 0, 0]), (try? v.u32(40)) == 0x464D4520 { text = emf(v) } else if d.hasPrefix([0xD7, 0xCD, 0xC6, 0x9A]) || d.hasPrefix([1, 0, 9, 0]) || d.hasPrefix([2, 0, 9, 0]) { text = wmf(v) } else { text = nil }
        return text.map { Data($0.utf8) }
    }

    private struct Matrix {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
        /// The result of applying `self` first, then `n`.
        func then(_ n: Matrix) -> Matrix { Matrix(a: a * n.a + b * n.c, b: a * n.b + b * n.d, c: c * n.a + d * n.c, d: c * n.b + d * n.d, e: e * n.a + f * n.c + n.e, f: e * n.b + f * n.d + n.f) }
    }
    private enum Object {
        case pen(color: String?, width: Double, dash: Int, geometric: Bool)
        case brush(color: String?)
        case font(height: Double, bold: Bool, italic: Bool, underline: Bool, strike: Bool, turn: Double, name: String, symbol: Bool, charset: Int)
        case other
    }
    private struct State {
        var world = Matrix()
        var windowX = 0.0, windowY = 0.0, windowW = 1.0, windowH = 1.0, viewX = 0.0, viewY = 0.0, viewW = 1.0, viewH = 1.0
        var mode = 1
        var pen: (color: String?, width: Double, dash: Int, geometric: Bool) = ("#000000", 1, 0, false)
        var brush: String? = "#ffffff"
        var font: (height: Double, bold: Bool, italic: Bool, underline: Bool, strike: Bool, turn: Double, name: String, symbol: Bool, charset: Int) = (12, false, false, false, false, 0, "Arial", false, 0)
        var textColor = "#000000", backColor = "#ffffff", opaque = true, align = 0, winding = false
        var x = 0.0, y = 0.0
        var clip = ""
    }

    private final class Canvas {
        var s = State(), saved: [State] = [], objects: [Int: Object] = [:]
        var out = "", defs = "", clips = 0, drawn = 0
        var path: String?, inPath = false
        /// Millimeters per device unit decide how the fixed map modes scale.
        var deviceMM = 0.2646
        var isEMF = false

        func map(_ x: Double, _ y: Double) -> (Double, Double) {
            let w = s.world, px = x * w.a + y * w.c + w.e, py = x * w.b + y * w.d + w.f, k = scale
            return ((px - s.windowX) * k.0 + s.viewX, (py - s.windowY) * k.1 + s.viewY)
        }
        var scale: (Double, Double) {
            switch s.mode {
            case 2: return (0.1 / deviceMM, -0.1 / deviceMM)
            case 3: return (0.01 / deviceMM, -0.01 / deviceMM)
            case 4: return (0.254 / deviceMM, -0.254 / deviceMM)
            case 5: return (0.0254 / deviceMM, -0.0254 / deviceMM)
            case 6: return (25.4 / 1440 / deviceMM, -25.4 / 1440 / deviceMM)
            case 7, 8:
                let x = s.viewW / (s.windowW == 0 ? 1 : s.windowW), y = s.viewH / (s.windowH == 0 ? 1 : s.windowH)
                if s.mode == 8 { return (x, y) }
                let k = min(abs(x), abs(y))
                return (x < 0 ? -k : k, y < 0 ? -k : k)
            default: return (1, 1)
            }
        }
        /// How much a length grows on its way to the page.
        var growth: Double { let k = scale, w = s.world; return (abs((w.a * w.d - w.b * w.c) * k.0 * k.1)).squareRoot() }
        func p(_ x: Double, _ y: Double) -> String { let q = map(x, y); return HTML.n(q.0) + " " + HTML.n(q.1) }

        var stroke: String {
            guard let c = s.pen.color else { return " stroke=\"none\"" }
            let width = max(s.pen.width * growth, 0)
            let w = width < hair ? hair : width
            let dash: String = switch s.pen.dash { case 1: "\(HTML.n(w * 4)) \(HTML.n(w * 2))"; case 2: "\(HTML.n(w)) \(HTML.n(w * 2))"; case 3: "\(HTML.n(w * 4)) \(HTML.n(w * 2)) \(HTML.n(w)) \(HTML.n(w * 2))"; case 4: "\(HTML.n(w * 4)) \(HTML.n(w * 2)) \(HTML.n(w)) \(HTML.n(w * 2)) \(HTML.n(w)) \(HTML.n(w * 2))"; default: "" }
            return " stroke=\"\(c)\" stroke-width=\"\(HTML.n(w))\"" + (dash.isEmpty ? " stroke-linejoin=\"round\" stroke-linecap=\"round\"" : " stroke-dasharray=\"\(dash)\"")
        }
        /// The thinnest line that still shows.
        var hair = 0.5
        var fill: String { " fill=\"\(s.brush ?? "none")\"" + (s.winding ? "" : " fill-rule=\"evenodd\"") }

        func add(_ element: String) {
            guard out.utf8.count < 24 << 20 else { return }
            out += s.clip.isEmpty ? element : "<g clip-path=\"url(#\(s.clip))\">\(element)</g>"
            drawn += 1
        }
        func draw(_ d: String, fill filled: Bool = true, stroke stroked: Bool = true) {
            if inPath { path = (path ?? "") + d; return }
            guard !d.isEmpty else { return }
            add("<path d=\"\(d)\"\(filled ? fill : " fill=\"none\"")\(stroked ? stroke : " stroke=\"none\"")/>")
        }
        func line(_ points: [(Double, Double)], close: Bool = false, from start: Bool = true) -> String {
            guard !points.isEmpty else { return "" }
            return points.enumerated().map { ($0.offset == 0 && start ? "M" : "L") + p($0.element.0, $0.element.1) }.joined() + (close ? "Z" : "")
        }
        func curve(_ points: [(Double, Double)], from start: Bool = true) -> String {
            var d = "", i = 0
            if start, let f = points.first { d = "M" + p(f.0, f.1); i = 1 }
            while i + 2 < points.count { d += "C" + p(points[i].0, points[i].1) + " " + p(points[i + 1].0, points[i + 1].1) + " " + p(points[i + 2].0, points[i + 2].1); i += 3 }
            return d
        }
        /// Current point first, for figures that continue from it.
        func here() -> String { inPath && !(path ?? "").isEmpty ? "" : "M" + p(s.x, s.y) }

        func box(_ l: Double, _ t: Double, _ r: Double, _ b: Double) -> String { line([(l, t), (r, t), (r, b), (l, b)], close: true) }
        /// An ellipse from four curves, so any transform applies.
        func ellipse(_ l: Double, _ t: Double, _ r: Double, _ b: Double) -> String { arc(l, t, r, b, 0, 2 * .pi) + "Z" }
        func arc(_ l: Double, _ t: Double, _ r: Double, _ b: Double, _ from: Double, _ sweep: Double, start: Bool = true) -> String {
            let cx = (l + r) / 2, cy = (t + b) / 2, rx = (r - l) / 2, ry = (b - t) / 2, n = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up))), step = sweep / Double(n), k = 4 / 3 * tan(step / 4)
            var points = [(cx + rx * cos(from), cy + ry * sin(from))]
            for i in 0..<min(n, 8) {
                let a = from + step * Double(i), e = a + step
                points += [(cx + rx * (cos(a) - k * sin(a)), cy + ry * (sin(a) + k * cos(a))), (cx + rx * (cos(e) + k * sin(e)), cy + ry * (sin(e) - k * cos(e))), (cx + rx * cos(e), cy + ry * sin(e))]
            }
            return start ? curve(points) : "L" + p(points[0].0, points[0].1) + curve(Array(points.dropFirst()), from: false)
        }
        func angles(_ l: Double, _ t: Double, _ r: Double, _ b: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> (Double, Double) {
            let cx = (l + r) / 2, cy = (t + b) / 2, rx = max(abs(r - l) / 2, 0.001), ry = max(abs(b - t) / 2, 0.001)
            let one = atan2((y1 - cy) / ry, (x1 - cx) / rx)
            var sweep = atan2((y2 - cy) / ry, (x2 - cx) / rx) - one
            // Arcs run counterclockwise on the page.
            while sweep >= 0 { sweep -= 2 * .pi }
            return (one, sweep)
        }
        func roundBox(_ l: Double, _ t: Double, _ r: Double, _ b: Double, _ w: Double, _ h: Double) -> String {
            let x = min(abs(w), abs(r - l)) / 2, y = min(abs(h), abs(b - t)) / 2, k = 0.5523
            func c(_ q: [(Double, Double)]) -> String { "C" + q.map { p($0.0, $0.1) }.joined(separator: " ") }
            return "M" + p(l + x, t) + "L" + p(r - x, t) + c([(r - x + x * k, t), (r, t + y - y * k), (r, t + y)]) + "L" + p(r, b - y) + c([(r, b - y + y * k), (r - x + x * k, b), (r - x, b)]) + "L" + p(l + x, b) + c([(l + x - x * k, b), (l, b - y + y * k), (l, b - y)]) + "L" + p(l, t + y) + c([(l, t + y - y * k), (l + x - x * k, t), (l + x, t)]) + "Z"
        }
        func clip(_ d: String, within old: Bool = true) {
            guard clips < 20_000 else { return }
            clips += 1
            let id = "c\(clips)"
            defs += "<clipPath id=\"\(id)\"\(old && !s.clip.isEmpty ? " clip-path=\"url(#\(s.clip))\"" : "")><path d=\"\(d)\" clip-rule=\"evenodd\"/></clipPath>"
            s.clip = id
        }

        func text(_ t: String, _ x: Double, _ y: Double, width: Double?) {
            let clean = String(t.unicodeScalars.filter { $0.value >= 32 })
            let update = s.align & 1 != 0, at = update ? (s.x, s.y) : (x, y)
            let k = growth, size = (s.font.height < 0 ? -s.font.height : s.font.height * 0.82) * k
            let length = width.map { abs($0) * k } ?? TextWidth.of(clean, size: size, bold: s.font.bold)
            if update { s.x += length / max(k, 0.0001) }
            guard !clean.trimmingCharacters(in: .whitespaces).isEmpty, size > 0.01 else { return }
            var q = map(at.0, at.1)
            let rise: Double = s.align & 24 == 24 ? 0 : s.align & 8 != 0 ? -size * 0.22 : size * 0.92
            let w = s.world, turn = -s.font.turn + (w.b != 0 || w.a < 0 ? atan2(w.b, w.a) * 180 / .pi : 0), angle = turn * .pi / 180
            q.0 -= sin(angle) * rise; q.1 += cos(angle) * rise
            let anchor = s.align & 6 == 6 ? "middle" : s.align & 2 != 0 ? "end" : "start"
            let shown = s.font.symbol ? SymbolFont.text(clean, font: s.font.name) : clean
            var a = " x=\"\(HTML.n(q.0))\" y=\"\(HTML.n(q.1))\" font-size=\"\(HTML.n(size))\" font-family=\"\(HTML.font(s.font.symbol ? "Arial" : s.font.name).replacingOccurrences(of: "\"", with: "'"))\" fill=\"\(s.textColor)\" text-anchor=\"\(anchor)\" xml:space=\"preserve\""
            if s.font.bold { a += " font-weight=\"bold\"" }
            if s.font.italic { a += " font-style=\"italic\"" }
            if s.font.underline || s.font.strike { a += " text-decoration=\"\(s.font.underline ? "underline" : "")\(s.font.strike ? " line-through" : "")\"" }
            if turn != 0 { a += " transform=\"rotate(\(HTML.n(turn)) \(HTML.n(q.0)) \(HTML.n(q.1)))\"" }
            if width != nil, length > 0, clean.count > 1 { a += " textLength=\"\(HTML.n(length))\" lengthAdjust=\"spacingAndGlyphs\"" }
            add("<text\(a)>\(HTML.escape(shown))</text>")
        }

        /// Draws a device independent bitmap. Masks are drawn with the blend that matches their operation.
        func bitmap(_ dib: Data, _ x: Double, _ y: Double, _ w: Double, _ h: Double, source: (Double, Double, Double, Double)?, operation: Int, alpha: Double = 1) {
            guard w != 0, h != 0, let image = Metafile.picture(dib) else { return }
            let one = map(x, y), two = map(x + w, y + h)
            let l = min(one.0, two.0), t = min(one.1, two.1), bw = abs(two.0 - one.0), bh = abs(two.1 - one.1)
            guard bw > 0.01, bh > 0.01 else { return }
            let blend = operation == 0x8800C6 ? "multiply" : operation == 0xEE0086 ? "screen" : operation == 0x660046 ? "difference" : ""
            let look = (blend.isEmpty ? "" : " style=\"mix-blend-mode:\(blend)\"") + (alpha < 1 ? " opacity=\"\(HTML.n(alpha))\"" : "")
            let flip = (one.0 > two.0 ? -1.0 : 1, one.1 > two.1 ? -1.0 : 1)
            var inner = "<image href=\"\(image.uri)\" width=\"\(image.width)\" height=\"\(image.height)\"/>"
            let s = source.map { ($0.0, $0.1, $0.2 == 0 ? Double(image.width) : abs($0.2), $0.3 == 0 ? Double(image.height) : abs($0.3)) } ?? (0, 0, Double(image.width), Double(image.height))
            if flip != (1, 1) { inner = "<g transform=\"translate(\(HTML.n(flip.0 < 0 ? 2 * s.0 + s.2 : 0)) \(HTML.n(flip.1 < 0 ? 2 * s.1 + s.3 : 0))) scale(\(HTML.n(flip.0)) \(HTML.n(flip.1)))\">\(inner)</g>" }
            add("<svg x=\"\(HTML.n(l))\" y=\"\(HTML.n(t))\" width=\"\(HTML.n(bw))\" height=\"\(HTML.n(bh))\" viewBox=\"\(HTML.n(s.0)) \(HTML.n(s.1)) \(HTML.n(s.2)) \(HTML.n(s.3))\" preserveAspectRatio=\"none\"\(look)>\(inner)</svg>")
        }
        /// Fills without a picture, such as white or black boxes.
        func patternBlock(_ operation: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            let c: String? = switch operation { case 0xF00021: s.brush; case 0x42: "#000000"; case 0xFF0062: "#ffffff"; default: nil }
            if let c { add("<path d=\"\(box(x, y, x + w, y + h))\" fill=\"\(c)\"/>") }
        }
        func save() { if saved.count < 1000 { saved.append(s) } }
        func restore(_ n: Int) {
            guard n != 0 else { return }
            let index = n < 0 ? saved.count + max(n, -saved.count - 1) : n - 1
            guard saved.indices.contains(index) else { return }
            s = saved[index]; saved.removeSubrange(index...)
        }
        func select(_ o: Object?) {
            switch o {
            case let .pen(c, w, d, g): s.pen = (c, w, d, g)
            case let .brush(c): s.brush = c
            case let .font(h, b, i, u, k, t, n, y, c): s.font = (h == 0 ? 12 : h, b, i, u, k, t, n, y, c)
            default: break
            }
        }
        func document(_ x: Double, _ y: Double, _ w: Double, _ h: Double, width: Double, height: Double) -> String? {
            guard drawn > 0, w > 0, h > 0, w.isFinite, h.isFinite else { return nil }
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(HTML.n(x)) \(HTML.n(y)) \(HTML.n(w)) \(HTML.n(h))\" width=\"\(HTML.pt(max(width, 1)))\" height=\"\(HTML.pt(max(height, 1)))\" preserveAspectRatio=\"none\">\(defs.isEmpty ? "" : "<defs>\(defs)</defs>")\(out)</svg>"
        }
    }

    private static func color(_ v: Int) -> String {
        func h(_ n: Int) -> String { let s = String(n & 255, radix: 16); return s.count == 1 ? "0" + s : s }
        return "#" + h(v) + h(v >> 8) + h(v >> 16)
    }
    private static func signed16(_ v: Int) -> Double { Double(Int16(truncatingIfNeeded: v)) }
    private static func signed32(_ v: Int) -> Double { Double(Int32(truncatingIfNeeded: v)) }

    /// Wraps a bitmap as a data address.
    private static func picture(_ dib: Data) -> (uri: String, width: Int, height: Int)? {
        let v = ByteView(dib)
        guard dib.count <= 48 << 20, let header = try? v.u32(0) else { return nil }
        if header == 12, let w = try? v.u16(4), let h = try? v.u16(6), let bits = try? v.u16(10), w > 0, h > 0 {
            return wrap(dib, offset: 12 + (bits <= 8 ? 3 << bits : 0), w, h, "bmp")
        }
        guard header >= 40, header < 1000, let w = try? v.u32(4), let raw = try? v.u32(8), let bits = try? v.u16(14), let compression = try? v.u32(16), let used = try? v.u32(32), w > 0, w < 32768 else { return nil }
        let h = abs(Int(Int32(truncatingIfNeeded: raw)))
        guard h > 0, h < 32768 else { return nil }
        let colors = bits <= 8 ? min(used == 0 ? 1 << bits : used, 256) : min(used, 256)
        let offset = header + colors * 4 + (compression == 3 && header == 40 ? 12 : 0)
        if compression == 4 || compression == 5, dib.count > offset { return ("data:image/\(compression == 4 ? "jpeg" : "png");base64," + dib.dropFirst(offset).base64EncodedString(), w, h) }
        return wrap(dib, offset: offset, w, h, "bmp")
    }
    private static func wrap(_ dib: Data, offset: Int, _ w: Int, _ h: Int, _ type: String) -> (uri: String, width: Int, height: Int) {
        var file = Data([0x42, 0x4D])
        file.append32(14 + dib.count); file.append32(0); file.append32(14 + offset); file.append(dib)
        return ("data:image/\(type);base64," + file.base64EncodedString(), w, h)
    }

    // MARK: WMF

    private static func wmf(_ v: ByteView) -> String? {
        let c = Canvas()
        var at = 0, box: (Double, Double, Double, Double)?, inch = 96.0
        if (try? v.u32(0)) == 0x9AC6CDD7 {
            guard let l = try? signed16(v.u16(6)), let t = try? signed16(v.u16(8)), let r = try? signed16(v.u16(10)), let b = try? signed16(v.u16(12)), let i = try? v.u16(14) else { return nil }
            if r != l, b != t { box = (l, t, r - l, b - t) }
            inch = Double(max(i, 1)); at = 22
        }
        at += 18
        // Logical units are kept as they are. The window decides the direction of the axes.
        c.s.mode = 8
        var window: (Double, Double, Double, Double)?
        func add(_ o: Object) { var i = 0; while c.objects[i] != nil, i < 65536 { i += 1 }; c.objects[i] = o }
        do {
            for _ in 0..<2_000_000 {
                guard at + 6 <= v.count else { break }
                let words = try v.u32(at), kind = try v.u16(at + 4), q = at + 6, size = words * 2
                guard words >= 3, kind != 0 else { break }
                func i(_ n: Int) throws -> Double { try signed16(v.u16(q + n * 2)) }
                func points(_ from: Int, _ n: Int) throws -> [(Double, Double)] { guard q + (from + n * 2) * 2 <= at + size else { throw FormatError.truncated }; return try (0..<n).map { (try i(from + $0 * 2), try i(from + $0 * 2 + 1)) } }
                switch kind {
                case 0x020B: c.s.windowX = try i(1); c.s.windowY = try i(0); c.s.viewX = c.s.windowX; c.s.viewY = c.s.windowY; if window == nil { window = (c.s.windowX, c.s.windowY, c.s.windowW, c.s.windowH) }
                case 0x020C:
                    let w = try i(1), h = try i(0)
                    if w != 0, h != 0 {
                        if let old = window, old.2 != 1, box == nil { c.s.viewW = old.2; c.s.viewH = old.3 } else { window = (c.s.windowX, c.s.windowY, w, h); c.s.viewW = w; c.s.viewH = h }
                        c.s.windowW = w; c.s.windowH = h
                    }
                case 0x020F: c.s.windowX += try i(1); c.s.windowY += try i(0)
                case 0x0102: c.s.opaque = try v.u16(q) == 2
                case 0x0106: c.s.winding = try v.u16(q) == 2
                case 0x0201: c.s.backColor = try color(v.u32(q))
                case 0x0209: c.s.textColor = try color(v.u32(q))
                case 0x012E: c.s.align = try v.u16(q)
                case 0x001E: c.save()
                case 0x0127: c.restore(Int(try i(0)))
                case 0x0214: c.s.x = try i(1); c.s.y = try i(0)
                case 0x0213: let x = try i(1), y = try i(0); c.draw(c.line([(c.s.x, c.s.y), (x, y)]), fill: false); c.s.x = x; c.s.y = y
                case 0x0324: c.draw(c.line(try points(1, v.u16(q)), close: true))
                case 0x0325: c.draw(c.line(try points(1, v.u16(q))), fill: false)
                case 0x0538:
                    let n = try v.u16(q); var from = 1 + n, d = ""
                    for k in 0..<n { let m = try v.u16(q + 2 + k * 2); d += c.line(try points(from, m), close: true); from += m * 2 }
                    c.draw(d)
                case 0x041B: c.draw(c.box(try i(3), try i(2), try i(1), try i(0)))
                case 0x061C: c.draw(c.roundBox(try i(5), try i(4), try i(3), try i(2), try i(1), try i(0)))
                case 0x0418: c.draw(c.ellipse(try i(3), try i(2), try i(1), try i(0)))
                case 0x0817, 0x081A, 0x0830:
                    let l = try i(7), t = try i(6), r = try i(5), b = try i(4), a = c.angles(l, t, r, b, try i(3), try i(2), try i(1), try i(0))
                    c.draw(c.arc(l, t, r, b, a.0, a.1) + (kind == 0x0817 ? "" : kind == 0x081A ? "L" + c.p((l + r) / 2, (t + b) / 2) + "Z" : "Z"), fill: kind != 0x0817)
                case 0x02FA: let style = try v.u16(q); add(.pen(color: style & 15 == 5 ? nil : try color(v.u32(q + 6)), width: abs(try i(1)), dash: style & 15, geometric: true))
                case 0x02FC: let style = try v.u16(q); add(.brush(color: style == 1 ? nil : try color(v.u32(q + 2))))
                case 0x02FB:
                    let name = try v.bytes(q + 18, max(min(32, size - 24), 0)).prefix { $0 != 0 }, charset = try v.u8(q + 13)
                    add(.font(height: try i(0), bold: try i(4) >= 600, italic: try v.u8(q + 10) != 0, underline: try v.u8(q + 11) != 0, strike: try v.u8(q + 12) != 0, turn: try i(2) / 10, name: TextDecoding.string(Data(name), codePage: codePage(charset)), symbol: charset == 2, charset: charset))
                case 0x00F7, 0x06FF: add(.other)
                case 0x01F9, 0x0142: add(.brush(color: "#808080"))
                case 0x012D: c.select(c.objects[try v.u16(q)])
                case 0x01F0: c.objects[try v.u16(q)] = nil
                case 0x0521:
                    let n = try v.u16(q), rest = q + 2 + (n + 1) / 2 * 2
                    c.text(TextDecoding.string(try v.bytes(q + 2, n), codePage: codePage(c.s.font.charset)), try signed16(v.u16(rest + 2)), try signed16(v.u16(rest)), width: nil)
                case 0x0A32:
                    let n = try v.u16(q + 4), options = try v.u16(q + 6)
                    var from = q + 8
                    if options & 6 != 0 {
                        if options & 2 != 0 { let r = try (0..<4).map { try signed16(v.u16(from + $0 * 2)) }; c.add("<path d=\"\(c.box(r[0], r[1], r[2], r[3]))\" fill=\"\(c.s.backColor)\"/>") }
                        from += 8
                    }
                    let text = TextDecoding.string(try v.bytes(from, n), codePage: codePage(c.s.font.charset)), dx = from + (n + 1) / 2 * 2
                    let width = dx + n * 2 <= at + size && n > 0 ? try (0..<n).reduce(0.0) { try $0 + signed16(v.u16(dx + $1 * 2)) } : nil
                    c.text(text, try i(1), try i(0), width: width)
                case 0x0416: c.clip(c.box(try i(3), try i(2), try i(1), try i(0)))
                case 0x061D: c.patternBlock(try v.u32(q), try i(5), try i(4), try i(3), try i(2))
                case 0x0F43: c.bitmap(try v.bytes(q + 22, max(size - 28, 0)), try i(10), try i(9), try i(8), try i(7), source: (try i(6), try i(5), try i(4), try i(3)), operation: try v.u32(q))
                case 0x0B41 where size > 60: c.bitmap(try v.bytes(q + 20, max(size - 26, 0)), try i(9), try i(8), try i(7), try i(6), source: (try i(5), try i(4), try i(3), try i(2)), operation: try v.u32(q))
                case 0x0940 where size > 60: c.bitmap(try v.bytes(q + 16, max(size - 22, 0)), try i(7), try i(6), try i(5), try i(4), source: (try i(3), try i(2), try i(5), try i(4)), operation: try v.u32(q))
                default: break
                }
                let hair = abs((box ?? window ?? (0, 0, 1000, 0)).2) / 800
                c.hair = hair
                at += size
            }
        } catch { /* What was drawn before the damage is still worth showing. */ }
        guard let b = box ?? window else { return nil }
        // A negative window means the axis points the other way, which only the window knows.
        let signs = window ?? b, flipX = signs.2 < 0, flipY = signs.3 < 0, width = abs(b.2), height = abs(b.3)
        let left = min(b.0, b.0 + b.2), top = min(b.1, b.1 + b.3)
        guard let svg = c.document(flipX ? -left - width : left, flipY ? -top - height : top, width, height, width: width / inch * 72, height: height / inch * 72) else { return nil }
        guard flipX || flipY, let open = svg.firstIndex(of: ">") else { return svg }
        return String(svg[...open]) + "<g transform=\"scale(\(flipX ? -1 : 1) \(flipY ? -1 : 1))\">" + svg[svg.index(after: open)...].dropLast(6) + "</g></svg>"
    }
    private static func codePage(_ charset: Int) -> Int { [128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250][charset] ?? 1252 }

    // MARK: EMF

    private static func emf(_ v: ByteView) -> String? {
        let c = Canvas()
        c.isEMF = true
        guard let frame = try? (0..<4).map({ try signed32(v.u32(24 + $0 * 4)) }), let deviceW = try? signed32(v.u32(72)), let deviceH = try? signed32(v.u32(76)), let mmW = try? signed32(v.u32(80)), let mmH = try? signed32(v.u32(84)), deviceW > 0, deviceH > 0, mmW > 0, mmH > 0 else { return nil }
        let kx = deviceW / mmW / 100, ky = deviceH / mmH / 100
        let view = (frame[0] * kx, frame[1] * ky, (frame[2] - frame[0]) * kx, (frame[3] - frame[1]) * ky)
        c.deviceMM = mmW / deviceW
        c.hair = max(abs(view.2) / 900, 0.1)
        var at = 0
        do {
            loop: for _ in 0..<2_000_000 {
                guard at + 8 <= v.count else { break }
                let kind = try v.u32(at), size = try v.u32(at + 4), q = at + 8
                guard size >= 8 else { break }
                func i(_ n: Int) throws -> Double { try signed32(v.u32(q + n * 4)) }
                func f(_ n: Int) throws -> Double { let x = Double(Float(bitPattern: UInt32(truncatingIfNeeded: try v.u32(q + n * 4)))); return x.isFinite ? x : 0 }
                func points(_ from: Int, _ n: Int, short: Bool) throws -> [(Double, Double)] {
                    guard n >= 0, from + n * (short ? 4 : 8) <= at + size else { throw FormatError.truncated }
                    return try (0..<n).map { short ? (try signed16(v.u16(from + $0 * 4)), try signed16(v.u16(from + $0 * 4 + 2))) : (try signed32(v.u32(from + $0 * 8)), try signed32(v.u32(from + $0 * 8 + 4))) }
                }
                /// Points of the simple poly records, after bounds and count.
                func list(_ short: Bool) throws -> [(Double, Double)] { try points(q + 20, v.u32(q + 16), short: short) }
                func dib(_ n: Int) throws -> Data {
                    let headerAt = try v.u32(q + n * 4), headerSize = try v.u32(q + n * 4 + 4), bitsAt = try v.u32(q + n * 4 + 8), bitsSize = try v.u32(q + n * 4 + 12)
                    guard headerSize > 0 else { return Data() }
                    return try v.bytes(at + headerAt, headerSize) + v.bytes(at + bitsAt, bitsSize)
                }
                switch kind {
                case 14: break loop
                case 2, 85: c.draw(c.curve(try list(kind == 85)), fill: false)
                case 3, 86: c.draw(c.line(try list(kind == 86), close: true))
                case 4, 87: c.draw(c.line(try list(kind == 87)), fill: false)
                case 5, 88: let p = try list(kind == 88); c.draw(c.here() + c.curve(p, from: false), fill: false); if let l = p.last { c.s.x = l.0; c.s.y = l.1 }
                case 6, 89: let p = try list(kind == 89); c.draw(c.here() + c.line(p, from: false), fill: false); if let l = p.last { c.s.x = l.0; c.s.y = l.1 }
                case 7, 8, 90, 91:
                    let n = try v.u32(q + 16); var from = q + 24 + n * 4, d = ""
                    guard n < 1_000_000, from <= at + size else { throw FormatError.truncated }
                    let short = kind >= 90, closed = kind == 8 || kind == 91
                    for k in 0..<n { let m = try v.u32(q + 24 + k * 4); d += c.line(try points(from, m, short: short), close: closed); from += m * (short ? 4 : 8) }
                    c.draw(d, fill: closed)
                case 9: c.s.windowW = try i(0); c.s.windowH = try i(1)
                case 10: c.s.windowX = try i(0); c.s.windowY = try i(1)
                case 11: c.s.viewW = try i(0); c.s.viewH = try i(1)
                case 12: c.s.viewX = try i(0); c.s.viewY = try i(1)
                case 17: c.s.mode = try v.u32(q)
                case 18: c.s.opaque = try v.u32(q) == 2
                case 19: c.s.winding = try v.u32(q) == 2
                case 22: c.s.align = try v.u32(q)
                case 24: c.s.textColor = try color(v.u32(q))
                case 25: c.s.backColor = try color(v.u32(q))
                case 27: c.s.x = try i(0); c.s.y = try i(1); if c.inPath { c.path = (c.path ?? "") + "M" + c.p(c.s.x, c.s.y) }
                case 30: c.clip(c.box(try i(0), try i(1), try i(2), try i(3)))
                case 33: c.save()
                case 34: c.restore(Int(try i(0)))
                case 35: c.s.world = Matrix(a: try f(0), b: try f(1), c: try f(2), d: try f(3), e: try f(4), f: try f(5))
                case 36:
                    let m = Matrix(a: try f(0), b: try f(1), c: try f(2), d: try f(3), e: try f(4), f: try f(5))
                    switch try v.u32(q + 24) { case 1: c.s.world = Matrix(); case 2: c.s.world = m.then(c.s.world); case 3: c.s.world = c.s.world.then(m); case 4: c.s.world = m; default: break }
                case 37:
                    let id = try v.u32(q)
                    if id & 0x8000_0000 != 0 {
                        switch id & 0xFF {
                        case 0: c.s.brush = "#ffffff"; case 1: c.s.brush = "#c0c0c0"; case 2: c.s.brush = "#808080"; case 3: c.s.brush = "#404040"; case 4: c.s.brush = "#000000"; case 5: c.s.brush = nil
                        case 6: c.s.pen = ("#ffffff", 0, 0, false); case 7: c.s.pen = ("#000000", 0, 0, false); case 8: c.s.pen = (nil, 0, 0, false)
                        case 10...17: c.select(.font(height: 13, bold: false, italic: false, underline: false, strike: false, turn: 0, name: "Arial", symbol: false, charset: 0))
                        default: break
                        }
                    } else { c.select(c.objects[id]) }
                case 38: let style = try v.u32(q + 4) & 15; c.objects[try v.u32(q)] = .pen(color: style == 5 ? nil : try color(v.u32(q + 16)), width: try i(2), dash: style, geometric: true)
                case 95:
                    let style = try v.u32(q + 20), brush = try v.u32(q + 28)
                    c.objects[try v.u32(q)] = .pen(color: style & 15 == 5 || brush == 1 ? nil : try color(v.u32(q + 32)), width: style & 0x10000 != 0 ? Double(try v.u32(q + 24)) : 0, dash: style & 15, geometric: style & 0x10000 != 0)
                case 39: c.objects[try v.u32(q)] = .brush(color: try v.u32(q + 4) == 1 ? nil : try color(v.u32(q + 8)))
                case 93, 94: c.objects[try v.u32(q)] = .brush(color: "#808080")
                case 40: c.objects[try v.u32(q)] = nil
                case 82:
                    let name = TextDecoding.utf16(try v.bytes(q + 32, min(64, max(size - 40, 0))), bigEndian: false).prefix { $0 != "\0" }, charset = try v.u8(q + 27)
                    c.objects[try v.u32(q)] = .font(height: try i(1), bold: try i(5) >= 600, italic: try v.u8(q + 24) != 0, underline: try v.u8(q + 25) != 0, strike: try v.u8(q + 26) != 0, turn: try i(3) / 10, name: String(name), symbol: charset == 2, charset: charset)
                case 42: c.draw(c.ellipse(try i(0), try i(1), try i(2), try i(3)))
                case 43: c.draw(c.box(try i(0), try i(1), try i(2), try i(3)))
                case 44: c.draw(c.roundBox(try i(0), try i(1), try i(2), try i(3), try i(4), try i(5)))
                case 45, 46, 47, 55:
                    let l = try i(0), t = try i(1), r = try i(2), b = try i(3), a = c.angles(l, t, r, b, try i(4), try i(5), try i(6), try i(7))
                    if kind == 55 { c.draw(c.here() + c.arc(l, t, r, b, a.0, a.1, start: false), fill: false); c.s.x = (l + r) / 2 + (r - l) / 2 * cos(a.0 + a.1); c.s.y = (t + b) / 2 + (b - t) / 2 * sin(a.0 + a.1) }
                    else { c.draw(c.arc(l, t, r, b, a.0, a.1) + (kind == 45 ? "" : kind == 47 ? "L" + c.p((l + r) / 2, (t + b) / 2) + "Z" : "Z"), fill: kind != 45) }
                case 54: let x = try i(0), y = try i(1); c.draw(c.here() + "L" + c.p(x, y), fill: false); c.s.x = x; c.s.y = y
                case 59: c.inPath = true; c.path = ""
                case 60: c.inPath = false
                case 61: if c.inPath, c.path?.isEmpty == false { c.path? += "Z" }
                case 68: c.inPath = false; c.path = nil
                case 62, 63, 64: c.inPath = false; if let d = c.path { c.draw(d, fill: kind != 64, stroke: kind != 62) }; c.path = nil
                case 67: c.inPath = false; if let d = c.path, !d.isEmpty { c.clip(d, within: try v.u32(q) != 5) }; c.path = nil
                case 75:
                    let bytes = try v.u32(q), mode = try v.u32(q + 4)
                    if bytes < 32 { if mode == 5 { c.s.clip = "" }; break }
                    let n = min(try v.u32(q + 16), 2000)
                    var d = ""
                    // Regions are already in device units.
                    for k in 0..<n { let r = try (0..<4).map { try signed32(v.u32(q + 40 + k * 16 + $0 * 4)) }; d += "M\(HTML.n(r[0])) \(HTML.n(r[1]))H\(HTML.n(r[2]))V\(HTML.n(r[3]))H\(HTML.n(r[0]))Z" }
                    if mode == 5 || mode == 1 { c.clip(d.isEmpty ? "M0 0Z" : d, within: mode == 1) }
                case 76, 77:
                    let operation = try v.u32(q + 32), image = try dib(19)
                    if image.isEmpty { c.patternBlock(operation, try i(4), try i(5), try i(6), try i(7)) } else { c.bitmap(image, try i(4), try i(5), try i(6), try i(7), source: kind == 77 ? (try i(9), try i(10), try i(23), try i(24)) : (try i(9), try i(10), try i(6), try i(7)), operation: operation) }
                case 78: let image = try dib(19); if !image.isEmpty { c.bitmap(image, try i(4), try i(5), try i(6), try i(7), source: (try i(9), try i(10), try i(6), try i(7)), operation: 0xCC0020) }
                case 80: c.bitmap(try dib(10), try i(4), try i(5), try i(8), try i(9), source: (try i(6), try i(7), try i(8), try i(9)), operation: 0xCC0020)
                case 81: c.bitmap(try dib(10), try i(4), try i(5), try i(16), try i(17), source: (try i(6), try i(7), try i(8), try i(9)), operation: try v.u32(q + 60))
                case 114: c.bitmap(try dib(19), try i(4), try i(5), try i(6), try i(7), source: (try i(9), try i(10), try i(23), try i(24)), operation: 0xCC0020, alpha: Double(try v.u32(q + 32) >> 16 & 255) / 255)
                case 83, 84:
                    let n = try v.u32(q + 36), text = try v.u32(q + 40), options = try v.u32(q + 44), dx = try v.u32(q + 64)
                    guard n < 100_000 else { throw FormatError.truncated }
                    if options & 2 != 0 { c.add("<path d=\"\(c.box(try i(12), try i(13), try i(14), try i(15)))\" fill=\"\(c.s.backColor)\"/>") }
                    // Glyph numbers mean nothing without the font they came from.
                    guard n > 0, options & 0x10 == 0 else { break }
                    let raw = try v.bytes(at + text, kind == 84 ? n * 2 : n), width = dx > 0 && dx + n * 4 <= size ? try (0..<n).reduce(0.0) { try $0 + signed32(v.u32(at + dx + $1 * 4 * (options & 0x2000 != 0 ? 2 : 1))) } : nil
                    c.text(kind == 84 ? TextDecoding.utf16(raw, bigEndian: false) : TextDecoding.string(raw, codePage: codePage(c.s.font.charset)), try i(7), try i(8), width: width)
                default: break
                }
                at += size
            }
        } catch { /* What was drawn before the damage is still worth showing. */ }
        return c.document(view.0, view.1, view.2, view.3, width: (frame[2] - frame[0]) / 2540 * 72, height: (frame[3] - frame[1]) / 2540 * 72)
    }
}
