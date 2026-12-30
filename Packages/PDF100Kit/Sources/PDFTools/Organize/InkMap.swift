import Foundation

/// Finds what is drawn on a gray picture of a page and ignores what a scanner adds.
struct InkMap {
    let width, height: Int
    /// The most common gray level of the page.
    let paper: Int
    private var ink: [Bool]

    /// `pixels` is one byte per pixel, rows from the top. `contrast` is how far from the paper color counts as ink.
    init(_ pixels: UnsafeBufferPointer<UInt8>, width: Int, height: Int, rowBytes: Int, contrast: Int = 40) {
        self.width = width; self.height = height
        var histogram = [Int](repeating: 0, count: 256)
        for y in 0..<height { let row = y * rowBytes; for x in 0..<width { histogram[Int(pixels[row + x])] += 1 } }
        // Seventeen neighbouring levels together, because the grain of a scan spreads its paper over many and a flat black block sits on one.
        var best = 255, most = -1
        for v in 0...255 {
            let near = max(0, v - 8)...min(255, v + 8), n = near.reduce(0) { $0 + histogram[$1] }
            if n > most { most = n; best = near.reduce(0) { $0 + $1 * histogram[$1] } / max(1, n) }
        }
        paper = best
        var map = [Bool](repeating: false, count: width * height)
        for y in 0..<height { let row = y * rowBytes; for x in 0..<width where abs(Int(pixels[row + x]) - best) > contrast { map[y * width + x] = true } }
        ink = map
    }

    struct Blob { var left, top, right, bottom, count: Int; var touchesEdge: Bool
        var width: Int { right - left + 1 }
        var height: Int { bottom - top + 1 }
    }
    /// Connected areas of ink, diagonals included.
    private func blobs(_ body: (Blob, [Int]) -> Void) {
        var seen = [Bool](repeating: false, count: ink.count), stack: [Int] = [], members: [Int] = []
        for start in 0..<ink.count where ink[start] && !seen[start] {
            seen[start] = true; stack = [start]; members.removeAll(keepingCapacity: true)
            var b = Blob(left: width, top: height, right: 0, bottom: 0, count: 0, touchesEdge: false)
            while let p = stack.popLast() {
                members.append(p)
                let x = p % width, y = p / width
                b.left = min(b.left, x); b.right = max(b.right, x); b.top = min(b.top, y); b.bottom = max(b.bottom, y); b.count += 1
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        let q = ny * width + nx
                        if ink[q], !seen[q] { seen[q] = true; stack.append(q) }
                    }
                }
            }
            b.touchesEdge = b.left <= 1 || b.top <= 1 || b.right >= width - 2 || b.bottom >= height - 2
            body(b, members)
        }
    }

    /// How much ink is left after dust, shadows along the edge and punch holes are taken away.
    /// `scale` is pixels per point. `strict` ignores nothing.
    func content(scale: Double = 1, strict: Bool = false) -> (pixels: Int, share: Double) {
        guard width > 0, height > 0 else { return (0, 0) }
        var total = 0
        // A shadow is at most this deep.
        let bandX = max(2, width * 6 / 100), bandY = max(2, height * 6 / 100)
        blobs { b, members in
            if strict { total += b.count; return }
            if Double(b.count) <= 3 * scale * scale { return }
            if b.touchesEdge {
                total += members.reduce(0) { n, p in
                    let x = p % width, y = p / width
                    return n + (x >= bandX && x < width - bandX && y >= bandY && y < height - bandY ? 1 : 0)
                }
                return
            }
            // Punch holes: round, 4 to 9 mm wide, close to an edge.
            let w = Double(b.width) / scale, h = Double(b.height) / scale
            let nearSide = (b.left + b.right) / 2 < width * 12 / 100 || (b.left + b.right) / 2 > width * 88 / 100
            let nearEnd = (b.top + b.bottom) / 2 < height * 9 / 100 || (b.top + b.bottom) / 2 > height * 91 / 100
            if (11...26).contains(w), (11...26).contains(h), max(w, h) / min(w, h) < 1.35, nearSide || nearEnd,
               Double(b.count) / Double(b.width * b.height) > 0.68 { return }
            total += b.count
        }
        return (total, Double(total) / Double(width * height))
    }

    /// True if the page is empty for practical purposes. A page that is dark all over isn't: someone colored it.
    func isBlank(_ sensitivity: String, scale: Double = 1) -> Bool {
        guard paper >= 150 else { return false }
        switch sensitivity {
        case "strict": return content(scale: scale, strict: true).pixels == 0
        case "loose": return content(scale: scale).share <= 0.002
        default: return content(scale: scale).share <= 0.00003
        }
    }

    /// The box around the content, in pixels from the top left, or nil if there is none. Specks of one or two pixels and thin shadows along the edge don't count.
    func bounds(scale: Double) -> (left: Int, top: Int, right: Int, bottom: Int)? {
        var box: (left: Int, top: Int, right: Int, bottom: Int)?
        let bandX = max(2, width * 3 / 100), bandY = max(2, height * 3 / 100)
        blobs { b, _ in
            if Double(b.count) <= 1.5 * scale * scale { return }
            if b.touchesEdge, b.right < bandX || b.left >= width - bandX || b.bottom < bandY || b.top >= height - bandY { return }
            guard let o = box else { box = (b.left, b.top, b.right + 1, b.bottom + 1); return }
            box = (min(o.left, b.left), min(o.top, b.top), max(o.right, b.right + 1), max(o.bottom, b.bottom + 1))
        }
        return box
    }
}
