import Foundation
import ToolModel

/// A straight line found on a page, for example the line to sign on.
struct RuledLine: Equatable { var x, y, length: Double; var maxX: Double { x + length } }

/// Pulls a mark that is being moved to nearby edges, middles and signature lines.
struct Snapper {
    struct Guide: Equatable {
        enum Kind: Equatable { case vertical, horizontal, ruled }
        var kind: Kind
        /// x for a vertical guide, y for the others.
        var at: Double
        var from, to: Double
    }
    struct Result: Equatable { var dx = 0.0, dy = 0.0; var guides: [Guide] = [] }

    var page: CGSize
    var others: [PageMark.Rect] = []
    var lines: [RuledLine] = []

    func snap(_ r: PageMark.Rect, reach: Double) -> Result {
        var out = Result()
        let w = Double(page.width), h = Double(page.height)
        // Vertical: the middle of the page, then the edges and middles of other marks.
        var x: (d: Double, guide: Guide)?
        func tryX(_ d: Double, _ at: Double, _ from: Double, _ to: Double) {
            if abs(d) <= reach, abs(d) < abs(x?.d ?? .infinity) { x = (d, Guide(kind: .vertical, at: at, from: from, to: to)) }
        }
        tryX(w / 2 - r.midX, w / 2, 0, h)
        for o in others {
            let from = min(o.y, r.y), to = max(o.maxY, r.maxY)
            tryX(o.x - r.x, o.x, from, to); tryX(o.midX - r.midX, o.midX, from, to); tryX(o.maxX - r.maxX, o.maxX, from, to)
        }
        // Horizontal: signature lines win, because that is what people aim for.
        var y: (d: Double, guide: Guide)?
        for l in lines where l.x < r.maxX && r.x < l.maxX {
            let d = l.y - r.maxY
            if abs(d) <= reach * 1.5, abs(d) < abs(y?.d ?? .infinity) { y = (d, Guide(kind: .ruled, at: l.y, from: l.x, to: l.maxX)) }
        }
        if y == nil {
            func tryY(_ d: Double, _ at: Double, _ from: Double, _ to: Double) {
                if abs(d) <= reach, abs(d) < abs(y?.d ?? .infinity) { y = (d, Guide(kind: .horizontal, at: at, from: from, to: to)) }
            }
            tryY(h / 2 - r.midY, h / 2, 0, w)
            for o in others {
                let from = min(o.x, r.x), to = max(o.maxX, r.maxX)
                tryY(o.y - r.y, o.y, from, to); tryY(o.midY - r.midY, o.midY, from, to); tryY(o.maxY - r.maxY, o.maxY, from, to)
            }
        }
        if let x { out.dx = x.d; out.guides.append(x.guide) }
        if let y { out.dy = y.d; out.guides.append(y.guide) }
        return out
    }
}

/// Finds long thin lines in a picture of a page.
enum LineFinder {
    /// `gray` holds one byte per pixel, top row first. Positions come back in pixels.
    static func lines(gray: [UInt8], width: Int, height: Int, minimum: Double = 0.12, thickest: Int = 4) -> [RuledLine] {
        guard width > 8, height > 8, gray.count >= width * height else { return [] }
        let long = max(8, Int(Double(width) * minimum)), dark: UInt8 = 150
        var found: [RuledLine] = []
        for y in 1..<(height - 1) {
            var x = 0
            let row = y * width
            while x < width {
                guard gray[row + x] < dark else { x += 1; continue }
                let start = x
                while x < width, gray[row + x] < dark { x += 1 }
                let length = x - start
                guard length >= long else { continue }
                // Text and pictures are dark above or below as well. A ruled line has paper on both sides.
                var clear = 0, checks = 0
                for step in 1...9 {
                    let c = start + length * step / 10
                    checks += 1
                    let above = max(0, y - thickest), below = min(height - 1, y + thickest)
                    if gray[above * width + c] >= dark, gray[below * width + c] >= dark { clear += 1 }
                }
                guard clear * 10 >= checks * 8 else { continue }
                let line = RuledLine(x: Double(start), y: Double(y), length: Double(length))
                if let i = found.lastIndex(where: { abs($0.y - line.y) <= Double(thickest) && $0.x < line.maxX && line.x < $0.maxX }) {
                    // The next row of the same line. Its top edge is where ink should rest.
                    if line.length > found[i].length { found[i].x = line.x; found[i].length = line.length }
                } else { found.append(line) }
            }
        }
        return found
    }
}
