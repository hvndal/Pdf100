import Foundation

/// A small grayscale picture for measuring pages. 0 is black.
struct GrayMap {
    let width, height: Int
    var pixels: [UInt8]
    init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }
    init(width: Int, height: Int, fill: UInt8 = 255) { self.init(width: width, height: height, pixels: [UInt8](repeating: fill, count: width * height)) }

    /// 1 where a dot is clearly darker than what surrounds it, so shadows and tinted paper don't count.
    func ink(window: Int, offset: Int) -> [UInt8] {
        let w = width, h = height
        var out = [UInt8](repeating: 0, count: w * h)
        guard w > 2, h > 2 else { return out }
        let r = max(2, window / 2)
        // Column sums over a sliding band of rows, then a sliding sum along the row.
        var columns = [Int](repeating: 0, count: w)
        pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                columns.withUnsafeMutableBufferPointer { c in
                    for y in 0..<min(r, h) { for x in 0..<w { c[x] += Int(p[y * w + x]) } }
                    for y in 0..<h {
                        if y + r < h { let row = (y + r) * w; for x in 0..<w { c[x] += Int(p[row + x]) } }
                        if y - r - 1 >= 0 { let row = (y - r - 1) * w; for x in 0..<w { c[x] -= Int(p[row + x]) } }
                        let rows = min(h - 1, y + r) - max(0, y - r) + 1
                        var sum = 0
                        for x in 0..<min(r, w) { sum += c[x] }
                        for x in 0..<w {
                            if x + r < w { sum += c[x + r] }
                            if x - r - 1 >= 0 { sum -= c[x - r - 1] }
                            let count = rows * (min(w - 1, x + r) - max(0, x - r) + 1)
                            if (Int(p[y * w + x]) + offset) * count < sum { o[y * w + x] = 1 }
                        }
                    }
                }
            }
        }
        return out
    }
}

/// Finds how far a scan is tilted.
enum Skew {
    static let limit = 15.0

    /// Degrees by which lines climb to the right, or nil if there are no clear lines to measure.
    static func angle(_ map: GrayMap) -> Double? {
        let w = map.width, h = map.height
        guard w >= 80, h >= 80 else { return nil }
        let ink = map.ink(window: max(15, min(w, h) / 25), offset: 22)
        // The lower edge of dark shapes: letters stand on a line, so these edges line up sharply.
        var points: [(x: Double, y: Double)] = []
        let mx = w / 25, my = h / 25
        for y in my..<(h - my - 1) {
            for x in mx..<(w - mx) where ink[y * w + x] == 1 && ink[(y + 1) * w + x] == 0 { points.append((Double(x), Double(y))) }
        }
        guard points.count >= 150 else { return nil }
        if points.count > 40_000 {
            let step = Double(points.count) / 40_000
            points = (0..<40_000).map { points[Int(Double($0) * step)] }
        }
        let reach = Int(Double(w) * tan(limit * 1.1 * .pi / 180)) + 2
        var rows = [Int32](repeating: 0, count: h + 2 * reach + 2)
        func score(_ degrees: Double) -> Double {
            let slope = tan(degrees * .pi / 180)
            for i in rows.indices { rows[i] = 0 }
            points.withUnsafeBufferPointer { p in
                rows.withUnsafeMutableBufferPointer { r in for q in p { r[Int(q.y + q.x * slope + 0.5) + reach] += 1 } }
            }
            var total = 0.0
            for i in 1..<rows.count { let d = Double(rows[i] - rows[i - 1]); total += d * d }
            return total
        }
        var coarse: [(angle: Double, score: Double)] = []
        var a = -limit
        while a <= limit { coarse.append((a, score(a))); a += 0.5 }
        guard let top = coarse.max(by: { $0.score < $1.score }) else { return nil }
        var best = top
        for step in [0.1, 0.02] {
            let center = best.angle
            for k in -5...5 {
                let angle = center + Double(k) * step
                let s = score(angle)
                if s > best.score { best = (angle, s) }
            }
        }
        // Lines give a tall, narrow peak. Photos and noise score about the same at every angle.
        let far = coarse.filter { abs($0.angle - best.angle) > 2 }.map(\.score).sorted()
        guard !far.isEmpty else { return nil }
        let usual = far[far.count / 2]
        guard best.score > usual * 1.6, abs(best.angle) < limit - 0.3 else { return nil }
        return best.angle
    }
}

/// Tells empty sheets from printed ones.
enum BlankTest {
    /// Works on a render of about 72 dots per inch. Edge shadows, punch holes, folds, dust and show-through don't count as content.
    static func isBlank(_ map: GrayMap) -> Bool {
        let w = map.width, h = map.height
        guard w > 20, h > 20 else { return true }
        let ink = map.ink(window: max(15, min(w, h) / 12), offset: 40)
        let mx = w * 7 / 100, my = h * 4 / 100
        let xs = mx..<(w - mx), ys = my..<(h - my)
        // A streak from a dirty scanner, or a fold, runs across most of the sheet.
        let badColumns = Set(xs.filter { x in ys.reduce(0) { $0 + Int(ink[$1 * w + x]) } > ys.count / 2 })
        let badRows = Set(ys.filter { y in xs.reduce(0) { $0 + Int(ink[y * w + $1]) } > xs.count / 2 })
        var count = 0
        for y in ys where !badRows.contains(y) {
            for x in xs where ink[y * w + x] == 1 && !badColumns.contains(x) {
                var near = 0
                for dy in -1...1 { for dx in -1...1 { near += Int(ink[(y + dy) * w + x + dx]) } }
                if near >= 3 { count += 1 }
            }
        }
        // A page with only a page number has about this much ink at 72 dots per inch.
        return Double(count) < max(12, Double(xs.count * ys.count) * 0.00005)
    }
}

/// Finds the fold between two facing pages.
enum Gutter {
    enum Reason { case shadow, gap, middle }
    /// The position of the fold as a fraction of the width.
    static func find(_ map: GrayMap) -> (position: Double, reason: Reason) {
        let w = map.width, h = map.height
        guard w >= 60, h >= 30 else { return (0.5, .middle) }
        // The brightness most of a column reaches. Text only covers part of a column, a fold's shadow covers all of it.
        var level = [Double](repeating: 0, count: w)
        var counts = [Int](repeating: 0, count: 256)
        let rows = (h / 12)..<(h - h / 12)
        for x in 0..<w {
            for i in 0..<256 { counts[i] = 0 }
            for y in rows { counts[Int(map.pixels[y * w + x])] += 1 }
            var seen = 0, v = 255
            while v > 0 { seen += counts[v]; if seen * 10 >= rows.count * 3 { break }; v -= 1 }
            level[x] = Double(v)
        }
        let from = Int(Double(w) * 0.36), to = Int(Double(w) * 0.64), reach = max(4, w * 7 / 100)
        var best = (x: w / 2, value: 0.0)
        for x in from..<to {
            let here = (level[x - 1] + level[x] + level[x + 1]) / 3
            let left = level[(x - reach - 3)..<(x - reach + 3)].reduce(0, +) / 6
            let right = level[(x + reach - 3)..<(x + reach + 3)].reduce(0, +) / 6
            let depth = min(left, right) - here
            let offCenter = abs(Double(x) / Double(w) - 0.5)
            let value = depth * (1 - offCenter * 2)
            if value > best.value { best = (x, value) }
        }
        if best.value > 7 { return (Double(best.x) / Double(w) + 0.5 / Double(w), .shadow) }

        // No shadow: the empty strip between the two text blocks.
        let ink = map.ink(window: max(15, min(w, h) / 20), offset: 30)
        var gap = (middle: 0.5, score: 0.0), start = -1
        for x in from...to {
            let marks = x < to ? rows.reduce(0) { $0 + Int(ink[$1 * w + x]) } : Int.max
            if marks <= rows.count / 200 { if start < 0 { start = x } } else if start >= 0 {
                let width = Double(x - start) / Double(w), middle = Double(x + start) / 2 / Double(w)
                let score = width * (1 - 3 * abs(middle - 0.5))
                if width > 0.012, score > gap.score { gap = (middle, score) }
                start = -1
            }
        }
        guard gap.score > 0 else { return (0.5, .middle) }
        return (gap.middle, .gap)
    }
}

/// Decides which way is up from text read at four turns.
enum UprightVote {
    struct Reading {
        /// Letters and digits, each counted by how sure the reader was.
        var weight: Double
        var characters: Int
        /// Ink above and below the bodies of small letters.
        var above = 0.0, below = 0.0
        /// Latin, Greek and Cyrillic text has far more strokes going up (b, d, h, l, capitals) than down (g, p, y).
        var looksUpsideDown: Bool { below > above * 1.3 && below > 60 }
        var looksUpright: Bool { above > below * 1.3 && above > 60 }
    }
    /// True if the first reading alone settles it, so the other turns needn't be tried.
    /// A reader may manage upside-down text too, so the shape of the letters has to agree.
    static func isClear(_ r: Reading) -> Bool { r.characters >= 60 && r.weight >= Double(r.characters) * 0.8 && !r.looksUpsideDown }
    /// Quarter turns clockwise that make the page upright, or nil if it can't be told. `readings` are for 0, 90, 180 and 270 degrees.
    static func decide(_ readings: [Reading]) -> Int? {
        guard let most = readings.map(\.weight).max(), most >= 8 else { return nil }
        let close = readings.indices.filter { readings[$0].weight * 1.35 >= most }
        if close.count == 1 { return close[0] }
        let upright = close.filter { readings[$0].looksUpright }
        return upright.count == 1 && close.allSatisfy { $0 == upright[0] || readings[$0].looksUpsideDown } ? upright[0] : nil
    }

    /// Measures strokes above and below the letter bodies of one line. The box is in dots from the top left.
    static func strokes(_ ink: [UInt8], width: Int, height: Int, left: Int, top: Int, right: Int, bottom: Int) -> (above: Double, below: Double) {
        let extra = max(1, (bottom - top) / 8)
        let x0 = max(0, left), x1 = min(width, right), y0 = max(0, top - extra), y1 = min(height, bottom + extra)
        guard x1 - x0 > 20, y1 - y0 >= 8 else { return (0, 0) }
        let rows = (y0..<y1).map { y in (x0..<x1).reduce(0) { $0 + Int(ink[y * width + $1]) } }
        guard let most = rows.max(), most > 0 else { return (0, 0) }
        // The body is the stretch around the darkest row where most letters have ink.
        guard let first = rows.firstIndex(where: { $0 * 2 >= most }), let last = rows.lastIndex(where: { $0 * 2 >= most }) else { return (0, 0) }
        // The row next to the body still holds rounded letter edges.
        let above = rows[..<max(0, first - 1)].reduce(0, +), below = rows[min(rows.count, last + 2)...].reduce(0, +)
        return (Double(above), Double(below))
    }
}
