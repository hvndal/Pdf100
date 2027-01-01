import Foundation

/// A rectangle on an upright page, in points, measured from the top left.
public struct LayoutRect: Hashable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public init(left: Double, top: Double, right: Double, bottom: Double) { self.init(x: left, y: top, width: right - left, height: bottom - top) }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var area: Double { max(0, width) * max(0, height) }
    public func union(_ r: LayoutRect) -> LayoutRect {
        LayoutRect(left: min(x, r.x), top: min(y, r.y), right: max(maxX, r.maxX), bottom: max(maxY, r.maxY))
    }
    public func intersection(_ r: LayoutRect) -> LayoutRect? {
        let l = max(x, r.x), t = max(y, r.y), rr = min(maxX, r.maxX), b = min(maxY, r.maxY)
        return rr > l && b > t ? LayoutRect(left: l, top: t, right: rr, bottom: b) : nil
    }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px <= maxX && py >= y && py <= maxY }
    public func grown(_ d: Double) -> LayoutRect { LayoutRect(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d) }
    static func union(_ rects: [LayoutRect]) -> LayoutRect {
        guard var out = rects.first else { return LayoutRect(x: 0, y: 0, width: 0, height: 0) }
        for r in rects.dropFirst() { out = out.union(r) }
        return out
    }
}

public struct LayoutStyle: Hashable, Sendable {
    /// A family name people know, such as "Times New Roman".
    public var font: String
    /// Points on the page.
    public var size: Double
    public var bold, italic: Bool
    /// "#RRGGBB", or nil for black.
    public var color: String?
    public init(font: String = "", size: Double, bold: Bool = false, italic: Bool = false, color: String? = nil) {
        self.font = font; self.size = size; self.bold = bold; self.italic = italic; self.color = color
    }
}

/// Where a piece of text came from: which content stream, and which operator inside it.
public struct LayoutSource: Hashable, Sendable {
    public var stream: Int
    public var op: Int
    public init(stream: Int, op: Int) { self.stream = stream; self.op = op }
}

/// One shown character (or ligature) on the upright page.
public struct LayoutGlyph: Sendable {
    public var text: String
    /// Start of the glyph on its baseline.
    public var x, y: Double
    /// How far the pen moves, along the reading direction.
    public var advance: Double
    /// Height above and below the baseline.
    public var ascent, descent: Double
    /// Reading direction in degrees, clockwise as seen on the page. 0 is normal text.
    public var angle: Double
    public var style: LayoutStyle
    public var source: LayoutSource
    /// Marked by the file itself as page furniture, such as a header.
    public var artifact: Bool
    public init(_ text: String, x: Double, y: Double, advance: Double, ascent: Double, descent: Double, angle: Double = 0, style: LayoutStyle, source: LayoutSource = LayoutSource(stream: 0, op: 0), artifact: Bool = false) {
        self.text = text; self.x = x; self.y = y; self.advance = advance; self.ascent = ascent; self.descent = descent
        self.angle = angle; self.style = style; self.source = source; self.artifact = artifact
    }
}

public struct LayoutImage: Sendable, Equatable {
    public var id: String
    public var rect: LayoutRect
    public var source: LayoutSource?
    public init(id: String, rect: LayoutRect, source: LayoutSource? = nil) { self.id = id; self.rect = rect; self.source = source }
}

/// A straight horizontal or vertical line.
public struct LayoutRule: Sendable, Equatable {
    public var x0, y0, x1, y1: Double
    public init(x0: Double, y0: Double, x1: Double, y1: Double) { self.x0 = min(x0, x1); self.y0 = min(y0, y1); self.x1 = max(x0, x1); self.y1 = max(y0, y1) }
    public var isHorizontal: Bool { x1 - x0 >= y1 - y0 }
}

public struct LayoutLink: Sendable, Equatable {
    public var rect: LayoutRect
    public var url: String
    public init(rect: LayoutRect, url: String) { self.rect = rect; self.url = url }
}

/// Everything found on one page before analysis.
public struct LayoutPage: Sendable {
    /// Zero-based page of the document.
    public var index: Int
    public var width, height: Double
    public var glyphs: [LayoutGlyph]
    public var images: [LayoutImage]
    public var rules: [LayoutRule]
    public var links: [LayoutLink]
    public init(index: Int, width: Double, height: Double, glyphs: [LayoutGlyph] = [], images: [LayoutImage] = [], rules: [LayoutRule] = [], links: [LayoutLink] = []) {
        self.index = index; self.width = width; self.height = height; self.glyphs = glyphs; self.images = images; self.rules = rules; self.links = links
    }
}

public struct LayoutWord: Sendable, Equatable {
    public enum Script: Sendable { case none, raised, lowered }
    /// In reading order, even for right-to-left scripts.
    public var text: String
    public var rect: LayoutRect
    public var baseline: Double
    public var style: LayoutStyle
    /// False if it continues the word before it, for example where only the style changes.
    public var spaceBefore: Bool
    public var sources: [LayoutSource]
    public var link: String?
    public var underline = false
    public var script = Script.none
    /// Reading direction on the page in degrees clockwise.
    public var angle: Double = 0
    public init(text: String, rect: LayoutRect, baseline: Double, style: LayoutStyle, spaceBefore: Bool = true, sources: [LayoutSource] = [], link: String? = nil) {
        self.text = text; self.rect = rect; self.baseline = baseline; self.style = style; self.spaceBefore = spaceBefore; self.sources = sources; self.link = link
    }
}

public struct LayoutLine: Sendable, Equatable {
    public var words: [LayoutWord]
    public var rect: LayoutRect
    public var baseline: Double
    /// The size most of its characters have.
    public var size: Double
    public var rightToLeft: Bool
    public init(words: [LayoutWord], rightToLeft: Bool = false) {
        self.words = words; self.rightToLeft = rightToLeft
        rect = LayoutRect.union(words.map(\.rect))
        var weight: [Double: Int] = [:]
        for w in words { weight[w.style.size, default: 0] += w.text.count }
        size = weight.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0
        let main = size
        baseline = words.first { $0.style.size == main && $0.script == .none }?.baseline ?? words.first?.baseline ?? 0
    }
    public var text: String {
        var out = ""
        for (n, w) in words.enumerated() { if n > 0, w.spaceBefore { out += " " }; out += w.text }
        return out
    }
}

public struct LayoutTable: Sendable, Equatable {
    public struct Cell: Sendable, Equatable {
        public var lines: [LayoutLine]
        public var columns = 1, rows = 1
        /// Covered by a merged neighbor.
        public var covered = false
        public var text: String { lines.map(\.text).joined(separator: " ") }
    }
    public var rows: [[Cell]]
    public var header: Bool
    /// Left edges of the columns and the right edge of the last one.
    public var edges: [Double]
    public var columnCount: Int { max(0, edges.count - 1) }
    /// Whether the first row only says again what the table on the page before began with. `header` is whether that one had a
    /// heading, and `same` whether both rows read alike. Two rows of figures can be alike by chance and have to stay.
    func repeatsHeading(_ header: Bool, _ same: Bool) -> Bool {
        same && (header || self.header || !(rows.first ?? []).contains { $0.text.contains(where: \.isNumber) })
    }
}

public struct LayoutBlock: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case heading(Int)
        case paragraph(RichDocument.Alignment)
        /// The marker, such as a bullet or "2.", is kept apart in `marker`.
        case listItem(ordered: Bool, level: Int)
        case table(LayoutTable)
        case image(String)
    }
    public var kind: Kind
    public var page: Int
    public var rect: LayoutRect
    public var lines: [LayoutLine]
    public var marker: [LayoutWord] = []
    /// True if this carries on the paragraph before it, across a column or page.
    public var continues = false
    /// True if every line was ended on purpose, as in an address or a poem.
    public var keepsLines = false
    /// How long the line to sign on is that is drawn right above this name, if there is one.
    public var signatureLine: Double?
    public var text: String { lines.map(\.text).joined(separator: keepsLines ? "\n" : " ") }
}

public struct LayoutPageResult: Sendable {
    public var index: Int
    public var width, height: Double
    public var blocks: [LayoutBlock]
    /// Repeated headers, footers and page numbers that were taken out of the flow.
    public var furniture: [LayoutLine]
    public var hasText: Bool
    /// Words as they were found, for layouts that keep positions.
    public var allLines: [LayoutLine]

    /// The same words in the order they are read: column by column, cell by cell.
    public var readingLines: [LayoutLine] {
        var lines: [LayoutLine] = furniture.filter { $0.rect.midY < height / 2 }
        for b in blocks {
            var marker = b.marker
            if case let .table(t) = b.kind { for row in t.rows { for c in row where !c.covered { lines += c.lines } } }
            for l in b.lines {
                if marker.isEmpty { lines.append(l) } else { lines.append(LayoutLine(words: marker + l.words, rightToLeft: l.rightToLeft)); marker = [] }
            }
        }
        lines += furniture.filter { $0.rect.midY >= height / 2 }
        func count(_ l: [LayoutLine]) -> Int { l.reduce(0) { $0 + $1.words.reduce(0) { $0 + $1.text.count } } }
        // Nothing may get lost, so if the parts don't add up, the plain rows are used.
        return count(lines) == count(allLines) ? lines : allLines
    }
}

public struct LayoutResult: Sendable {
    public var pages: [LayoutPageResult]
    /// The size of ordinary text.
    public var bodySize: Double
    /// Pages of the document (zero-based) without any text.
    public var pagesWithoutText: [Int] { pages.filter { !$0.hasText }.map(\.index) }
    public var removedFurniture: Bool { pages.contains { !$0.furniture.isEmpty } }
    public var tables: [(page: Int, table: LayoutTable)] {
        pages.flatMap { p in p.blocks.compactMap { b in if case let .table(t) = b.kind { return (p.index, t) }; return nil } }
    }
}
