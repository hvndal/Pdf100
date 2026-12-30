import Foundation

/// Standard PDF annotations with drawings of their own, so every reader shows them the same way.
public final class AnnotationWriter {
    public enum Shape: Sendable { case rectangle, ellipse, line, arrow }
    public enum Kind {
        /// Areas of text, each a rectangle in page space.
        case highlight([ContentRect]), underline([ContentRect]), strikeout([ContentRect])
        /// Points in page space with a pen width for each stroke.
        case ink([(points: [ContentPoint], width: Double)])
        case shape(Shape, from: ContentPoint, to: ContentPoint, lineWidth: Double, filled: Bool)
        case note(String)
        case text(String, size: Double, style: ContentStyle)
    }
    public let document: QPDFDocument
    private let setter: TextSetter
    public init(_ document: QPDFDocument, setter: TextSetter) { self.document = document; self.setter = setter }

    /// - Parameters:
    ///   - rect: In page space. Used by notes and text; the others work out their own.
    ///   - angle: Degrees counterclockwise as seen in page space, for text.
    public func add(_ kind: Kind, page index: Int, rect: ContentRect, color: [Double], opacity: Double, angle: Double = 0, id: String, date: Date = Date()) throws {
        let page = document.page(index), a = document.newDictionary()
        a["/Type"] = document.newName("Annot")
        a["/F"] = document.newInt(4)
        a["/P"] = page
        a["/C"] = document.newArray(numbers: color)
        a["/CA"] = document.newReal(opacity)
        a["/NM"] = document.newString(id)
        a["/M"] = document.newString(PDFDate.text(date))
        a["/CreationDate"] = document.newString(PDFDate.text(date))
        func set(_ type: String, _ r: ContentRect) { a["/Subtype"] = document.newName(type); a["/Rect"] = document.newArray(numbers: r.numbers) }
        func quads(_ list: [ContentRect]) {
            // Corners in the order all readers expect: top left, top right, bottom left, bottom right, for text that runs along the page's upright direction.
            let turn = PageGeometry(page: page).rotation
            a["/QuadPoints"] = document.newArray(numbers: list.flatMap { r -> [Double] in
                switch turn {
                case 90: [r.left, r.bottom, r.left, r.top, r.right, r.bottom, r.right, r.top]
                case 180: [r.right, r.bottom, r.left, r.bottom, r.right, r.top, r.left, r.top]
                case 270: [r.right, r.top, r.right, r.bottom, r.left, r.top, r.left, r.bottom]
                default: [r.left, r.top, r.right, r.top, r.left, r.bottom, r.right, r.bottom]
                }
            })
        }
        func border(_ w: Double) { a["/BS"] = document.newDictionary(["/W": document.newReal(w), "/S": document.newName("S")]) }
        switch kind {
        case let .highlight(list): set("Highlight", list.reduce(.none) { $0.union($1) }); quads(list)
        case let .underline(list): set("Underline", list.reduce(.none) { $0.union($1) }); quads(list)
        case let .strikeout(list): set("StrikeOut", list.reduce(.none) { $0.union($1) }); quads(list)
        case let .ink(strokes):
            var box = ContentRect.none
            for s in strokes { box = box.union(ContentRect(around: s.points).inset(-s.width - 1)) }
            set("Ink", box)
            a["/InkList"] = document.newArray(strokes.map { s in document.newArray(numbers: s.points.flatMap { [$0.x, $0.y] }) })
            border(strokes.map(\.width).max() ?? 1)
        case let .shape(shape, from, to, width, filled):
            let box = ContentRect(around: [from, to])
            switch shape {
            case .rectangle, .ellipse:
                set(shape == .rectangle ? "Square" : "Circle", box)
                if filled { a["/IC"] = document.newArray(numbers: color) }
            case .line, .arrow:
                set("Line", box.inset(-(8 + width * 3)))
                a["/L"] = document.newArray(numbers: [from.x, from.y, to.x, to.y])
                if shape == .arrow { a["/LE"] = document.newArray([document.newName("None"), document.newName("ClosedArrow")]); a["/IC"] = document.newArray(numbers: color) }
            }
            border(filled && (shape == .rectangle || shape == .ellipse) ? 0 : width)
        case let .note(text):
            set("Text", rect)
            a["/Contents"] = document.newString(text)
            a["/Name"] = document.newName("Comment")
            // Notes keep their size and stay upright while the page zooms and turns.
            a["/F"] = document.newInt(4 | 8 | 16)
        case let .text(text, size, style):
            var r = rect
            let turn = angle * .pi / 180
            if angle != 0 {
                let w = rect.width / 2, h = rect.height / 2
                r = ContentRect(around: [(-w, -h), (w, -h), (w, h), (-w, h)].map { ContentPoint(rect.midX + $0.0 * cos(turn) - $0.1 * sin(turn), rect.midY + $0.0 * sin(turn) + $0.1 * cos(turn)) })
            }
            set("FreeText", r)
            a["/Contents"] = document.newString(text)
            let c = color.map(PDFNumber.text).joined(separator: " ") + " rg"
            let font = style.isFixedPitch ? "Cour" : style.isSerif ? "TiRo" : style.isBold ? "HeBo" : "Helv"
            a["/DA"] = document.newBytes(Data("\(c) /\(font) \(PDFNumber.text(size)) Tf".utf8))
            a["/C"] = nil
            border(0)
            setter.reset()
            var content = "q \(c)\(opacity < 1 ? " /GS0 gs" : "") BT\n", y = rect.height
            let f = try setter.standardFont(style).font, up = f.ascent, step = 1.2 * size
            y -= up * size + (1.2 - up + f.descent) * size / 2
            var last = 0.0
            for l in try setter.wrap(text, style: style, size: size, width: max(rect.width, size)) { content += Draw.n(0, y - last) + " Td " + setter.syntax(l, size: size) + "\n"; last = y; y -= step }
            let resources = setter.resources()
            if opacity < 1 { resources["/ExtGState"] = try document.parse("<< /GS0 << /ca \(PDFNumber.text(opacity)) /CA \(PDFNumber.text(opacity)) >> >>") }
            let m = PDFMatrix(1, 0, 0, 1, -rect.width / 2, -rect.height / 2).then(PDFMatrix(cos(turn), sin(turn), -sin(turn), cos(turn), 0, 0))
            a["/AP"] = document.newDictionary(["/N": Draw.form(document, content + "ET Q", box: ContentRect(left: 0, bottom: 0, right: rect.width, top: rect.height), matrix: m, resources: resources)])
            setter.reset()
        }
        if a["/AP"] == nil, let drawing = AnnotationDrawing.build(a, document) { a["/AP"] = document.newDictionary(["/N": drawing]) }
        let list = document.newArray()
        for x in page["/Annots"]?.array ?? [] { list.append(x) }
        list.append(document.makeIndirect(a))
        page["/Annots"] = list
    }
}

public enum PDFDate {
    /// For example "D:20260131093000Z".
    public static func text(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "'D:'yyyyMMddHHmmss'Z'"
        return f.string(from: d)
    }
    public static func date(_ s: String) -> Date? {
        var digits = s.hasPrefix("D:") ? String(s.dropFirst(2)) : s, offset = 0
        if let i = digits.firstIndex(where: { "+-Z".contains($0) }) {
            let sign = digits[i] == "-" ? -1 : 1, zone = digits[digits.index(after: i)...].filter(\.isNumber)
            offset = sign * ((Int(zone.prefix(2)) ?? 0) * 3600 + (Int(zone.dropFirst(2).prefix(2)) ?? 0) * 60)
            digits = String(digits[..<i])
        }
        guard digits.count >= 4, digits.allSatisfy(\.isNumber) else { return nil }
        digits += "00000101000000".dropFirst(digits.count)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyyMMddHHmmss"
        return f.date(from: String(digits.prefix(14)))?.addingTimeInterval(-Double(offset))
    }
}

/// Draws annotations that come without a drawing.
public enum AnnotationDrawing {
    /// Nil if this kind has nothing to draw, or can't be drawn from its properties alone.
    public static func build(_ a: PDFObject, _ d: QPDFDocument) -> PDFObject? {
        guard let rect = ContentRect(a["/Rect"]?.numbers), let type = a["/Subtype"]?.name else { return nil }
        let color = a["/C"]?.numbers ?? [], opacity = a["/CA"]?.double ?? 1
        let width = a["/BS"]?["/W"]?.double ?? { let b = a["/Border"]?.array; return (b?.count ?? 0) >= 3 ? b?[2].double : nil }() ?? 1
        var out = "", multiply = false
        let stroke = Draw.color(color, stroke: true) ?? "0 G"
        func n(_ v: Double...) -> String { v.map(PDFNumber.text).joined(separator: " ") }
        var quads: [[ContentPoint]] = []
        if let q = a["/QuadPoints"]?.numbers { for i in stride(from: 0, to: q.count - 7, by: 8) { quads.append((0..<4).map { ContentPoint(q[i + $0 * 2], q[i + $0 * 2 + 1]) }) } }
        switch type {
        case "/Highlight":
            guard !quads.isEmpty else { return nil }
            multiply = true
            out = (Draw.color(color, stroke: false) ?? "1 0.9 0.2 rg") + "\n"
            for q in quads { out += "\(n(q[0].x, q[0].y)) m \(n(q[1].x, q[1].y)) l \(n(q[3].x, q[3].y)) l \(n(q[2].x, q[2].y)) l h f\n" }
        case "/Underline", "/StrikeOut", "/Squiggly":
            guard !quads.isEmpty else { return nil }
            out = stroke + "\n"
            for q in quads {
                let tall = hypot(q[0].x - q[2].x, q[0].y - q[2].y), t = type == "/StrikeOut" ? 0.46 : 0.06
                func up(_ low: ContentPoint, _ high: ContentPoint) -> ContentPoint { ContentPoint(low.x + (high.x - low.x) * t, low.y + (high.y - low.y) * t) }
                let p = up(q[2], q[0]), r = up(q[3], q[1])
                out += "\(n(max(0.8, tall * 0.07))) w \(n(p.x, p.y)) m \(n(r.x, r.y)) l S\n"
            }
        case "/Ink":
            let strokes = (a["/InkList"]?.array ?? []).compactMap(\.numbers)
            guard !strokes.isEmpty else { return nil }
            out = "\(stroke) \(n(width)) w 1 J 1 j\n"
            for s in strokes { out += InkPath.smooth(stride(from: 0, to: s.count - 1, by: 2).map { ContentPoint(s[$0], s[$0 + 1]) }) + " S\n" }
        case "/Square", "/Circle":
            let r = rect.inset(width / 2)
            guard r.right > r.left, r.top > r.bottom else { return nil }
            let fill = Draw.color(a["/IC"]?.numbers, stroke: false)
            guard fill != nil || width > 0 else { return nil }
            out = [fill, width > 0 ? "\(stroke) \(n(width)) w" : nil].compactMap { $0 }.joined(separator: " ") + "\n"
            out += type == "/Square" ? "\(n(r.left, r.bottom, r.width, r.height)) re" : Draw.ellipse(r)
            out += fill != nil && width > 0 ? " B" : fill != nil ? " f" : " S"
        case "/Line":
            guard let l = a["/L"]?.numbers, l.count == 4 else { return nil }
            let ends = (a["/LE"]?.array ?? []).map { $0.name ?? "" }
            var from = ContentPoint(l[0], l[1]), to = ContentPoint(l[2], l[3])
            let length = max(1e-6, hypot(to.x - from.x, to.y - from.y)), ux = (to.x - from.x) / length, uy = (to.y - from.y) / length
            let head = min(6 + width * 3, length * 0.6)
            var tips = ""
            func tip(_ p: ContentPoint, _ s: Double) {
                let b = ContentPoint(p.x - ux * head * s, p.y - uy * head * s), h = head * 0.45
                tips += "\(n(p.x, p.y)) m \(n(b.x - uy * h, b.y + ux * h)) l \(n(b.x + uy * h, b.y - ux * h)) l h f\n"
            }
            // The line stops inside the head so its square end doesn't show past the tip.
            if ends.count > 1, ends[1].hasSuffix("Arrow") { tip(to, 1); to = ContentPoint(to.x - ux * head * 0.6, to.y - uy * head * 0.6) }
            if let e = ends.first, e.hasSuffix("Arrow") { tip(from, -1); from = ContentPoint(from.x + ux * head * 0.6, from.y + uy * head * 0.6) }
            out = "\(stroke) \(Draw.color(color, stroke: false) ?? "0 g") \(n(width)) w \(n(from.x, from.y)) m \(n(to.x, to.y)) l S\n" + tips
        case "/Text":
            // A speech bubble.
            let r = rect.inset(1), x = r.left, y = r.bottom, w = r.width, h = r.height
            out = "\(Draw.color(color, stroke: false) ?? "1 0.9 0.2 rg") 0.2 G 1 w 1 j \(n(x, y + h * 0.28)) m \(n(x, y + h)) l \(n(x + w, y + h)) l \(n(x + w, y + h * 0.28)) l \(n(x + w * 0.45, y + h * 0.28)) l \(n(x + w * 0.2, y)) l \(n(x + w * 0.22, y + h * 0.28)) l h B\n"
            for k in [0.8, 0.64, 0.48] { out += "\(n(x + w * 0.18, y + h * k)) m \(n(x + w * 0.82, y + h * k)) l S\n" }
        default: return nil
        }
        let state = d.newDictionary(["/ca": d.newReal(opacity), "/CA": d.newReal(opacity)])
        if multiply { state["/BM"] = d.newName("Multiply") }
        let resources = d.newDictionary(["/ExtGState": d.newDictionary(["/GS0": state])])
        let form = Draw.form(d, "q /GS0 gs " + out + "\nQ", box: rect, resources: resources)
        if multiply { form["/Group"] = d.newDictionary(["/S": d.newName("Transparency")]) }
        return form
    }
}

/// Smooth lines through hand drawn points.
public enum InkPath {
    /// Path operators for a curve through all points, without the painting operator.
    public static func smooth(_ p: [ContentPoint]) -> String {
        guard let first = p.first else { return "" }
        var out = Draw.n(first.x, first.y) + " m"
        if p.count == 1 { return out + " " + Draw.n(first.x + 0.01, first.y) + " l" }
        for (a, b, c) in segments(p) { out += " " + Draw.n(a.x, a.y, b.x, b.y, c.x, c.y) + " c" }
        return out
    }
    /// Cubic pieces of a Catmull-Rom curve: two control points and an end for each step.
    public static func segments(_ p: [ContentPoint]) -> [(ContentPoint, ContentPoint, ContentPoint)] {
        guard p.count > 1 else { return [] }
        return (0..<(p.count - 1)).map { i in
            let a = p[max(0, i - 1)], b = p[i], c = p[i + 1], d = p[min(p.count - 1, i + 2)]
            return (ContentPoint(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6), ContentPoint(c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6), c)
        }
    }

    /// The outline of a pen stroke that gets thinner where the hand moved fast and tapers at its ends. Points must be spaced as they were sampled.
    /// Returns closed polygons that together cover the stroke; fill them as one path with the nonzero rule.
    public static func outline(_ raw: [ContentPoint], width: Double) -> [ContentPoint] {
        var p: [ContentPoint] = []
        for q in raw where p.last.map({ hypot($0.x - q.x, $0.y - q.y) > 0.05 }) ?? true { p.append(q) }
        guard let first = p.first else { return [] }
        guard p.count > 1 else { return (0..<16).map { let a = Double($0) * .pi / 8; return ContentPoint(first.x + cos(a) * width * 0.6, first.y + sin(a) * width * 0.6) } }
        let steps = zip(p, p.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let typical = max(steps.sorted()[steps.count / 2], 0.1)
        // Speed at each point, evened out so the width never jumps.
        var speed = p.indices.map { i in ((i > 0 ? steps[i - 1] : steps[0]) + (i < steps.count ? steps[i] : steps[steps.count - 1])) / 2 / typical }
        for _ in 0..<3 { speed = speed.indices.map { (speed[max(0, $0 - 1)] + 2 * speed[$0] + speed[min(speed.count - 1, $0 + 1)]) / 4 } }
        var line: [(ContentPoint, Double)] = [(p[0], half(speed[0], width))]
        for (i, s) in segments(p).enumerated() {
            let a = p[i], n = max(2, min(24, Int(steps[i] / 1.2) + 1))
            for k in 1...n {
                let t = Double(k) / Double(n), u = 1 - t
                let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
                let q = ContentPoint(w0 * a.x + w1 * s.0.x + w2 * s.1.x + w3 * s.2.x, w0 * a.y + w1 * s.0.y + w2 * s.1.y + w3 * s.2.y)
                line.append((q, half(speed[i] * u + speed[i + 1] * t, width)))
            }
        }
        // Points spaced evenly were smoothed before, so they say nothing about speed and the line keeps one width.
        let isEven = (steps.max() ?? 0) < (steps.min() ?? 0) * 1.6 || steps.count < 3
        let total = steps.reduce(0, +), taper = isEven ? 0 : min(width * 2.5, total / 3)
        var along = 0.0, left: [ContentPoint] = [], right: [ContentPoint] = []
        for i in line.indices {
            let (q, h) = line[i]
            if i > 0 { along += hypot(q.x - line[i - 1].0.x, q.y - line[i - 1].0.y) }
            let a = line[max(0, i - 1)].0, b = line[min(line.count - 1, i + 1)].0
            let length = max(1e-9, hypot(b.x - a.x, b.y - a.y)), nx = -(b.y - a.y) / length, ny = (b.x - a.x) / length
            let near = taper > 0 ? min(1, 0.35 + 0.65 * min(along, max(0, total - along)) / taper) : 1
            left.append(ContentPoint(q.x + nx * h * near, q.y + ny * h * near))
            right.append(ContentPoint(q.x - nx * h * near, q.y - ny * h * near))
        }
        func cap(_ c: ContentPoint, _ from: ContentPoint) -> [ContentPoint] {
            let r = hypot(from.x - c.x, from.y - c.y), a = atan2(from.y - c.y, from.x - c.x)
            return (1..<6).map { let t = a - Double($0) * .pi / 6; return ContentPoint(c.x + cos(t) * r, c.y + sin(t) * r) }
        }
        return left + cap(line[line.count - 1].0, left[left.count - 1]) + right.reversed() + cap(line[0].0, right[0])
    }
    private static func half(_ speed: Double, _ width: Double) -> Double { width / 2 * min(1.3, max(0.55, 1.35 - 0.35 * speed)) }
}
