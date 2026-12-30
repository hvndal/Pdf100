import Foundation

public struct ContentPoint: Equatable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// An upright rectangle in page space.
public struct ContentRect: Equatable, Sendable {
    public var left, bottom, right, top: Double
    public init(left: Double, bottom: Double, right: Double, top: Double) { self.left = left; self.bottom = bottom; self.right = right; self.top = top }
    /// From [left, bottom, right, top] in any order.
    public init?(_ n: [Double]?) {
        guard let n, n.count == 4 else { return nil }
        self.init(left: min(n[0], n[2]), bottom: min(n[1], n[3]), right: max(n[0], n[2]), top: max(n[1], n[3]))
    }
    public init(around points: [ContentPoint]) {
        var r = ContentRect.none
        for p in points { r.add(p) }
        self = r
    }
    public static let none = ContentRect(left: .infinity, bottom: .infinity, right: -.infinity, top: -.infinity)
    public var isEmpty: Bool { left > right || bottom > top }
    public var width: Double { max(0, right - left) }
    public var height: Double { max(0, top - bottom) }
    public var midX: Double { (left + right) / 2 }
    public var midY: Double { (bottom + top) / 2 }
    public var area: Double { width * height }
    public var numbers: [Double] { [left, bottom, right, top] }
    public var corners: [ContentPoint] { [.init(left, bottom), .init(right, bottom), .init(right, top), .init(left, top)] }
    public mutating func add(_ p: ContentPoint) { left = min(left, p.x); right = max(right, p.x); bottom = min(bottom, p.y); top = max(top, p.y) }
    public func union(_ o: ContentRect) -> ContentRect { o.isEmpty ? self : isEmpty ? o : ContentRect(left: min(left, o.left), bottom: min(bottom, o.bottom), right: max(right, o.right), top: max(top, o.top)) }
    public func intersection(_ o: ContentRect) -> ContentRect { ContentRect(left: max(left, o.left), bottom: max(bottom, o.bottom), right: min(right, o.right), top: min(top, o.top)) }
    /// True if they share an area, not just an edge.
    public func overlaps(_ o: ContentRect) -> Bool { left < o.right && o.left < right && bottom < o.top && o.bottom < top }
    public func contains(_ o: ContentRect) -> Bool { left <= o.left && right >= o.right && bottom <= o.bottom && top >= o.top }
    public func contains(_ p: ContentPoint) -> Bool { p.x >= left && p.x <= right && p.y >= bottom && p.y <= top }
    public func inset(_ d: Double) -> ContentRect { ContentRect(left: left + d, bottom: bottom + d, right: right - d, top: top - d) }
    public func mapped(_ m: PDFMatrix) -> ContentRect { ContentRect(around: corners.map(m.point)) }
}

extension PDFMatrix {
    public func point(_ p: ContentPoint) -> ContentPoint { ContentPoint(a * p.x + c * p.y + e, b * p.x + d * p.y + f) }
    public init?(_ n: [Double]?) { guard let n, n.count == 6 else { return nil }; self.init(n[0], n[1], n[2], n[3], n[4], n[5]) }
    /// How much lengths along x and y grow.
    public var scaleX: Double { (a * a + b * b).squareRoot() }
    public var scaleY: Double { (c * c + d * d).squareRoot() }
    public var determinant: Double { a * d - b * c }
    /// The way back, or nil if this flattens everything to a line.
    public var reversed: PDFMatrix? { abs(determinant) > 1e-12 ? inverse : nil }
}

/// One stream being run: the page itself, or one use of a form inside it.
public final class ContentScope {
    public let bytes: [UInt8]
    public let operators: [ContentOperator]
    public let resources: PDFObject?
    /// The form this scope runs, or nil for the page.
    public let form: PDFObject?
    public let parent: Int?
    public let parentOperator: Int
    public let index: Int
    /// New text for an operator, by its position. Empty text deletes it.
    public var edits: [Int: String] = [:]
    fileprivate var added: [(category: String, name: String, object: PDFObject)] = []

    fileprivate init(bytes: [UInt8], operators: [ContentOperator], resources: PDFObject?, form: PDFObject?, parent: Int?, parentOperator: Int, index: Int) {
        self.bytes = bytes; self.operators = operators; self.resources = resources; self.form = form
        self.parent = parent; self.parentOperator = parentOperator; self.index = index
    }
    /// Makes an object available to this stream and returns its name.
    public func add(_ object: PDFObject, category: String, prefix: String) -> String {
        if let old = added.first(where: { $0.category == category && $0.object.isIndirect && $0.object.objectID == object.objectID }) { return old.name }
        let group = resources?[category]
        var n = 0
        while group?.has("/\(prefix)\(n)") == true || added.contains(where: { $0.category == category && $0.name == "/\(prefix)\(n)" }) { n += 1 }
        added.append((category, "/\(prefix)\(n)", object))
        return "/\(prefix)\(n)"
    }
    fileprivate func edited() -> [UInt8] {
        var out: [UInt8] = [], at = 0
        out.reserveCapacity(bytes.count + 256)
        for i in edits.keys.sorted() {
            let r = operators[i].range
            guard r.lowerBound >= at else { continue }
            out += bytes[at..<r.lowerBound]
            out += Array((" " + (edits[i] ?? "") + "\n").utf8)
            at = r.upperBound
        }
        return out + bytes[at...]
    }
}

/// One character drawn on the page.
public struct ContentGlyph {
    public var text: String?
    public let code: ContentFont.Code
    public let font: ContentFont
    /// From glyph space, where the font size is 1 and the baseline is y = 0, to page space.
    public let matrix: PDFMatrix
    /// Advance without character spacing, in glyph space.
    public let width: Double
    /// Index into `PageContent.shows`.
    public let show: Int
    /// Which element of the show operator's array, and which code inside it.
    public let part, position: Int
    /// Index into `PageContent.marked`, or -1.
    public let marked: Int
    public var origin: ContentPoint { ContentPoint(matrix.e, matrix.f) }
    public var end: ContentPoint { matrix.point(ContentPoint(width, 0)) }
    /// Size on the page, in points.
    public var size: Double { matrix.scaleY }
    /// The whole cell: full width, from descent to ascent.
    public var box: ContentRect { rect(0, width, font.descent, font.ascent) }
    /// The part that certainly holds ink. Boxes that miss it only graze the letter's surroundings.
    public var core: ContentRect { width > 0.02 ? rect(width * 0.12, width * 0.88, 0.02, 0.5) : rect(-0.05, 0.05, 0.02, 0.5) }
    private func rect(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) -> ContentRect {
        ContentRect(around: [matrix.point(.init(x0, y0)), matrix.point(.init(x1, y0)), matrix.point(.init(x0, y1)), matrix.point(.init(x1, y1))])
    }
    public var isSpace: Bool { text.map { $0.allSatisfy(\.isWhitespace) } ?? false }
}

/// One text showing operator.
public struct ContentShow {
    public let scope, op: Int
    public let glyphs: Range<Int>
    /// Text state when it ran.
    public let size, horizontalScale, characterSpacing, wordSpacing, rise: Double
    public let renderMode: Int
    public let fontName: String?
    public let font: ContentFont
    /// Red, green and blue from 0 to 1, or nil for patterns and special inks.
    public let color: [Double]?
    /// The tiling pattern its letters are drawn with.
    public let pattern: PDFObject?
    /// Text matrix before the operator's own strings, and the transform around it.
    public let textMatrix, ctm: PDFMatrix
    public var isInvisible: Bool { renderMode == 3 || renderMode == 7 }
}

public struct ContentImage {
    public let scope, op: Int
    /// Nil for a picture stored inside the content stream.
    public let object: PDFObject?
    /// Maps the unit square to the page. The picture's top edge is y = 1.
    public let matrix: PDFMatrix
    public let marked: Int
    /// True for a stencil that may be filled with a pattern, which can hold text and pictures of its own.
    public let isPatterned: Bool
    public var box: ContentRect { ContentRect(left: 0, bottom: 0, right: 1, top: 1).mapped(matrix) }
}

public enum ContentPathElement: Equatable, Sendable { case move(ContentPoint), line(ContentPoint), curve(ContentPoint, ContentPoint, ContentPoint), close }

public struct ContentPath {
    public let scope: Int
    /// Operators from the first construction to the painting one.
    public let ops: ClosedRange<Int>
    /// In page space.
    public let elements: [ContentPathElement]
    public let isFilled, isStroked, isEvenOdd: Bool
    /// 0 none, 1 nonzero, 2 even-odd.
    public let clip: Int
    /// On the page, in points.
    public let lineWidth: Double
    public let ctm: PDFMatrix
    public let fill, stroke: [Double]?
    /// The tiling pattern it is filled or outlined with. Patterns can hold text and pictures of their own.
    public let pattern: PDFObject?
    public let box: ContentRect
    /// True for a plain `re` rectangle.
    public let isRectangle: Bool
    /// Index into `PageContent.marked`, or -1.
    public let marked: Int
}

/// A drawing used as a transparency mask, and where it lies on the page.
public struct ContentMask {
    public let form: PDFObject
    public let matrix: PDFMatrix
}

public struct ContentMarked {
    public let scope, op: Int
    public let tag: String
    /// Properties written in place, if any.
    public let inline: [String: ContentValue]?
    /// Properties stored in the resources.
    public let properties: PDFObject?
    public let parent: Int
}

/// Everything a page draws, with its position, and the means to change it.
public final class PageContent {
    public let document: QPDFDocument
    public let page: PDFObject
    public private(set) var scopes: [ContentScope] = []
    public private(set) var glyphs: [ContentGlyph] = []
    public private(set) var shows: [ContentShow] = []
    public private(set) var images: [ContentImage] = []
    public private(set) var paths: [ContentPath] = []
    public private(set) var marked: [ContentMarked] = []
    /// Drawings used as transparency masks through the graphics state.
    public private(set) var masks: [ContentMask] = []
    /// Why positions or structure can't be fully trusted. Empty for a healthy page.
    public private(set) var problems: Set<String> = []

    private var fonts: [Int: ContentFont] = [:]
    private var parsed: [Int: (bytes: [UInt8], operators: [ContentOperator], damaged: Bool)] = [:]
    private var steps = 0
    private let recordsPaths: Bool

    /// Runs the page's content. Annotations are not included.
    public init(document: QPDFDocument, page index: Int, paths: Bool = true) throws {
        self.document = document
        page = document.page(index)
        recordsPaths = paths
        guard let data = page.pageContent else { throw QPDFError(.damaged, "The page content could not be read.") }
        let bytes = [UInt8](data)
        let (ops, damaged) = ContentLexer.operators(in: bytes)
        if damaged { problems.insert("syntax") }
        let root = ContentScope(bytes: bytes, operators: ops, resources: page.inherited("/Resources"), form: nil, parent: nil, parentOperator: 0, index: 0)
        scopes = [root]
        run(root, state: State(ctm: .identity), marked: -1, stack: [])
        try document.check()
    }
    /// Runs a form on its own, for example an annotation's appearance. `matrix` maps the form's space to the page.
    public init(document: QPDFDocument, form: PDFObject, matrix: PDFMatrix = .identity) throws {
        self.document = document
        page = form
        recordsPaths = true
        guard let data = form.streamData() else { throw QPDFError(.damaged, "The drawing could not be read.") }
        let bytes = [UInt8](data)
        let (ops, damaged) = ContentLexer.operators(in: bytes)
        if damaged { problems.insert("syntax") }
        scopes = [ContentScope(bytes: bytes, operators: ops, resources: form["/Resources"], form: nil, parent: nil, parentOperator: 0, index: 0)]
        run(scopes[0], state: State(ctm: matrix), marked: -1, stack: [])
        try document.check()
    }

    private struct State {
        var ctm: PDFMatrix
        var font: ContentFont?
        var fontName: String?
        var size = 0.0, characterSpacing = 0.0, wordSpacing = 0.0, horizontalScale = 1.0, leading = 0.0, rise = 0.0
        var renderMode = 0
        var lineWidth = 1.0
        var fill: [Double]? = [0, 0, 0]
        var stroke: [Double]? = [0, 0, 0]
        var fillSpace = 1, strokeSpace = 1
        var fillPattern: PDFObject?, strokePattern: PDFObject?
    }

    /// Number of color parts of a space, 0 if colors in it can't be turned into red, green and blue here.
    private func components(_ value: ContentValue?, _ resources: PDFObject?) -> Int {
        guard let name = value?.name else { return 0 }
        switch name {
        case "/DeviceGray", "/G", "/CalGray": return 1
        case "/DeviceRGB", "/RGB", "/CalRGB": return 3
        case "/DeviceCMYK", "/CMYK": return 4
        default:
            guard let space = resources?["/ColorSpace"]?[name] else { return 0 }
            if let n = space.name { return components(.name(n), nil) }
            guard let kind = space.isArray && space.count > 0 ? space[0].name : nil else { return 0 }
            if kind == "/ICCBased", space.count > 1 { return space[1]["/N"]?.int ?? 0 }
            return kind == "/CalGray" ? 1 : kind == "/CalRGB" ? 3 : 0
        }
    }
    private static func rgb(_ v: [Double], _ n: Int) -> [Double]? {
        guard v.count >= n else { return nil }
        let c = v.suffix(n).map { min(1, max(0, $0)) }
        switch n {
        case 1: return [c[0], c[0], c[0]]
        case 3: return c
        case 4: return [(1 - c[0]) * (1 - c[3]), (1 - c[1]) * (1 - c[3]), (1 - c[2]) * (1 - c[3])]
        default: return nil
        }
    }

    private func font(_ object: PDFObject) -> ContentFont {
        let id = object.objectID
        if id != 0, let f = fonts[id] { return f }
        let f = ContentFont(object)
        if !f.isReliable { problems.insert("font") }
        if id != 0 { fonts[id] = f }
        return f
    }

    private func run(_ scope: ContentScope, state start: State, marked outer: Int, stack: [Int]) {
        var s = start, saved: [State] = []
        var tm = PDFMatrix.identity, tlm = PDFMatrix.identity
        var path: [ContentPathElement] = [], pathStart: Int?, current = ContentPoint(0, 0), first = ContentPoint(0, 0), rectangle = false
        var clip = 0
        var mark = outer, inline: ContentFont?

        for (i, op) in scope.operators.enumerated() {
            steps += 1
            if steps > 30_000_000 { problems.insert("size"); return }
            let o = op.operands
            func n(_ k: Int) -> Double { k < o.count ? o[k].number ?? 0 : 0 }
            func newLine(_ x: Double, _ y: Double) { tlm = PDFMatrix(1, 0, 0, 1, x, y).then(tlm); tm = tlm }
            func build(_ e: ContentPathElement) { if pathStart == nil { pathStart = i }; path.append(e) }
            func show(_ parts: [ContentValue]) {
                guard let font = s.font ?? inline else {
                    // Text without a font isn't drawn, but it is still there to be copied out.
                    if parts.contains(where: { $0.string?.isEmpty == false }) { problems.insert("font") }
                    return
                }
                let from = glyphs.count, before = tm, number = shows.count
                for (p, part) in parts.enumerated() {
                    if let v = part.number {
                        let d = -v / 1000 * s.size
                        tm = PDFMatrix(1, 0, 0, 1, font.isVertical ? 0 : d * s.horizontalScale, font.isVertical ? d : 0).then(tm)
                        continue
                    }
                    guard let bytes = part.string else { continue }
                    for (k, code) in font.codes(bytes).enumerated() {
                        let w = font.width(code)
                        let extra = s.characterSpacing + (code.length == 1 && code.value == 32 ? s.wordSpacing : 0)
                        let em = PDFMatrix(s.size * s.horizontalScale, 0, 0, s.size, 0, s.rise).then(tm).then(s.ctm)
                        font.used.insert(code.value)
                        let advance: PDFMatrix, place: PDFMatrix
                        if font.isVertical {
                            let v = font.vertical(code)
                            place = PDFMatrix(1, 0, 0, 1, -v.x, -v.y).then(em)
                            advance = PDFMatrix(1, 0, 0, 1, 0, v.advance * s.size + extra)
                        } else {
                            place = em
                            advance = PDFMatrix(1, 0, 0, 1, (w * s.size + extra) * s.horizontalScale, 0)
                        }
                        glyphs.append(ContentGlyph(text: font.unicode(code), code: code, font: font, matrix: place, width: w, show: number, part: p, position: k, marked: mark))
                        tm = advance.then(tm)
                    }
                }
                shows.append(ContentShow(scope: scope.index, op: i, glyphs: from..<glyphs.count, size: s.size, horizontalScale: s.horizontalScale, characterSpacing: s.characterSpacing, wordSpacing: s.wordSpacing, rise: s.rise, renderMode: s.renderMode, fontName: s.fontName, font: font, color: s.fill, pattern: ([0, 2, 4, 6].contains(s.renderMode) ? s.fillPattern : nil) ?? ([1, 2, 5, 6].contains(s.renderMode) ? s.strokePattern : nil), textMatrix: before, ctm: s.ctm))
            }
            func paint(fill: Bool, stroke: Bool, evenOdd: Bool = false) {
                defer { path = []; pathStart = nil; clip = 0; rectangle = false }
                guard recordsPaths, let begin = pathStart, !path.isEmpty, fill || stroke || clip != 0 else { return }
                var box = ContentRect.none
                for e in path { switch e { case let .move(p), let .line(p): box.add(p); case let .curve(a, b, c): box.add(a); box.add(b); box.add(c); case .close: break } }
                let width = s.lineWidth * abs(s.ctm.determinant).squareRoot()
                paths.append(ContentPath(scope: scope.index, ops: begin...i, elements: path, isFilled: fill, isStroked: stroke, isEvenOdd: evenOdd, clip: clip, lineWidth: width, ctm: s.ctm, fill: s.fill, stroke: s.stroke, pattern: (fill ? s.fillPattern : nil) ?? (stroke ? s.strokePattern : nil), box: box, isRectangle: rectangle && path.count == 5, marked: mark))
            }
            func point(_ k: Int) -> ContentPoint { s.ctm.point(ContentPoint(n(k), n(k + 1))) }

            switch op.name {
            case "q": saved.append(s)
            case "Q": if let old = saved.popLast() { s = old }
            case "cm": s.ctm = PDFMatrix(n(0), n(1), n(2), n(3), n(4), n(5)).then(s.ctm)
            case "w": s.lineWidth = n(0)
            case "gs":
                guard let g = o.first?.name.flatMap({ scope.resources?["/ExtGState"]?[$0] }) else { break }
                if let w = g["/LW"]?.double { s.lineWidth = w }
                if let m = g["/SMask"], m.isDictionary, let form = m["/G"] { masks.append(ContentMask(form: form, matrix: (PDFMatrix(form["/Matrix"]?.numbers) ?? .identity).then(s.ctm))) }
                if let f = g["/Font"], f.isArray, f.count == 2 { s.font = font(f[0]); s.fontName = nil; s.size = f[1].double ?? s.size }

            case "BT": tm = .identity; tlm = .identity
            case "ET": break
            case "Tc": s.characterSpacing = n(0)
            case "Tw": s.wordSpacing = n(0)
            case "Tz": s.horizontalScale = n(0) / 100
            case "TL": s.leading = n(0)
            case "Ts": s.rise = n(0)
            case "Tr": s.renderMode = n(0).whole ?? 0
            case "Tf":
                guard o.count >= 2, let name = o[o.count - 2].name else { break }
                s.size = o[o.count - 1].number ?? 0
                s.fontName = name
                if let f = scope.resources?["/Font"]?[name] { s.font = font(f) } else {
                    // Viewers fall back to a plain font, so the text is still visible.
                    problems.insert("font")
                    if inline == nil, let f = try? document.parse("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>") { inline = ContentFont(f) }
                    s.font = inline
                }
            case "Td": newLine(n(0), n(1))
            case "TD": s.leading = -n(1); newLine(n(0), n(1))
            case "Tm": tlm = PDFMatrix(n(0), n(1), n(2), n(3), n(4), n(5)); tm = tlm
            case "T*": newLine(0, -s.leading)
            case "Tj": show([o.last ?? .null])
            case "TJ": show(o.last?.array ?? [])
            case "'": newLine(0, -s.leading); show([o.last ?? .null])
            case "\"": s.wordSpacing = n(0); s.characterSpacing = n(1); newLine(0, -s.leading); show([o.last ?? .null])

            case "m": current = point(0); first = current; build(.move(current)); rectangle = false
            case "l": current = point(0); build(path.isEmpty ? .move(current) : .line(current))
            case "c": current = point(4); build(.curve(point(0), point(2), current))
            case "v": let c = current; current = point(2); build(.curve(c, point(0), current))
            case "y": current = point(2); build(.curve(point(0), current, current))
            case "h": current = first; build(.close)
            case "re":
                rectangle = path.isEmpty
                let x = n(0), y = n(1), w = n(2), h = n(3)
                let c = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)].map { s.ctm.point(ContentPoint($0.0, $0.1)) }
                build(.move(c[0])); for p in c.dropFirst() { build(.line(p)) }
                build(.close); current = c[0]; first = c[0]
            case "W": clip = 1
            case "W*": clip = 2
            case "n": paint(fill: false, stroke: false)
            case "S": paint(fill: false, stroke: true)
            case "s": current = first; build(.close); paint(fill: false, stroke: true)
            case "f", "F": paint(fill: true, stroke: false)
            case "f*": paint(fill: true, stroke: false, evenOdd: true)
            case "B": paint(fill: true, stroke: true)
            case "B*": paint(fill: true, stroke: true, evenOdd: true)
            case "b": build(.close); paint(fill: true, stroke: true)
            case "b*": build(.close); paint(fill: true, stroke: true, evenOdd: true)

            case "g": s.fillPattern = nil; s.fillSpace = 1; s.fill = PageContent.rgb([n(0)], 1)
            case "rg": s.fillPattern = nil; s.fillSpace = 3; s.fill = PageContent.rgb([n(0), n(1), n(2)], 3)
            case "k": s.fillPattern = nil; s.fillSpace = 4; s.fill = PageContent.rgb([n(0), n(1), n(2), n(3)], 4)
            case "G": s.strokePattern = nil; s.strokeSpace = 1; s.stroke = PageContent.rgb([n(0)], 1)
            case "RG": s.strokePattern = nil; s.strokeSpace = 3; s.stroke = PageContent.rgb([n(0), n(1), n(2)], 3)
            case "K": s.strokePattern = nil; s.strokeSpace = 4; s.stroke = PageContent.rgb([n(0), n(1), n(2), n(3)], 4)
            case "cs": s.fillPattern = nil; s.fillSpace = components(o.first, scope.resources); s.fill = s.fillSpace == 0 ? nil : [0, 0, 0]
            case "CS": s.strokePattern = nil; s.strokeSpace = components(o.first, scope.resources); s.stroke = s.strokeSpace == 0 ? nil : [0, 0, 0]
            case "scn", "SCN":
                let v = o.compactMap(\.number)
                if let name = o.last?.name {
                    let p = scope.resources?["/Pattern"]?[name]
                    let tiles = p?["/PatternType"]?.int == 1 ? p : nil
                    if op.name == "scn" { s.fill = nil; s.fillPattern = tiles } else { s.stroke = nil; s.strokePattern = tiles }
                } else if op.name == "scn" { s.fillPattern = nil; s.fill = PageContent.rgb(v, s.fillSpace) } else { s.strokePattern = nil; s.stroke = PageContent.rgb(v, s.strokeSpace) }
            case "sc": s.fillPattern = nil; s.fill = PageContent.rgb(o.compactMap(\.number), s.fillSpace)
            case "SC": s.strokePattern = nil; s.stroke = PageContent.rgb(o.compactMap(\.number), s.strokeSpace)

            case "BMC", "BDC":
                var values: [String: ContentValue]?, properties: PDFObject?
                if op.name == "BDC", o.count >= 2 {
                    values = o[1].dictionary
                    if let name = o[1].name { properties = scope.resources?["/Properties"]?[name] }
                }
                marked.append(ContentMarked(scope: scope.index, op: i, tag: o.first?.name ?? "", inline: values, properties: properties, parent: mark))
                mark = marked.count - 1
            case "EMC": if mark >= 0, marked[mark].scope == scope.index { mark = marked[mark].parent }

            case "BI": images.append(ContentImage(scope: scope.index, op: i, object: nil, matrix: s.ctm, marked: mark, isPatterned: s.fillPattern != nil))
            case "Do":
                guard let name = o.last?.name else { break }
                // A name that leads nowhere draws nothing in any viewer.
                guard let x = scope.resources?["/XObject"]?[name], x.isStream else { break }
                if x["/Subtype"]?.name == "/Image" { images.append(ContentImage(scope: scope.index, op: i, object: x, matrix: s.ctm, marked: mark, isPatterned: s.fillPattern != nil && x["/ImageMask"]?.bool == true)); break }
                guard x["/Subtype"]?.name == "/Form" || x["/BBox"] != nil else { break }
                let id = x.objectID
                guard stack.count < 24, id == 0 || !stack.contains(id) else { problems.insert("nesting"); break }
                let source: (bytes: [UInt8], operators: [ContentOperator], damaged: Bool)
                if id != 0, let known = parsed[id] { source = known } else {
                    guard let data = x.streamData() else { problems.insert("drawing"); break }
                    let bytes = [UInt8](data)
                    let (ops, damaged) = ContentLexer.operators(in: bytes)
                    source = (bytes, ops, damaged)
                    if id != 0 { parsed[id] = source }
                }
                if source.damaged { problems.insert("syntax") }
                let child = ContentScope(bytes: source.bytes, operators: source.operators, resources: x["/Resources"] ?? scope.resources, form: x, parent: scope.index, parentOperator: i, index: scopes.count)
                scopes.append(child)
                var inside = s
                inside.ctm = (PDFMatrix(x["/Matrix"]?.numbers) ?? .identity).then(s.ctm)
                run(child, state: inside, marked: mark, stack: stack + [id])
            default: break
            }
        }
    }

    // MARK: Writing back

    public var isChanged: Bool { scopes.contains { !$0.edits.isEmpty || !$0.added.isEmpty } }

    /// Writes the edits into the document. A form used in several places is copied, so only this use changes.
    /// Drawings the page no longer shows are dropped from its resources. Use the object once.
    public func commit() throws {
        for scope in scopes.reversed() where !scope.edits.isEmpty || !scope.added.isEmpty {
            let bytes = scope.edited()
            let resources = document.newDictionary()
            if let old = scope.resources { for key in old.keys { resources[key] = old[key] } }
            for item in scope.added {
                let group = document.newDictionary()
                if let old = resources[item.category] { for key in old.keys { group[key] = old[key] } }
                group[item.name] = item.object
                resources[item.category] = group
            }
            prune(resources, scope: scope, bytes: bytes)
            guard let form = scope.form, let parent = scope.parent else {
                if page.isStream {
                    page.setStream(Data(bytes))
                    page["/Resources"] = resources
                } else {
                    page["/Contents"] = document.newStream(Data(bytes))
                    page["/Resources"] = resources
                }
                continue
            }
            let copy = document.newStream(Data(bytes))
            for key in form.keys where !["/Length", "/Filter", "/DecodeParms", "/F", "/DL", "/PieceInfo", "/Metadata", "/Resources"].contains(key) { copy[key] = form[key] }
            copy["/Resources"] = resources
            let name = scopes[parent].add(copy, category: "/XObject", prefix: "P100E")
            if scopes[parent].edits[scope.parentOperator] == nil { scopes[parent].edits[scope.parentOperator] = name + " Do" }
        }
        try document.check()
    }
    private func prune(_ resources: PDFObject, scope: ContentScope, bytes: [UInt8]) {
        var used = UsedResources(Data(bytes))
        // Old forms may borrow the names of whoever uses them.
        for child in scopes where child.index > scope.index && child.form != nil && child.form?["/Resources"] == nil && child.edits.isEmpty { used.add(child.operators) }
        for category in UsedResources.categories {
            guard let old = resources[category], old.isDictionary else { continue }
            let kept = document.newDictionary()
            for key in old.keys where used.has(key, in: category) { kept[key] = old[key] }
            resources[category] = kept
        }
    }

    // MARK: Rebuilding text operators

    /// Pieces of a rebuilt text operator.
    public enum ShowPiece {
        case bytes([UInt8])
        /// Moves the pen by this many thousandths of the font size, forward along the line.
        case move(Double)
    }
    /// What the pen travels for one glyph beyond nothing, in thousandths of the font size as TJ counts them.
    public func advance(_ g: ContentGlyph) -> Double {
        let s = shows[g.show]
        guard s.size != 0 else { return 0 }
        let extra = s.characterSpacing + (g.code.length == 1 && g.code.value == 32 ? s.wordSpacing : 0)
        return (g.font.isVertical ? g.font.vertical(g.code).advance : g.width) * 1000 + extra / s.size * 1000
    }
    /// Writes a text operator that shows `pieces` instead. Keeps the side effects of the ' and " forms.
    public func syntax(show index: Int, pieces: [ShowPiece]) -> String {
        let s = shows[index], op = scopes[s.scope].operators[s.op]
        var lead = ""
        if op.name == "'" { lead = "T* " } else if op.name == "\"" {
            let v = op.operands.prefix(2).map { PDFNumber.text($0.number ?? 0) }
            lead = v.count == 2 ? "\(v[0]) Tw \(v[1]) Tc T* " : "T* "
        }
        return lead + PageContent.array(pieces) + " TJ"
    }
    static func array(_ pieces: [ShowPiece]) -> String {
        var out = "[", gap = 0.0, run: [UInt8] = []
        func flushRun() { if !run.isEmpty { out += ContentValue.hex(run); run = [] } }
        func flushGap() { if abs(gap) > 0.001 { flushRun(); out += " " + PDFNumber.text(-gap) + " " }; gap = 0 }
        for p in pieces { switch p { case let .bytes(b): if !b.isEmpty { flushGap(); run += b }; case let .move(d): gap += d } }
        flushGap(); flushRun()
        return out + "]"
    }
    /// The operator's own pieces, with one entry per glyph so they can be filtered. Glyph indices are into `glyphs`.
    public func pieces(show index: Int) -> [(glyph: Int?, piece: ShowPiece)] {
        let s = shows[index], op = scopes[s.scope].operators[s.op]
        let parts = op.name == "TJ" ? op.operands.last?.array ?? [] : [op.operands.last ?? .null]
        var out: [(Int?, ShowPiece)] = [], g = s.glyphs.lowerBound
        for part in parts {
            if let v = part.number { out.append((nil, .move(-v))) } else if let b = part.string {
                for code in s.font.codes(b) { out.append((g, .bytes(ContentFont.bytes(code)))); g += 1 }
            }
        }
        return out
    }
}
