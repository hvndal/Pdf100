import Foundation
import ToolModel

/// Tidies the boxes PDFKit reports for selected text.
enum TextPick {
    /// One box per line, left to right, without empty ones.
    static func lines(_ rects: [PageMark.Rect]) -> [PageMark.Rect] {
        var out: [PageMark.Rect] = []
        for r in rects.filter({ $0.width > 0.5 && $0.height > 0.5 }).sorted(by: { ($0.midY, $0.x) < ($1.midY, $1.x) }) {
            // Same line if the boxes overlap for more than half the height of the smaller one, and are close side by side.
            if let i = out.lastIndex(where: { o in
                let shared = min(o.maxY, r.maxY) - max(o.y, r.y)
                return shared > min(o.height, r.height) * 0.5 && r.x - o.maxX < max(o.height, r.height) * 2.5 && o.x - r.maxX < max(o.height, r.height) * 2.5
            }) { out[i] = out[i].joined(r) } else { out.append(r) }
        }
        return out
    }
    /// Drops matches that are already covered by an area that was marked before.
    static func fresh(_ found: [PageMark.Rect], notIn covered: [PageMark.Rect]) -> [PageMark.Rect] {
        found.filter { f in !covered.contains { c in c.grown(0.5).contains(PageMark.Point(f.x, f.y)) && c.grown(0.5).contains(PageMark.Point(f.maxX, f.maxY)) } }
    }
}

/// The paper and ink colors of a small part of a page, so replaced text looks at home.
enum ColorSample {
    /// `rgba` holds four bytes per pixel.
    static func paperAndInk(rgba: [UInt8]) -> (paper: String, ink: String)? {
        guard rgba.count >= 4 else { return nil }
        // Colors that are almost the same count together.
        var counts: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        for i in stride(from: 0, to: rgba.count - 3, by: 4) {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let key = (r >> 4) << 8 | (g >> 4) << 4 | b >> 4
            let c = counts[key] ?? (0, 0, 0, 0)
            counts[key] = (c.n + 1, c.r + r, c.g + g, c.b + b)
        }
        guard let paper = counts.max(by: { ($0.value.n, $0.key) < ($1.value.n, $1.key) })?.value else { return nil }
        func mean(_ c: (n: Int, r: Int, g: Int, b: Int)) -> (Int, Int, Int) { (c.r / c.n, c.g / c.n, c.b / c.n) }
        let p = mean(paper), total = rgba.count / 4
        // The ink is the color furthest from the paper that isn't just a stray pixel. Edges of letters are blends, so distance decides.
        var best: (d: Int, c: (Int, Int, Int))?
        for c in counts.values where c.n * 400 >= total {
            let m = mean(c), d = abs(m.0 - p.0) + abs(m.1 - p.1) + abs(m.2 - p.2)
            if d > (best?.d ?? 60) { best = (d, m) }
        }
        func hex(_ c: (Int, Int, Int)) -> String { String(format: "#%02X%02X%02X", c.0, c.1, c.2) }
        let dark = p.0 + p.1 + p.2 < 330
        return (hex(p), best.map { hex($0.c) } ?? (dark ? "#FFFFFF" : "#1B1A1C"))
    }
}
