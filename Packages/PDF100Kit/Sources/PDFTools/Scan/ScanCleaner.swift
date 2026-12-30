import Foundation

/// Removes shadows, paper tint and specks from a photographed or scanned page.
///
/// It measures the paper's brightness across the page, divides by it, then pulls near-white to white and near-black to black.
struct ScanCleaner {
    enum Look: String { case color, gray, mono }
    var look: Look
    /// 0 to 1.
    var strength: Double
    var dpi: Double

    /// Cleans RGBX pixels in place, four bytes per dot.
    func clean(_ p: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int, rowBytes: Int) {
        guard w > 8, h > 8 else { return }
        let s = max(0.1, min(1, strength))
        flatten(p, w, h, rowBytes, amount: min(1, 0.5 + s), levels: levels(s))
        var light = luminance(p, w, h, rowBytes)
        despeckle(p, &light, w, h, rowBytes, s)
        if look != .mono { sharpen(p, light, w, h, rowBytes, amount: 0.25 + 0.5 * s) }
    }

    /// Black and white version of cleaned pixels.
    func threshold(_ p: UnsafePointer<UInt8>, width w: Int, height h: Int, rowBytes: Int) -> BitImage {
        var out = BitImage(width: w, height: h)
        var counts = [Int](repeating: 0, count: 256)
        for y in stride(from: 0, to: h, by: 2) { for x in stride(from: 0, to: w, by: 2) { counts[Self.light(p + y * rowBytes + x * 4)] += 1 } }
        // The paper is white by now, so the best cut lies between faint gray and mid gray. Stay in that range.
        let cut = max(120, min(190, Self.otsu(counts))) + Int((max(0.1, min(1, strength)) - 0.6) * 20)
        for y in 0..<h {
            let row = p + y * rowBytes
            for x in 0..<w where Self.light(row + x * 4) < cut { out.setBlack(x, y) }
        }
        return out
    }

    /// The level that best separates dark from light.
    static func otsu(_ counts: [Int]) -> Int {
        let total = counts.reduce(0, +)
        guard total > 0 else { return 128 }
        var sum = 0.0
        for (i, c) in counts.enumerated() { sum += Double(i) * Double(c) }
        var below = 0, sumBelow = 0.0, best = (level: 128, value: -1.0)
        for i in 0..<counts.count {
            below += counts[i]
            if below == 0 { continue }
            let above = total - below
            if above == 0 { break }
            sumBelow += Double(i) * Double(counts[i])
            let d = sumBelow / Double(below) - (sum - sumBelow) / Double(above)
            let value = Double(below) * Double(above) * d * d
            if value > best.value { best = (i + 1, value) }
        }
        return best.level
    }

    @inline(__always) private static func light(_ p: UnsafePointer<UInt8>) -> Int { (Int(p[0]) * 77 + Int(p[1]) * 150 + Int(p[2]) * 29) >> 8 }

    private func levels(_ s: Double) -> [UInt8] {
        let white = 255 * (1 - 0.03 - 0.15 * s), black = 255 * 0.28 * s
        return (0..<256).map { v in UInt8(max(0, min(255, (Double(v) - black) / (white - black) * 255))) }
    }

    // MARK: Paper

    /// The paper's color in each cell of a coarse grid.
    struct Paper { var columns, rows, cell: Int; var color: [Double] /* three per cell */ }

    static func paper(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ rowBytes: Int) -> Paper {
        let cell = max(8, min(w, h) / 48)
        let columns = (w + cell - 1) / cell, rows = (h + cell - 1) / cell
        var color = [Double](repeating: 255, count: columns * rows * 3)
        var bright = [Double](repeating: 0, count: columns * rows), even = [Bool](repeating: true, count: columns * rows)
        var counts = [Int](repeating: 0, count: 256)
        let hop = max(1, cell / 16)
        for cy in 0..<rows {
            for cx in 0..<columns {
                for i in 0..<256 { counts[i] = 0 }
                let x1 = min(w, (cx + 1) * cell), y1 = min(h, (cy + 1) * cell)
                var n = 0
                for y in stride(from: cy * cell, to: y1, by: hop) { for x in stride(from: cx * cell, to: x1, by: hop) { counts[light(p + y * rowBytes + x * 4)] += 1; n += 1 } }
                // Even in dense text, a fifth of the dots are bare paper.
                var seen = 0, level = 255, top = -1
                while level > 0 {
                    seen += counts[level]
                    if top < 0, seen * 50 >= n { top = level }
                    if seen * 5 >= n { break }
                    level -= 1
                }
                var r = 0, g = 0, b = 0, m = 0
                for y in stride(from: cy * cell, to: y1, by: hop) {
                    for x in stride(from: cx * cell, to: x1, by: hop) {
                        let q = p + y * rowBytes + x * 4
                        if light(q) >= level { r += Int(q[0]); g += Int(q[1]); b += Int(q[2]); m += 1 }
                    }
                }
                let i = cy * columns + cx
                bright[i] = Double(level)
                // Paper is even. In a photo the brightest dots differ a lot.
                even[i] = Double(top - level) < 0.16 * Double(max(level, 60))
                color[i * 3] = Double(r) / Double(max(1, m)); color[i * 3 + 1] = Double(g) / Double(max(1, m)); color[i * 3 + 2] = Double(b) / Double(max(1, m))
            }
        }
        // Shadows fall off gently. A photo or a dark box starts abruptly, so it isn't paper and takes its neighbors' color.
        let sorted = bright.sorted()
        let typical = sorted[sorted.count * 9 / 10]
        var known = bright.indices.map { even[$0] && bright[$0] >= typical * 0.85 }
        if !known.contains(true) { known = bright.map { $0 >= typical * 0.85 } }
        var queue = known.indices.filter { known[$0] }, at = 0
        func neighbors(_ i: Int) -> [Int] {
            let x = i % columns, y = i / columns
            var out: [Int] = []
            if x > 0 { out.append(i - 1) }
            if x + 1 < columns { out.append(i + 1) }
            if y > 0 { out.append(i - columns) }
            if y + 1 < rows { out.append(i + columns) }
            return out
        }
        while at < queue.count {
            let i = queue[at]; at += 1
            for n in neighbors(i) where !known[n] && even[n] && bright[n] >= bright[i] * 0.8 && bright[n] > 40 { known[n] = true; queue.append(n) }
        }
        // Light changes across a page, the color of the paper hardly does. One tint for all keeps colored print and photos in their own colors.
        var tint = [1.0, 1.0, 1.0]
        for c in 0..<3 {
            let shares = known.indices.filter { known[$0] && bright[$0] > 0 }.map { color[$0 * 3 + c] / bright[$0] }.sorted()
            if !shares.isEmpty { tint[c] = shares[shares.count / 2] }
        }
        for i in known.indices where known[i] { for c in 0..<3 { color[i * 3 + c] = min(255, bright[i] * tint[c]) } }
        at = 0
        var filled = known
        while at < queue.count {
            let i = queue[at]; at += 1
            for n in neighbors(i) where !filled[n] {
                let around = neighbors(n).filter { filled[$0] }
                for c in 0..<3 { color[n * 3 + c] = around.map { color[$0 * 3 + c] }.reduce(0, +) / Double(max(1, around.count)) }
                filled[n] = true; queue.append(n)
            }
        }
        var smooth = color
        for _ in 0..<2 {
            for i in 0..<(columns * rows) {
                let near = neighbors(i)
                for c in 0..<3 {
                    var sum = color[i * 3 + c] * 2
                    for n in near { sum += color[n * 3 + c] }
                    smooth[i * 3 + c] = sum / Double(near.count + 2)
                }
            }
            color = smooth
        }
        return Paper(columns: columns, rows: rows, cell: cell, color: color)
    }

    private func flatten(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ rowBytes: Int, amount: Double, levels: [UInt8]) {
        let paper = Self.paper(p, w, h, rowBytes)
        let columns = paper.columns, rows = paper.rows, cell = paper.cell
        // Gains as whole numbers, 1024 meaning "leave it".
        let gain: [Int] = paper.color.map { c in
            let target = 255 / max(24, c)
            return Int((1 + (target - 1) * amount) * 1024)
        }
        gain.withUnsafeBufferPointer { g in
            levels.withUnsafeBufferPointer { table in
                var line = [Int](repeating: 0, count: columns * 3)
                line.withUnsafeMutableBufferPointer { l in
                    for y in 0..<h {
                        // Blend between the two nearest rows of cells, then along the row.
                        let fy = min(rows * 256 - 256, max(0, (y * 256 + 128) / cell - 128))
                        let y0 = fy >> 8, y1 = min(rows - 1, y0 + 1), ty = fy & 255
                        for i in 0..<(columns * 3) { l[i] = (g[y0 * columns * 3 + i] * (256 - ty) + g[y1 * columns * 3 + i] * ty) >> 8 }
                        let row = p + y * rowBytes
                        for x in 0..<w {
                            let fx = min(columns * 256 - 256, max(0, (x * 256 + 128) / cell - 128))
                            let a = (fx >> 8) * 3, b = min(columns - 1, (fx >> 8) + 1) * 3, t = fx & 255
                            let q = row + x * 4
                            for c in 0..<3 {
                                let k = (l[a + c] * (256 - t) + l[b + c] * t) >> 8
                                q[c] = table[min(255, (Int(q[c]) * k) >> 10)]
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Specks and edges

    private func luminance(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ rowBytes: Int) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            for y in 0..<h { let row = p + y * rowBytes; for x in 0..<w { out[y * w + x] = UInt8(Self.light(row + x * 4)) } }
            count = w * h
        }
    }

    /// Erases dark dots too small to be part of a letter. A full stop at 300 dots per inch covers about 25 dots, this stops at 12.
    private func despeckle(_ p: UnsafeMutablePointer<UInt8>, _ light: inout [UInt8], _ w: Int, _ h: Int, _ rowBytes: Int, _ s: Double) {
        let limit = Int((dpi / 300) * (dpi / 300) * (2 + 10 * s))
        guard limit >= 1 else { return }
        var state = [UInt8](repeating: 0, count: w * h) // 1: seen, 2: part of something bigger
        var spot: [Int] = []
        light.withUnsafeMutableBufferPointer { l in
            state.withUnsafeMutableBufferPointer { st in
                for y in 1..<(h - 1) {
                    for x in 1..<(w - 1) where l[y * w + x] < 200 && st[y * w + x] == 0 {
                        spot.removeAll(keepingCapacity: true)
                        spot.append(y * w + x); st[y * w + x] = 1
                        var at = 0, big = false
                        while at < spot.count, !big {
                            let i = spot[at]; at += 1
                            let cx = i % w, cy = i / w
                            guard cx > 0, cy > 0, cx < w - 1, cy < h - 1 else { continue }
                            for d in [-w - 1, -w, -w + 1, -1, 1, w - 1, w, w + 1] where l[i + d] < 200 {
                                if st[i + d] == 2 { big = true; break }
                                if st[i + d] == 0 { st[i + d] = 1; spot.append(i + d) }
                            }
                            if spot.count > limit { big = true }
                        }
                        if big { for i in spot { st[i] = 2 }; continue }
                        for i in spot {
                            l[i] = 255
                            let q = p + (i / w) * rowBytes + (i % w) * 4
                            q[0] = 255; q[1] = 255; q[2] = 255
                        }
                    }
                }
            }
        }
    }

    private func sharpen(_ p: UnsafeMutablePointer<UInt8>, _ light: [UInt8], _ w: Int, _ h: Int, _ rowBytes: Int, amount: Double) {
        let k = Int(amount * 256)
        light.withUnsafeBufferPointer { l in
            for y in 1..<(h - 1) {
                let row = p + y * rowBytes
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let edge = Int(l[i]) * 4 - Int(l[i - 1]) - Int(l[i + 1]) - Int(l[i - w]) - Int(l[i + w])
                    if edge > -12, edge < 12 { continue }
                    let d = (edge * k) >> 10
                    let q = row + x * 4
                    for c in 0..<3 { q[c] = UInt8(max(0, min(255, Int(q[c]) + d))) }
                }
            }
        }
    }
}
