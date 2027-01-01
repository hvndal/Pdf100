import Foundation

/// Cuts a page into blocks in reading order: around headings, down columns, across tables and pictures.
struct LayoutRegions {
    struct Object { var rect: LayoutRect; var kind: LayoutBlock.Kind }
    enum Part {
        /// Lines of one column, with the column's left and right edge.
        case text([LayoutRow], left: Double, right: Double)
        case object(Object)
    }
    private struct Gutter { var left, right: Double; var first, last: Int; var weight: Double }

    static func parts(_ rows: [LayoutRow], objects: [Object]) -> [Part] {
        let all = rows.map(\.rect) + objects.map(\.rect)
        guard !all.isEmpty else { return [] }
        let box = LayoutRect.union(all)
        return cut(rows.sorted { $0.baseline < $1.baseline }, objects, left: box.x, right: box.maxX, depth: 0)
    }

    private static func cut(_ rows: [LayoutRow], _ objects: [Object], left: Double, right: Double, depth: Int) -> [Part] {
        guard rows.count > 1, depth < 60, let g = gutter(rows, objects) else { return leaf(rows, objects, left, right) }
        let band = Array(rows[g.first...g.last])
        let top = min(band.map(\.rect.y).min() ?? 0, band[0].baseline), bottom = band.map(\.rect.maxY).max() ?? 0
        let above = Array(rows[..<g.first]), below = Array(rows[(g.last + 1)...])
        let middle = (g.left + g.right) / 2
        var over: [Object] = [], under: [Object] = [], inside: [Object] = []
        for o in objects { if o.rect.midY < top { over.append(o) } else if o.rect.midY > bottom { under.append(o) } else { inside.append(o) } }
        func rest(_ r: [LayoutRow], _ o: [Object]) -> [Part] { r.isEmpty && o.isEmpty ? [] : cut(r, o, left: left, right: right, depth: depth + 1) }

        if inside.isEmpty, let table = LayoutTables.aligned(band) {
            // A single part in clearly larger letters is a heading that stands above a table or between two. It begins where the
            // rows begin or stands in the middle, while a large sum stands below the other figures.
            let size = band.map(\.size).sorted()[band.count / 2], all = LayoutRect.union(band.map(\.rect))
            func isHeading(_ r: LayoutRow) -> Bool {
                guard r.size > 1.15 * size, LayoutTables.segments(r, gap: 0.62).count == 1, r.words.contains(where: { $0.text.contains(where: \.isLetter) }) else { return false }
                let rtl = r.words.contains { LayoutBidi.isRTL($0.text) }
                return (rtl ? all.maxX - r.rect.maxX : r.rect.x - all.x) < r.size || abs(r.rect.midX - all.midX) < 0.02 * all.width
            }
            if let n = band.indices.first(where: { isHeading(band[$0]) }) {
                let y = band[n].rect.midY
                return rest(above + band[..<n], objects.filter { $0.rect.midY < y }) + leaf([band[n]], [], left, right) + rest(band[(n + 1)...] + below, objects.filter { $0.rect.midY >= y })
            }
            // A wide gap between rows means two things are lined up by chance or design; look at each on its own.
            let steps = band.indices.dropFirst().map { band[$0].baseline - band[$0 - 1].baseline }
            let usual = steps.sorted()[steps.count / 2]
            if let widest = steps.max(), widest > 2.6 * usual, widest > 3 * band[0].size, let at = steps.firstIndex(of: widest) {
                let n = g.first + at + 1
                return rest(Array(rows[..<n]), objects.filter { $0.rect.midY < rows[n].rect.y }) + rest(Array(rows[n...]), objects.filter { $0.rect.midY >= rows[n].rect.y })
            }
            let rect = LayoutRect.union(band.map(\.rect))
            return rest(above, over) + [.object(Object(rect: rect, kind: .table(table)))] + rest(below, under)
        }
        // Line numbers beside code stay with their lines.
        let labels = band.map { r in r.words.filter { $0.rect.midX < middle }.reduce(0) { $0 + $1.text.count } }
        if inside.isEmpty, labels.allSatisfy({ $0 <= 4 }), 10 * labels.filter({ $0 > 0 }).count >= 6 * labels.count {
            return rest(above, over) + leaf(band, [], left, right) + rest(below, under)
        }
        var a: [LayoutRow] = [], b: [LayoutRow] = []
        for r in band {
            let l = r.words.filter { $0.rect.midX < middle }, m = r.words.filter { $0.rect.midX >= middle }
            if !l.isEmpty { a.append(LayoutRow(l, baseline: r.baseline)) }
            if !m.isEmpty { b.append(LayoutRow(m, baseline: r.baseline)) }
        }
        let first = cut(a, inside.filter { $0.rect.midX < middle }, left: left, right: g.left, depth: depth + 1)
        let second = cut(b, inside.filter { $0.rect.midX >= middle }, left: g.right, right: right, depth: depth + 1)
        let words = band.flatMap(\.words)
        let rtl = 2 * words.filter { LayoutBidi.isRTL($0.text) }.count > words.count
        return rest(above, over) + (rtl ? second + first : first + second) + rest(below, under)
    }

    /// The best strip of white space that has text on both sides over several lines.
    private static func gutter(_ rows: [LayoutRow], _ objects: [Object]) -> Gutter? {
        var ink: [[LayoutRect]] = rows.map { row in
            var s = LayoutTables.segments(row, gap: 0.62)
            // "1." or a bullet belongs to the text after it, which is on its left where text reads from the right.
            guard s.count > 1, let first = s.first, let last = s.last else { return s }
            func isMarker(_ words: [LayoutWord], before text: [LayoutWord], _ beside: LayoutRect) -> Bool {
                let lead = LayoutLines.line(words, near: text.contains { LayoutBidi.isRTL($0.text) }).words
                guard let next = text.first(where: { LayoutBidi.isRTL($0.text) }) ?? text.first else { return false }
                return LayoutLines.marker(lead + [LayoutWord(text: next.text, rect: beside, baseline: 0, style: LayoutStyle(size: 1))])?.count == lead.count
            }
            if isMarker(row.words.filter { $0.rect.midX <= first.maxX }, before: row.words.filter { $0.rect.midX > first.maxX }, s[1]) { s[0] = first.union(s[1]); s.remove(at: 1) }
            else {
                let text = row.words.filter { $0.rect.midX < last.x }
                if text.contains(where: { LayoutBidi.isRTL($0.text) }), isMarker(row.words.filter { $0.rect.midX >= last.x }, before: text, s[s.count - 2]) { s[s.count - 2] = last.union(s[s.count - 2]); s.removeLast() }
            }
            return s
        }
        for (n, row) in rows.enumerated() {
            for o in objects where o.rect.y < row.rect.maxY && o.rect.maxY > row.rect.y { ink[n].append(o.rect) }
            ink[n].sort { $0.x < $1.x }
        }
        let steps = rows.indices.dropFirst().map { rows[$0].baseline - rows[$0 - 1].baseline }.sorted()
        let usual = steps.isEmpty ? 12 : steps[steps.count / 2]
        var best: Gutter?
        var seen: Set<[Int]> = []
        for n in rows.indices {
            let least = max(7, 0.95 * rows[n].size)
            for k in ink[n].indices.dropFirst() {
                var lo = ink[n][..<k].map(\.maxX).max() ?? 0, hi = ink[n][k].x
                guard hi - lo >= least else { continue }
                var first = n, last = n
                func fits(_ m: Int) -> Bool {
                    var l = lo, h = hi
                    for s in ink[m] where s.maxX > l && s.x < h {
                        // Keep the wider free side of this piece.
                        if s.x - l >= h - s.maxX { h = s.x } else { l = s.maxX }
                    }
                    guard h - l >= least else { return false }
                    // The strip still has to separate the row it started from.
                    lo = l; hi = h; return true
                }
                let far = max(6 * rows[n].size, 4 * usual)
                func near(_ a: Int, _ b: Int) -> Bool {
                    rows[b].baseline - rows[a].baseline <= far || objects.contains { $0.rect.y < rows[b].rect.y && $0.rect.maxY > rows[a].rect.maxY }
                }
                while last + 1 < rows.count, near(last, last + 1), fits(last + 1) { last += 1 }
                while first > 0, near(first - 1, first), fits(first - 1) { first -= 1 }
                let mid = (lo + hi) / 2
                func side(_ m: Int, _ leftSide: Bool) -> Bool { ink[m].contains { leftSide ? $0.midX < mid : $0.midX > mid } }
                // One-sided lines at either end stay only if they follow on directly.
                func trim() {
                    guard let l = (first...last).last(where: { side($0, true) }), let r = (first...last).last(where: { side($0, false) }),
                          let l0 = (first...last).first(where: { side($0, true) }), let r0 = (first...last).first(where: { side($0, false) }) else { return }
                    var end = min(l, r)
                    while end < last, rows[end + 1].baseline - rows[end].baseline <= 1.75 * rows[end + 1].size { end += 1 }
                    var start = max(l0, r0)
                    while start > first, rows[start].baseline - rows[start - 1].baseline <= 1.75 * rows[start - 1].size { start -= 1 }
                    if start <= end { first = start; last = end }
                }
                trim()
                guard seen.insert([first, last, Int(mid)]).inserted else { continue }
                let ls = (first...last).filter { side($0, true) }.count, rs = (first...last).filter { side($0, false) }.count
                guard min(ls, rs) >= 2 else { continue }
                let weight = Double(min(ls, rs)) * 100 + Double(last - first) + min(hi - lo, 60) / 100
                if weight > best?.weight ?? 0 { best = Gutter(left: lo, right: hi, first: first, last: last, weight: weight) }
            }
        }
        return best
    }

    private static func leaf(_ rows: [LayoutRow], _ objects: [Object], _ left: Double, _ right: Double) -> [Part] {
        var out: [Part] = []
        var pending: [LayoutRow] = []
        var rest = objects.sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }[...]
        func flush() { if !pending.isEmpty { out.append(.text(pending, left: left, right: right)); pending = [] } }
        for (n, r) in rows.enumerated() {
            while let o = rest.first, o.rect.midY < r.rect.midY { flush(); out.append(.object(o)); rest = rest.dropFirst() }
            let free = [n - 1, n + 1].allSatisfy { !rows.indices.contains($0) || abs(rows[$0].baseline - r.baseline) > 1.75 * r.size }
            let parts = free ? sides(r) : []
            guard parts.count > 1 else { pending.append(r); continue }
            flush()
            let split = parts.indices.map { k -> Part in
                .text([parts[k]], left: k == 0 ? left : parts[k - 1].rect.maxX, right: k == parts.count - 1 ? right : parts[k + 1].rect.x)
            }
            out += LayoutBidi.isRightToLeft(r.words.sorted { $0.rect.x < $1.rect.x }) ? split.reversed() : split
        }
        flush()
        out += rest.map { .object($0) }
        return out
    }
    /// Texts far apart in one line, such as the names under two signatures, from left to right. The cells of a table stay
    /// together: they start with a number, or some are closer. So does a sentence with a blank to fill in: there a part
    /// has no words or goes on in small letters.
    private static func sides(_ row: LayoutRow) -> [LayoutRow] {
        let parts = LayoutTables.segments(row, gap: 3).map { s in LayoutRow(row.words.filter { s.contains($0.rect.midX, $0.rect.midY) }, baseline: row.baseline) }
        let whole = LayoutTables.segments(row, gap: 1).count == parts.count && parts.allSatisfy { p in
            let text = LayoutLines.line(p.words).text
            return text.filter(\.isLetter).count > 1 && text.last != ":" && text.first.map { !$0.isLowercase && !$0.isNumber && !",.;:!?".contains($0) } == true
        }
        return whole ? parts : [row]
    }
}
