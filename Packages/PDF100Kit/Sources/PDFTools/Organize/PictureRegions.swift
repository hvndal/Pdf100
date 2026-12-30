import Foundation

/// Finds where two gray pictures of the same size differ.
enum PictureRegions {
    struct Box: Equatable { var left, top, right, bottom: Int }

    /// `slack` is how far, in pixels, an edge may move before it counts.
    static func find(_ a: [UInt8], _ b: [UInt8], width w: Int, height h: Int, cell: Int = 8, slack: Int = 1) -> [Box] {
        guard w > 0, h > 0, a.count >= w * h, b.count >= w * h else { return [] }
        let columns = (w + cell - 1) / cell, rows = (h + cell - 1) / cell
        var hits = [Int](repeating: 0, count: columns * rows)
        /// True if nothing near (x, y) in `other` is like `v`.
        func missing(_ v: Int, _ other: [UInt8], _ x: Int, _ y: Int) -> Bool {
            for ny in max(0, y - slack)...min(h - 1, y + slack) { for nx in max(0, x - slack)...min(w - 1, x + slack) where abs(Int(other[ny * w + nx]) - v) <= 56 { return false } }
            return true
        }
        for y in 0..<h {
            for x in 0..<w {
                let p = Int(a[y * w + x]), q = Int(b[y * w + x])
                if abs(p - q) > 56, missing(p, b, x, y) || missing(q, a, x, y) { hits[(y / cell) * columns + x / cell] += 1 }
            }
        }
        // Join cells that touch, with one empty cell of leeway, into boxes.
        var seen = [Bool](repeating: false, count: hits.count), out: [Box] = []
        for start in 0..<hits.count where hits[start] > 1 && !seen[start] {
            seen[start] = true
            var stack = [start], l = columns, t = rows, r = 0, m = 0
            while let c = stack.popLast() {
                let x = c % columns, y = c / columns
                l = min(l, x); r = max(r, x); t = min(t, y); m = max(m, y)
                for ny in max(0, y - 2)...min(rows - 1, y + 2) {
                    for nx in max(0, x - 2)...min(columns - 1, x + 2) {
                        let n = ny * columns + nx
                        if hits[n] > 0, !seen[n] { seen[n] = true; stack.append(n) }
                    }
                }
            }
            out.append(Box(left: l * cell, top: t * cell, right: min(w, (r + 1) * cell), bottom: min(h, (m + 1) * cell)))
        }
        return out
    }

    /// How alike two small pictures are, 0 to 1, by where their dark areas lie.
    static func likeness(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let n = Double(a.count)
        let ma = a.reduce(0.0) { $0 + Double($1) } / n, mb = b.reduce(0.0) { $0 + Double($1) } / n
        var ab = 0.0, aa = 0.0, bb = 0.0
        for i in 0..<a.count { let x = Double(a[i]) - ma, y = Double(b[i]) - mb; ab += x * y; aa += x * x; bb += y * y }
        if aa / n < 1, bb / n < 1 { return abs(ma - mb) < 12 ? 1 : 0 } // both flat
        guard aa > 0, bb > 0 else { return 0 }
        return max(0, ab / (aa * bb).squareRoot())
    }
}
