import Foundation
import QPDFKit

/// What to do with every color of a page. Works on rows of RGBx bytes.
enum ColorRecipe {
    case gray, dark, sepia, invert
    /// Each from -100 to 100.
    case adjust(brightness: Double, contrast: Double, saturation: Double)

    /// Rec. 601 brightness, the usual way to turn colors into gray.
    static func luma(_ r: Int, _ g: Int, _ b: Int) -> Int { (r * 299 + g * 587 + b * 114 + 500) / 1000 }

    /// Changes the picture in place, except inside `keep`, which are boxes in pixels from the top left.
    func apply(_ p: UnsafeMutablePointer<UInt8>, width: Int, height: Int, rowBytes: Int, keep: [PictureRegions.Box] = []) {
        let table = table
        for y in 0..<height {
            let row = p + y * rowBytes
            let skips = keep.filter { $0.top <= y && y < $0.bottom }
            var x = 0
            while x < width {
                if let s = skips.first(where: { $0.left <= x && x < $0.right }) { x = s.right; continue }
                let q = row + x * 4
                let (r, g, b) = one(Int(q[0]), Int(q[1]), Int(q[2]), table)
                q[0] = r; q[1] = g; q[2] = b
                x += 1
            }
        }
    }
    /// Brightness and contrast for one channel, worked out once.
    private var table: [Int] {
        guard case .adjust(let brightness, let contrast, _) = self else { return [] }
        let c = contrast >= 0 ? 1 + contrast / 100 * 2 : 1 + contrast / 100 * 0.8, b = brightness / 100 * 128
        return (0...255).map { min(255, max(0, Int(((Double($0) - 128) * c + 128 + b).rounded()))) }
    }
    private func one(_ r: Int, _ g: Int, _ b: Int, _ table: [Int]) -> (UInt8, UInt8, UInt8) {
        switch self {
        case .gray:
            let y = UInt8(Self.luma(r, g, b))
            return (y, y, y)
        case .invert: return (UInt8(255 - r), UInt8(255 - g), UInt8(255 - b))
        case .dark:
            // Light becomes dark and the other way round, but red stays red and blue stays blue. White ends as a soft black.
            let shift = 255 - max(r, g, b) - min(r, g, b)
            func soft(_ v: Int) -> UInt8 { UInt8(24 + (v + shift) * 211 / 255) }
            return (soft(r), soft(g), soft(b))
        case .sepia:
            func mix(_ v: Int, _ ink: Int, _ paper: Int) -> UInt8 { UInt8(ink + v * (paper - ink) / 255) }
            return (mix(r, 58, 247), mix(g, 44, 236), mix(b, 32, 215))
        case .adjust(_, _, let saturation):
            let y = Self.luma(r, g, b), s = Int(((1 + saturation / 100) * 256).rounded())
            func change(_ v: Int) -> UInt8 { UInt8(table[min(255, max(0, y + (v - y) * s / 256))]) }
            return (change(r), change(g), change(b))
        }
    }
    /// True if most of a region is close to white: a scan or a screenshot of text, not a photo.
    static func looksLikePaper(_ p: UnsafeMutablePointer<UInt8>, rowBytes: Int, _ b: PictureRegions.Box) -> Bool {
        var light = 0, seen = 0
        for y in stride(from: b.top, to: b.bottom, by: 3) {
            for x in stride(from: b.left, to: b.right, by: 3) {
                let q = p + y * rowBytes + x * 4
                seen += 1
                if min(q[0], q[1], q[2]) > 215 { light += 1 }
            }
        }
        return seen == 0 || light * 100 > seen * 45
    }
}

/// Finds where pictures are drawn on a page.
struct PhotoFinder {
    let doc: QPDFDocument
    /// Boxes [left, bottom, right, top] in page space of every picture at least 36 points wide and high.
    func boxes(onPage index: Int) -> [[Double]] {
        let page = doc.page(index)
        var out: [[Double]] = []
        walk(page.pageContent ?? Data(), page.inherited("/Resources"), .identity, 0, &out)
        let g = doc.geometry(ofPage: index)
        return out.compactMap { b in
            let c = [max(b[0], g.x), max(b[1], g.y), min(b[2], g.x + g.width), min(b[3], g.y + g.height)]
            return c[2] - c[0] >= 36 && c[3] - c[1] >= 36 ? c : nil
        }
    }
    private func walk(_ data: Data, _ resources: PDFObject?, _ start: PDFMatrix, _ depth: Int, _ out: inout [[Double]]) {
        let ops = PageOperators(data)
        var m = start, stack: [PDFMatrix] = [], found: [[Double]] = []
        ops.each { c in
            switch c.name {
            case "q": stack.append(m)
            case "Q": if let last = stack.popLast() { m = last }
            case "cm": if let n = ops.numbers(c), n.count == 6 { m = PDFMatrix(n[0], n[1], n[2], n[3], n[4], n[5]).then(m) }
            case "Do":
                guard let r = c.values.last, let x = resources?["/XObject"]?[ops.text(r)], x.isStream else { return }
                if x["/Subtype"]?.name == "/Image" { if x["/ImageMask"]?.bool != true { found.append(PageShift.rect([0, 0, 1, 1], m)) } } else if depth < 12, let inner = x.streamData(.full) {
                    let k = x["/Matrix"]?.numbers.flatMap { $0.count == 6 ? PDFMatrix($0[0], $0[1], $0[2], $0[3], $0[4], $0[5]) : nil } ?? .identity
                    walk(inner, x["/Resources"] ?? resources, k.then(m), depth + 1, &found)
                }
            default: break
            }
        }
        out += found
    }
}
