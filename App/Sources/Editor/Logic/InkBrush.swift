import Foundation
import ToolModel

/// Turns finger movements into smooth lines.
enum InkBrush {
    struct Touch: Equatable { var x, y: Double; /// Seconds.
        var time: Double }
    /// A point of a line that changes width along the way.
    struct Dab: Equatable { var x, y, width: Double }

    /// A pen line: fast parts get thin, slow parts get thick, and both ends taper a little.
    static func signature(_ touches: [Touch], thin: Double = 1.4, thick: Double = 4.2) -> [Dab] {
        guard let first = touches.first else { return [] }
        let clean = spaced(touches, by: 1.2)
        guard clean.count > 1 else { return [Dab(x: first.x, y: first.y, width: thick)] }
        // Speed in points per second, then width, softened so it never jumps.
        var widths: [Double] = [], last = (thin + thick) / 2
        for i in clean.indices {
            let a = clean[max(0, i - 1)], b = clean[min(clean.count - 1, i + 1)]
            let speed = hypot(b.x - a.x, b.y - a.y) / max(0.001, b.time - a.time)
            let target = thick - (thick - thin) * min(1, speed / 1400)
            last += (target - last) * 0.35
            widths.append(last)
        }
        let taper = min(4, clean.count / 3)
        for i in 0..<taper {
            let f = 0.55 + 0.45 * Double(i) / Double(max(1, taper))
            widths[i] *= f; widths[widths.count - 1 - i] *= f
        }
        let nodes = clean.indices.map { Dab(x: clean[$0].x, y: clean[$0].y, width: widths[$0]) }
        return curve(nodes, step: 1.5)
    }

    /// A line of one width, as smooth points. `step` is the distance between them.
    static func smooth(_ points: [PageMark.Point], step: Double = 1.5) -> [PageMark.Point] {
        let touches = points.enumerated().map { Touch(x: $1.x, y: $1.y, time: Double($0)) }
        let clean = spaced(touches, by: step * 0.8)
        guard clean.count > 2 else { return clean.map { PageMark.Point($0.x, $0.y) } }
        return curve(clean.map { Dab(x: $0.x, y: $0.y, width: 1) }, step: step).map { PageMark.Point($0.x, $0.y) }
    }

    /// Drops points that are almost on top of each other, but always keeps both ends.
    private static func spaced(_ t: [Touch], by gap: Double) -> [Touch] {
        guard var last = t.first else { return [] }
        var out = [last]
        for p in t.dropFirst() where hypot(p.x - last.x, p.y - last.y) >= gap { out.append(p); last = p }
        if let end = t.last, end != out.last, hypot(end.x - last.x, end.y - last.y) > 0.01 {
            if out.count > 1, hypot(end.x - last.x, end.y - last.y) < gap { out[out.count - 1] = end } else { out.append(end) }
        }
        return out
    }
    /// A Catmull-Rom curve, which passes through every point that was drawn.
    private static func curve(_ n: [Dab], step: Double) -> [Dab] {
        guard n.count > 1, let first = n.first else { return n }
        var out = [first]
        for i in 0..<(n.count - 1) {
            let p0 = n[max(0, i - 1)], p1 = n[i], p2 = n[i + 1], p3 = n[min(n.count - 1, i + 2)]
            let pieces = max(1, Int((hypot(p2.x - p1.x, p2.y - p1.y) / step).rounded(.up)))
            for k in 1...pieces {
                let t = Double(k) / Double(pieces)
                out.append(Dab(x: blend(p0.x, p1.x, p2.x, p3.x, t), y: blend(p0.y, p1.y, p2.y, p3.y, t), width: p1.width + (p2.width - p1.width) * t))
            }
        }
        return out
    }
    private static func blend(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
        let linear = (c - a) * t
        let square = (2 * a - 5 * b + 4 * c - d) * t * t
        let cube = (3 * b - a - 3 * c + d) * t * t * t
        return 0.5 * (2 * b + linear + square + cube)
    }

    /// The box around a drawing, line widths included.
    static func bounds(_ strokes: [[Dab]]) -> PageMark.Rect? {
        let all = strokes.joined()
        guard let first = all.first else { return nil }
        var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
        for d in all {
            let r = d.width / 2
            x0 = min(x0, d.x - r); x1 = max(x1, d.x + r); y0 = min(y0, d.y - r); y1 = max(y1, d.y + r)
        }
        return PageMark.Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
