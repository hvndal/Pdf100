import Foundation

/// Characters that sit together on one baseline, in reading order.
public struct ContentLine {
    public let text: String
    /// For each Unicode scalar of `text`, the glyph it came from, or -1 for a space that is only a gap on the page.
    public let map: [Int]
    /// The same from the left end of the line to its right end. Differs for Hebrew and Arabic.
    let printed: (text: [Unicode.Scalar], map: [Int])
    /// True if the line is read from its right end.
    public let startsRight: Bool
    /// As printed, from left to right.
    public let glyphs: [Int]
    public let box: ContentRect
    /// Most common glyph size, in points.
    public let size: Double
    /// Unit vector along the line, in page space.
    public let direction: ContentPoint
    public let start, end: ContentPoint
}

extension PageContent {
    /// Pen positions at both ends of a glyph.
    func ends(_ g: ContentGlyph) -> (start: ContentPoint, end: ContentPoint) {
        if g.font.isVertical {
            let v = g.font.vertical(g.code)
            return (g.matrix.point(.init(v.x, v.y)), g.matrix.point(.init(v.x, v.y + v.advance)))
        }
        return (g.origin, g.end)
    }

    /// Groups glyphs into lines. Wide gaps, as between table columns, start a new line.
    /// - Parameter gap: The widest gap inside one line, as a fraction of the font size.
    public func lines(includeInvisible: Bool = true, gap limit: Double = 1.0) -> [ContentLine] {
        struct Piece { var glyphs: [Int]; var direction: ContentPoint; var start, end: ContentPoint; var size: Double }
        var pieces: [Piece] = []
        func follows(_ a: Piece, _ start: ContentPoint, _ direction: ContentPoint, _ size: Double) -> Bool {
            guard a.direction.x * direction.x + a.direction.y * direction.y > 0.9995 else { return false }
            let dx = start.x - a.end.x, dy = start.y - a.end.y
            let along = dx * a.direction.x + dy * a.direction.y, across = abs(dy * a.direction.x - dx * a.direction.y)
            let s = max(min(a.size, size), 0.1)
            return across < s * 0.22 && along > -s * 0.45 && along < s * limit && max(a.size, size) < s * 2.2
        }
        for (i, g) in glyphs.enumerated() {
            if !includeInvisible, shows[g.show].isInvisible { continue }
            let (start, end) = ends(g)
            var d = g.font.isVertical ? ContentPoint(-g.matrix.c, -g.matrix.d) : ContentPoint(g.matrix.a, g.matrix.b)
            let length = (d.x * d.x + d.y * d.y).squareRoot()
            guard length > 1e-9, start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { continue }
            d = ContentPoint(d.x / length, d.y / length)
            if let last = pieces.last, follows(last, start, d, g.size) {
                pieces[pieces.count - 1].glyphs.append(i)
                pieces[pieces.count - 1].end = end
                pieces[pieces.count - 1].size = max(last.size, g.size)
            } else { pieces.append(Piece(glyphs: [i], direction: d, start: start, end: end, size: g.size)) }
        }
        // Words of a line are often written out of order, so join pieces by position too.
        func key(_ p: Piece) -> (angle: Double, across: Double, along: Double) {
            let angle = (atan2(p.direction.y, p.direction.x) * 50).rounded()
            return (angle, p.start.y * p.direction.x - p.start.x * p.direction.y, p.start.x * p.direction.x + p.start.y * p.direction.y)
        }
        let order = pieces.indices.map { ($0, key(pieces[$0])) }.sorted { a, b in
            if a.1.angle != b.1.angle { return a.1.angle < b.1.angle }
            if abs(a.1.across - b.1.across) > 0.01 { return a.1.across > b.1.across }
            return a.1.along < b.1.along
        }
        var joined = Array(repeating: false, count: pieces.count), groups: [[Int]] = []
        for (n, (i, k)) in order.enumerated() where !joined[i] {
            var group = [i], tail = pieces[i]
            joined[i] = true
            var grown = true
            while grown {
                grown = false
                var best: (Int, Double)?
                var m = n + 1
                while m < order.count {
                    let (j, q) = order[m]; m += 1
                    if q.angle != k.angle || abs(q.across - k.across) > tail.size { break }
                    guard !joined[j], follows(tail, pieces[j].start, pieces[j].direction, pieces[j].size) else { continue }
                    if best == nil || q.along < best!.1 { best = (j, q.along) }
                }
                if let (j, _) = best { joined[j] = true; group.append(j); tail.end = pieces[j].end; grown = true }
            }
            groups.append(group)
        }
        // Keep the page's own order, which is usually the reading order.
        groups.sort { $0.min()! < $1.min()! }
        return groups.map { group in line(group.flatMap { pieces[$0].glyphs }, direction: pieces[group[0]].direction) }
    }

    private func line(_ list: [Int], direction d: ContentPoint) -> ContentLine {
        var text = String.UnicodeScalarView(), map: [Int] = [], box = ContentRect.none, sizes: [Double: Int] = [:]
        var pen: ContentPoint?
        for i in list {
            let g = glyphs[i], (start, end) = ends(g)
            if let pen {
                let gap = (start.x - pen.x) * d.x + (start.y - pen.y) * d.y
                if gap > g.size * 0.15, text.last.map({ !$0.properties.isWhitespace }) ?? false, !g.isSpace { text.append(" "); map.append(-1) }
            }
            for u in (g.text ?? "\u{FFFD}").unicodeScalars { text.append(u); map.append(i) }
            pen = end
            box = box.union(g.box)
            sizes[(g.size * 10).rounded() / 10, default: 0] += 1
        }
        let size = sizes.max { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }?.key ?? 0
        let printed = (text: Array(text), map: map), startsRight = ReadingOrder.startsRight(printed.text)
        if printed.text.contains(where: ReadingOrder.isRightToLeft) {
            let order = ReadingOrder.turned(printed.text, owners: map, fromRight: startsRight)
            text = String.UnicodeScalarView(order.map { printed.text[$0] })
            map = order.map { map[$0] }
        }
        return ContentLine(text: String(text), map: map, printed: printed, startsRight: startsRight, glyphs: list, box: box, size: size, direction: d, start: ends(glyphs[list[0]]).start, end: pen ?? .init(0, 0))
    }
}
