import Foundation

/// Outlines as straight lines, and the cuts redaction needs.
enum ContentShapes {
    struct Subpath { var elements: [ContentPathElement]; var points: [ContentPoint]; var isClosed: Bool }

    /// Splits a path into subpaths, each also as a polyline within about 0.05 points of its curves.
    static func subpaths(_ path: [ContentPathElement]) -> [Subpath] {
        var out: [Subpath] = [], pen = ContentPoint(0, 0)
        for e in path {
            switch e {
            case let .move(p): out.append(Subpath(elements: [e], points: [p], isClosed: false)); pen = p
            case let .line(p):
                if out.isEmpty || out[out.count - 1].isClosed { out.append(Subpath(elements: [.move(pen)], points: [pen], isClosed: false)) }
                out[out.count - 1].elements.append(e); out[out.count - 1].points.append(p); pen = p
            case let .curve(a, b, c):
                if out.isEmpty || out[out.count - 1].isClosed { out.append(Subpath(elements: [.move(pen)], points: [pen], isClosed: false)) }
                out[out.count - 1].elements.append(e)
                let reach = max(abs(pen.x - 2 * a.x + b.x), abs(pen.y - 2 * a.y + b.y), abs(a.x - 2 * b.x + c.x), abs(a.y - 2 * b.y + c.y))
                let n = min(64, max(2, Int((reach * 15).squareRoot().rounded(.up))))
                for i in 1...n {
                    let t = Double(i) / Double(n), u = 1 - t
                    let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
                    out[out.count - 1].points.append(ContentPoint(w0 * pen.x + w1 * a.x + w2 * b.x + w3 * c.x, w0 * pen.y + w1 * a.y + w2 * b.y + w3 * c.y))
                }
                pen = c
            case .close:
                guard !out.isEmpty else { continue }
                out[out.count - 1].elements.append(e); out[out.count - 1].isClosed = true
                pen = out[out.count - 1].points[0]
            }
        }
        return out
    }

    /// The part of a line inside a rectangle, as positions from 0 to 1 along it.
    static func inside(_ a: ContentPoint, _ b: ContentPoint, _ r: ContentRect) -> (Double, Double)? {
        var t0 = 0.0, t1 = 1.0
        let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - r.left), (dx, r.right - a.x), (-dy, a.y - r.bottom), (dy, r.top - a.y)] {
            if p == 0 { if q <= 0 { return nil }; continue }
            let t = q / p
            if p < 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
        }
        return t0 < t1 ? (t0, t1) : nil
    }
    static func touches(_ s: Subpath, _ r: ContentRect, closing: Bool) -> Bool {
        for i in s.points.indices.dropLast() where inside(s.points[i], s.points[i + 1], r) != nil { return true }
        if s.points.count == 1 { return r.contains(s.points[0]) }
        if closing || s.isClosed, let a = s.points.last, let b = s.points.first { return inside(a, b, r) != nil }
        return false
    }

    /// The part of a polygon on one side of a line parallel to an axis.
    static func clip(_ p: [ContentPoint], vertical: Bool, at v: Double, keepBelow: Bool) -> [ContentPoint] {
        guard var last = p.last else { return [] }
        func side(_ q: ContentPoint) -> Double { let d = (vertical ? q.x : q.y) - v; return keepBelow ? -d : d }
        var out: [ContentPoint] = []
        for q in p {
            let a = side(last), b = side(q)
            if (a >= 0) != (b >= 0) {
                let t = a / (a - b)
                out.append(ContentPoint(last.x + (q.x - last.x) * t, last.y + (q.y - last.y) * t))
            }
            if b >= 0 { out.append(q) }
            last = q
        }
        return out
    }
    static func clip(_ p: [ContentPoint], to r: ContentRect) -> [ContentPoint] {
        var q = clip(p, vertical: true, at: r.left, keepBelow: false)
        q = clip(q, vertical: true, at: r.right, keepBelow: true)
        q = clip(q, vertical: false, at: r.bottom, keepBelow: false)
        return clip(q, vertical: false, at: r.top, keepBelow: true)
    }
    static func area(_ p: [ContentPoint]) -> Double {
        guard p.count > 2, var a = p.last else { return 0 }
        var s = 0.0
        for b in p { s += a.x * b.y - b.x * a.y; a = b }
        return abs(s) / 2
    }
    /// What is left of a filled polygon when a rectangle is taken out. The pieces share edges, so they must be filled as one path.
    static func subtract(_ r: ContentRect, from p: [ContentPoint]) -> [[ContentPoint]] {
        let middle = clip(clip(p, vertical: true, at: r.left, keepBelow: false), vertical: true, at: r.right, keepBelow: true)
        return [clip(p, vertical: true, at: r.left, keepBelow: true), clip(p, vertical: true, at: r.right, keepBelow: false),
                clip(middle, vertical: false, at: r.bottom, keepBelow: true), clip(middle, vertical: false, at: r.top, keepBelow: false)].filter { area($0) > 1e-6 }
    }
    /// What is left of a line when a rectangle is taken out.
    static func subtract(_ r: ContentRect, fromLine p: [ContentPoint]) -> [[ContentPoint]] {
        guard var last = p.first else { return [] }
        var out: [[ContentPoint]] = [[last]]
        for q in p.dropFirst() {
            if let (t0, t1) = inside(last, q, r) {
                func at(_ t: Double) -> ContentPoint { ContentPoint(last.x + (q.x - last.x) * t, last.y + (q.y - last.y) * t) }
                if t0 > 0 { out[out.count - 1].append(at(t0)) }
                out.append(t1 < 1 ? [at(t1), q] : [q])
            } else { out[out.count - 1].append(q) }
            last = q
        }
        return out.filter { $0.count > 1 }
    }
}
