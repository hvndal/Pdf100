import Foundation
import ToolModel

/// Finding, moving, sizing and turning marks. All in page points.
///
/// `rotation` turns a mark clockwise around the middle of its `rect`. Lines and arrows are stored as a flat box as long
/// as the line, turned to its angle, with the arrow's tip at the right end. That way one box can hold any direction.
enum MarkGeometry {
    enum Corner: CaseIterable { case topLeft, topRight, bottomRight, bottomLeft
        var opposite: Corner { switch self { case .topLeft: .bottomRight; case .topRight: .bottomLeft; case .bottomRight: .topLeft; case .bottomLeft: .topRight } }
    }
    /// The height of the flat box of a line. Not zero, so nothing takes it for an empty box.
    static let lineHeight = 0.01

    /// How much larger than usual things are made on a page of this size. Paper up to A3 keeps real sizes. Photos turned into PDFs
    /// and big plans can be thousands of points wide, and there a signature of the usual size would be a speck.
    static func unit(_ page: CGSize) -> Double { let side = Double(min(page.width, page.height)); return side > 900 ? side / 612 : 1 }

    static func turn(_ p: PageMark.Point, around c: PageMark.Point, by degrees: Double) -> PageMark.Point {
        guard degrees != 0 else { return p }
        let a = degrees * .pi / 180, dx = p.x - c.x, dy = p.y - c.y
        return PageMark.Point(c.x + dx * cos(a) - dy * sin(a), c.y + dx * sin(a) + dy * cos(a))
    }
    static func corner(_ c: Corner, of r: PageMark.Rect, rotation: Double) -> PageMark.Point {
        let p: PageMark.Point = switch c {
        case .topLeft: PageMark.Point(r.x, r.y)
        case .topRight: PageMark.Point(r.maxX, r.y)
        case .bottomRight: PageMark.Point(r.maxX, r.maxY)
        case .bottomLeft: PageMark.Point(r.x, r.maxY)
        }
        return turn(p, around: r.center, by: rotation)
    }
    /// The upright box around a turned mark.
    static func bounds(_ m: PageMark) -> PageMark.Rect {
        guard m.rotation != 0 else { return m.rect }
        return PageMark.Rect(around: Corner.allCases.map { corner($0, of: m.rect, rotation: m.rotation) }) ?? m.rect
    }

    // MARK: Lines

    static func line(from a: PageMark.Point, to b: PageMark.Point) -> (rect: PageMark.Rect, rotation: Double) {
        let c = PageMark.Point((a.x + b.x) / 2, (a.y + b.y) / 2)
        return (PageMark.Rect(center: c, width: hypot(b.x - a.x, b.y - a.y), height: lineHeight), atan2(b.y - a.y, b.x - a.x) * 180 / .pi)
    }
    static func ends(_ m: PageMark) -> (start: PageMark.Point, end: PageMark.Point) {
        let c = m.rect.center
        return (turn(PageMark.Point(m.rect.x, c.y), around: c, by: m.rotation), turn(PageMark.Point(m.rect.maxX, c.y), around: c, by: m.rotation))
    }
    static func isLine(_ m: PageMark) -> Bool {
        if case let .shape(s, _, _) = m.kind { return s == .line || s == .arrow }
        return false
    }

    // MARK: Hit testing

    /// Whether a touch lands on a mark. `reach` makes thin marks easy to hit.
    static func hits(_ m: PageMark, _ p: PageMark.Point, reach: Double) -> Bool {
        switch m.kind {
        case let .ink(strokes):
            return strokes.contains { distance(from: p, to: $0.points) <= $0.width / 2 + reach }
        case let .highlight(r), let .underline(r), let .strikethrough(r):
            return r.contains { $0.grown(reach / 3).contains(p) }
        case let .shape(s, width, filled):
            if s == .line || s == .arrow { let e = ends(m); return distance(from: p, to: [e.start, e.end]) <= width / 2 + reach }
            let q = turn(p, around: m.rect.center, by: -m.rotation)
            // An outline can be tapped through its middle only when it is small, so things inside a big frame stay reachable.
            let hollow = !filled && min(m.rect.width, m.rect.height) > reach * 5
            return m.rect.grown(reach).contains(q) && !(hollow && m.rect.grown(-reach - width).contains(q))
        default:
            let q = turn(p, around: m.rect.center, by: -m.rotation)
            // Tiny marks still get a finger-sized target.
            return m.rect.grown(max(0, min(reach, (reach * 2 - min(m.rect.width, m.rect.height)) / 2 + reach / 4))).contains(q)
        }
    }
    static func distance(from p: PageMark.Point, to line: [PageMark.Point]) -> Double {
        guard let first = line.first else { return .infinity }
        guard line.count > 1 else { return hypot(p.x - first.x, p.y - first.y) }
        var best = Double.infinity
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i], dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
            let t = len == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len))
            best = min(best, hypot(p.x - a.x - dx * t, p.y - a.y - dy * t))
        }
        return best
    }

    // MARK: Changing

    static func moved(_ m: PageMark, _ dx: Double, _ dy: Double) -> PageMark {
        var n = m
        n.rect = m.rect.moved(dx, dy)
        switch m.kind {
        case let .ink(s): n.kind = .ink(s.map { PageMark.Stroke(points: $0.points.map { PageMark.Point($0.x + dx, $0.y + dy) }, width: $0.width) })
        case let .highlight(r): n.kind = .highlight(r.map { $0.moved(dx, dy) })
        case let .underline(r): n.kind = .underline(r.map { $0.moved(dx, dy) })
        case let .strikethrough(r): n.kind = .strikethrough(r.map { $0.moved(dx, dy) })
        default: break
        }
        return n
    }
    /// Grows or shrinks around the middle.
    static func scaled(_ m: PageMark, by factor: Double, minimum: Double = 8) -> PageMark {
        guard factor.isFinite, factor > 0 else { return m }
        let side = isLine(m) ? m.rect.width : min(m.rect.width, m.rect.height)
        let f = side * factor < minimum && factor < 1 ? min(1, minimum / max(0.001, side)) : factor
        return fitted(m, to: PageMark.Rect(center: m.rect.center, width: m.rect.width * f, height: isLine(m) ? m.rect.height : m.rect.height * f))
    }
    /// Puts a mark into another box, taking its contents along.
    static func fitted(_ m: PageMark, to r: PageMark.Rect) -> PageMark {
        var n = m
        n.rect = r
        let fx = m.rect.width > 0 ? r.width / m.rect.width : 1, fy = m.rect.height > 0 ? r.height / m.rect.height : 1
        switch m.kind {
        case let .ink(strokes):
            n.kind = .ink(strokes.map { s in
                PageMark.Stroke(points: s.points.map { PageMark.Point(r.x + ($0.x - m.rect.x) * fx, r.y + ($0.y - m.rect.y) * fy) }, width: s.width)
            })
        case let .text(t, size, bold, font):
            n.kind = .text(t, size: min(4000, max(4, size * fy)), bold: bold, font: font)
        default: break
        }
        return n
    }
    /// The box after pulling one corner to `p`. The corner across from it stays where it is.
    static func resized(_ r: PageMark.Rect, rotation: Double, corner: Corner, to p: PageMark.Point, keepsShape: Bool, minimum: Double = 12) -> PageMark.Rect {
        let fixed = self.corner(corner.opposite, of: r, rotation: rotation)
        // Both points as seen by the mark, before it was turned.
        let q = turn(p, around: fixed, by: -rotation)
        let right = corner == .topRight || corner == .bottomRight, down = corner == .bottomLeft || corner == .bottomRight
        var w = max(minimum, right ? q.x - fixed.x : fixed.x - q.x), h = max(minimum, down ? q.y - fixed.y : fixed.y - q.y)
        if keepsShape, r.width > 0, r.height > 0 {
            let f = max(w / r.width, h / r.height, minimum / min(r.width, r.height))
            w = r.width * f; h = r.height * f
        }
        let center = turn(PageMark.Point(fixed.x + (right ? w : -w) / 2, fixed.y + (down ? h : -h) / 2), around: fixed, by: rotation)
        return PageMark.Rect(center: center, width: w, height: h)
    }
    /// Turns to a nearby right angle if it is within a few degrees. Returns 0..<360.
    static func tidy(_ degrees: Double, within: Double = 4) -> Double {
        let d = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let near = (d / 90).rounded() * 90
        return abs(d - near) <= within ? near.truncatingRemainder(dividingBy: 360) : d
    }
    /// Keeps at least a little of a mark on the page, so it can always be reached again.
    static func kept(_ m: PageMark, on page: CGSize, inset: Double = 16) -> PageMark {
        let b = bounds(m), w = Double(page.width), h = Double(page.height)
        let ix = min(inset, b.width), iy = min(inset, b.height)
        let dx = b.maxX < ix ? ix - b.maxX : b.x > w - ix ? w - ix - b.x : 0
        let dy = b.maxY < iy ? iy - b.maxY : b.y > h - iy ? h - iy - b.y : 0
        return dx == 0 && dy == 0 ? m : moved(m, dx, dy)
    }
    /// The same mark on another page. On a page of another size it keeps its relative place. It shrinks if it has to,
    /// and when it was made larger for a huge page.
    static func copy(_ m: PageMark, to page: Int, from: CGSize, size: CGSize) -> PageMark {
        var n = m
        if from != size, from.width > 0, from.height > 0, size.width > 0, size.height > 0 {
            let b = m.rect, f = min(1, unit(size) / unit(from), Double(size.width) / max(1, b.width), Double(size.height) / max(1, b.height))
            if f < 1 { n = scaled(m, by: f) }
            let c = n.rect.center
            n = moved(n, c.x / Double(from.width) * Double(size.width) - c.x, c.y / Double(from.height) * Double(size.height) - c.y)
        }
        return PageMark(page: page, rect: n.rect, kind: n.kind, color: n.color, opacity: n.opacity, rotation: n.rotation)
    }
}
