import Foundation

/// Keeps only the pen strokes of a photo of a signature. The paper, its shadows and the edges of the photo become transparent.
enum InkMask {
    struct Result { var alpha: [UInt8]; var width, height: Int }

    /// `gray` holds one byte per pixel, top row first. Returns nil if no ink is found.
    static func extract(gray: [UInt8], width: Int, height: Int) -> Result? {
        guard width >= 16, height >= 16, gray.count >= width * height else { return nil }
        let paper = background(gray, width, height)
        // How dark a pixel is compared with the paper around it. Shadows darken both, so they cancel out.
        var alpha = [UInt8](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let ratio = Double(gray[i]) / max(1, paper[i])
            let t = min(1, max(0, (0.80 - ratio) / 0.30))
            alpha[i] = UInt8((t * t * (3 - 2 * t) * 255).rounded())
        }
        clean(&alpha, width, height)
        var x0 = width, x1 = -1, y0 = height, y1 = -1
        for y in 0..<height { for x in 0..<width where alpha[y * width + x] > 40 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 - x0 >= 8, y1 - y0 >= 4 else { return nil }
        let pad = max(2, (x1 - x0) / 60)
        x0 = max(0, x0 - pad); y0 = max(0, y0 - pad); x1 = min(width - 1, x1 + pad); y1 = min(height - 1, y1 + pad)
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        var cut = [UInt8](); cut.reserveCapacity(w * h)
        for y in y0...y1 { cut.append(contentsOf: alpha[(y * width + x0)...(y * width + x1)]) }
        return Result(alpha: cut, width: w, height: h)
    }

    /// The brightness of the paper at every pixel: the bright part of each block, spread to its neighbors, then blended.
    private static func background(_ g: [UInt8], _ w: Int, _ h: Int) -> [Double] {
        let size = max(8, min(w, h) / 24), bw = (w + size - 1) / size, bh = (h + size - 1) / size
        var blocks = [Double](repeating: 0, count: bw * bh)
        for by in 0..<bh { for bx in 0..<bw {
            var histogram = [Int](repeating: 0, count: 256), n = 0
            for y in (by * size)..<min(h, (by + 1) * size) { for x in (bx * size)..<min(w, (bx + 1) * size) { histogram[Int(g[y * w + x])] += 1; n += 1 } }
            var left = n / 5, level = 255
            while level > 0 { left -= histogram[level]; if left <= 0 { break }; level -= 1 }
            blocks[by * bw + bx] = Double(level)
        } }
        // A block full of ink borrows from the brightest block next to it.
        var wide = blocks
        for by in 0..<bh { for bx in 0..<bw {
            for ny in max(0, by - 1)...min(bh - 1, by + 1) { for nx in max(0, bx - 1)...min(bw - 1, bx + 1) { wide[by * bw + bx] = max(wide[by * bw + bx], blocks[ny * bw + nx] * 0.96) } }
        } }
        var out = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            let fy = min(Double(bh - 1), max(0, (Double(y) + 0.5) / Double(size) - 0.5)), y0 = Int(fy), y1 = min(bh - 1, y0 + 1), ty = fy - Double(y0)
            for x in 0..<w {
                let fx = min(Double(bw - 1), max(0, (Double(x) + 0.5) / Double(size) - 0.5)), x0 = Int(fx), x1 = min(bw - 1, x0 + 1), tx = fx - Double(x0)
                let top = wide[y0 * bw + x0] * (1 - tx) + wide[y0 * bw + x1] * tx, bottom = wide[y1 * bw + x0] * (1 - tx) + wide[y1 * bw + x1] * tx
                out[y * w + x] = top * (1 - ty) + bottom * ty
            }
        }
        return out
    }

    /// Removes dust, and anything that runs off the picture, such as the edge of the sheet or a thumb.
    private static func clean(_ a: inout [UInt8], _ w: Int, _ h: Int) {
        var seen = [Bool](repeating: false, count: w * h), stack: [Int] = []
        let dust = max(6, w * h / 40_000)
        for start in 0..<(w * h) where a[start] > 40 && !seen[start] {
            var part: [Int] = [], touchesEdge = false
            stack.append(start); seen[start] = true
            while let i = stack.popLast() {
                part.append(i)
                let x = i % w, y = i / w
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touchesEdge = true }
                for ny in max(0, y - 1)...min(h - 1, y + 1) { for nx in max(0, x - 1)...min(w - 1, x + 1) {
                    let j = ny * w + nx
                    if !seen[j], a[j] > 40 { seen[j] = true; stack.append(j) }
                } }
            }
            if touchesEdge || part.count < dust { for i in part { a[i] = 0 } }
        }
        // Faint pixels that no longer belong to a stroke.
        let kept = a
        for y in 0..<h { for x in 0..<w where kept[y * w + x] > 0 && kept[y * w + x] <= 40 {
            var near = false
            for ny in max(0, y - 1)...min(h - 1, y + 1) { for nx in max(0, x - 1)...min(w - 1, x + 1) where kept[ny * w + nx] > 40 { near = true } }
            if !near { a[y * w + x] = 0 }
        } }
    }
}
