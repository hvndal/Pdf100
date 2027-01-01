import Foundation

/// Finds the places on a page that are meant to be filled in: lines, boxes, rows of letter boxes and small squares.
///
/// Works in the page's display space: points from the top left, y down.
public struct FieldFinder {
    public struct Box: Equatable, Sendable {
        public var x0, y0, x1, y1: Double
        public init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { self.x0 = min(x0, x1); self.y0 = min(y0, y1); self.x1 = max(x0, x1); self.y1 = max(y0, y1) }
        public var width: Double { x1 - x0 }
        public var height: Double { y1 - y0 }
        var midY: Double { (y0 + y1) / 2 }
        func overlap(_ o: Box) -> Double { max(0, min(x1, o.x1) - max(x0, o.x0)) * max(0, min(y1, o.y1) - max(y0, o.y0)) }
        func inset(_ d: Double) -> Box { width > 2 * d && height > 2 * d ? Box(x0 + d, y0 + d, x1 - d, y1 - d) : self }
    }
    public struct Text: Sendable { public var text: String; public var box: Box; public init(_ text: String, _ box: Box) { self.text = text; self.box = box } }
    public struct Found: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case text(multiline: Bool), letters(Int), checkbox }
        public var label: String
        public var box: Box
        public var kind: Kind
    }
    public var width, height: Double
    /// Straight lines, as thin boxes.
    public var rules: [Box] = []
    /// Words or runs of words.
    public var texts: [Text] = []
    /// Where underscores or rows of dots leave room to write.
    public var blanks: [Box] = []
    /// Checkbox characters.
    public var squares: [Box] = []
    /// Pictures and existing fields, where nothing should be added.
    public var taken: [Box] = []
    /// For scans: true if a box holds no ink.
    public var isEmpty: ((Box) -> Bool)?

    public init(width: Double, height: Double) { self.width = width; self.height = height }

    // MARK: Reading a page

    public init(_ content: PageContent, geometry g: PageGeometry) {
        self.init(width: g.displayWidth, height: g.displayHeight)
        let m = g.toDisplay
        // Marks use y down.
        func box(_ r: ContentRect) -> Box { let d = r.mapped(m); return Box(d.left, g.displayHeight - d.top, d.right, g.displayHeight - d.bottom) }
        let whole = Box(0, 0, width, height)
        for p in content.paths where p.isFilled || p.isStroked {
            if p.isStroked, p.lineWidth > 6 { continue }
            for s in ContentShapes.subpaths(p.elements) {
                let around = box(ContentRect(around: s.points))
                guard around.overlap(whole) > 0 || around.width * around.height == 0 else { continue }
                if p.isFilled, !p.isStroked {
                    if min(around.width, around.height) <= 3 { rules.append(around) }
                    // A white or pale panel on a colored page is a common way to draw a field.
                    continue
                }
                var pts = s.points
                if s.isClosed, let f = pts.first { pts.append(f) }
                // Curves are drawings, not fields.
                if s.elements.contains(where: { if case .curve = $0 { return true }; return false }), pts.count > 60 { continue }
                for (a, b) in zip(pts, pts.dropFirst()) {
                    let e = box(ContentRect(around: [a, b]))
                    if e.width < 0.6 && e.height >= 4 || e.height < 0.6 && e.width >= 4 { rules.append(e) }
                }
            }
        }
        let squareMarks: Set<Unicode.Scalar> = ["\u{2610}", "\u{25A1}", "\u{25A2}", "\u{274F}", "\u{2750}", "\u{2751}", "\u{2752}", "\u{25FB}", "\u{F06F}", "\u{F0A8}", "\u{F071}", "\u{F072}"]
        for line in content.lines(gap: 1.2) {
            var run: [Int] = [], runKind = ""
            var word = "", wordBox: ContentRect = .none
            func endWord() {
                let t = word.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { texts.append(Text(ReadingOrder.turned(t), box(wordBox))) }
                word = ""; wordBox = .none
            }
            func endRun() {
                defer { run = []; runKind = "" }
                guard !run.isEmpty else { return }
                let r = run.reduce(ContentRect.none) { $0.union(content.glyphs[$1].box) }, b = box(r)
                if runKind == "_" ? run.count >= 3 && b.width >= 12 : run.count >= 8 { endWord(); blanks.append(b) } else { word += String(repeating: runKind, count: run.count); wordBox = wordBox.union(r) }
            }
            for i in line.glyphs {
                let g = content.glyphs[i], t = g.text ?? ""
                if t == "_" || t == "." || t == "\u{2026}" {
                    let kind = t == "_" ? "_" : "."
                    if kind != runKind { endRun(); runKind = kind }
                    run.append(i); if t == "\u{2026}" { run += [i, i] }
                    continue
                }
                if g.isSpace, runKind == "." { continue }
                endRun()
                if let u = t.unicodeScalars.first, t.unicodeScalars.count == 1, squareMarks.contains(u) {
                    endWord()
                    let b = box(g.box), side = min(b.width, b.height)
                    if side > 4 { squares.append(Box(b.x0, b.midY - side / 2, b.x0 + side, b.midY + side / 2)) }
                    continue
                }
                // Wide gaps separate labels of neighboring fields.
                if !wordBox.isEmpty, box(g.box).x0 - box(wordBox).x1 > g.size * 1.5 { endWord() }
                if !g.isSpace { wordBox = wordBox.union(g.box) }
                word += t.isEmpty ? " " : t
            }
            endRun(); endWord()
        }
        joinDates()
        for i in content.images { let b = box(i.box); if b.width * b.height < width * height * 0.8 { taken.append(b) } }
    }

    /// "__/__/____" is one place to write, not three.
    private mutating func joinDates() {
        var out: [Box] = []
        for b in blanks.sorted(by: { abs($0.midY - $1.midY) > 3 ? $0.midY < $1.midY : $0.x0 < $1.x0 }) {
            if let last = out.last, abs(last.midY - b.midY) < 3, b.x0 - last.x1 < 14 {
                let between = texts.indices.filter { texts[$0].box.x0 >= last.x1 - 2 && texts[$0].box.x1 <= b.x0 + 2 && abs(texts[$0].box.midY - b.midY) < b.height }
                if !between.isEmpty, between.allSatisfy({ ["/", "-", ".", "|", "\u{2013}"].contains(texts[$0].text) }) {
                    for i in between.reversed() { texts.remove(at: i) }
                    out[out.count - 1].x1 = b.x1
                    continue
                }
            }
            out.append(b)
        }
        blanks = out
    }

    /// Finds straight lines in a scanned page. `pixels` holds one brightness byte per pixel, rows from the top.
    public init(pixels: [UInt8], columns: Int, rows: Int, width: Double, height: Double, texts: [Text]) {
        self.init(width: width, height: height)
        self.texts = texts
        guard columns > 0, rows > 0, pixels.count >= columns * rows else { return }
        var counts = [Int](repeating: 0, count: 256)
        for p in pixels { counts[Int(p)] += 1 }
        // Dark means clearly darker than the paper, whatever its shade.
        var seen = 0, paper = 255
        for v in stride(from: 255, through: 0, by: -1) { seen += counts[v]; if seen > pixels.count / 3 { paper = v; break } }
        let limit = max(60, Int(Double(paper) * 0.72)), sx = width / Double(columns), sy = height / Double(rows)
        func scan(across: Bool) -> [Box] {
            let outer = across ? rows : columns, inner = across ? columns : rows
            let unit = across ? sx : sy, other = across ? sy : sx, least = Int((across ? 7 : 6) / unit)
            struct Run { var a, b, first, last: Int; var lastA, lastB: Int }
            var open: [Run] = [], done: [Run] = []
            for o in 0..<outer {
                var runs: [(Int, Int)] = [], start = -1, end = -1
                for i in 0..<inner {
                    let dark = Int(pixels[across ? o * columns + i : i * columns + o]) < limit
                    guard dark else { continue }
                    if start >= 0, i - end <= 3 { end = i } else { if start >= 0, end - start >= least { runs.append((start, end)) }; start = i; end = i }
                }
                if start >= 0, end - start >= least { runs.append((start, end)) }
                var next: [Run] = []
                var used = [Bool](repeating: false, count: runs.count)
                for r in open {
                    var grown = r, hit = false
                    // Slightly tilted lines continue a row further on.
                    for (k, q) in runs.enumerated() where q.0 <= r.lastB + 4 && q.1 >= r.lastA - 4 { used[k] = true; hit = true; grown.a = min(grown.a, q.0); grown.b = max(grown.b, q.1); grown.lastA = q.0; grown.lastB = q.1; grown.last = o }
                    if hit { next.append(grown) } else { done.append(r) }
                }
                for (k, q) in runs.enumerated() where !used[k] { next.append(Run(a: q.0, b: q.1, first: o, last: o, lastA: q.0, lastB: q.1)) }
                open = next
            }
            done += open
            // Thick blobs are letters, pictures or shaded areas.
            return done.filter { Double($0.last - $0.first + 1) * other <= max(3.2, Double($0.b - $0.a) * unit * 0.02) }.map { r in
                across ? Box(Double(r.a) * sx, Double(r.first) * sy, Double(r.b + 1) * sx, Double(r.last + 1) * sy) : Box(Double(r.first) * sx, Double(r.a) * sy, Double(r.last + 1) * sx, Double(r.b + 1) * sy)
            }
        }
        rules = scan(across: true) + scan(across: false)
        isEmpty = { b in
            let i = b.inset(min(2.5, min(b.width, b.height) * 0.2))
            let x0 = max(0, Int(i.x0 / sx)), x1 = min(columns, Int(i.x1 / sx)), y0 = max(0, Int(i.y0 / sy)), y1 = min(rows, Int(i.y1 / sy))
            guard x1 > x0, y1 > y0 else { return false }
            var dark = 0
            for y in y0..<y1 { for x in x0..<x1 where Int(pixels[y * columns + x]) < limit { dark += 1 } }
            return Double(dark) < Double((x1 - x0) * (y1 - y0)) * 0.006
        }
    }

    // MARK: Finding

    private struct Line { var at, from, to: Double }
    private static func merge(_ list: [Line]) -> [Line] {
        var out: [Line] = []
        for l in list.sorted(by: { $0.at != $1.at ? $0.at < $1.at : $0.from < $1.from }) {
            var k = out.count - 1, placed = false
            while k >= 0, l.at - out[k].at <= 1.6 {
                if l.from <= out[k].to + 1.5, l.to >= out[k].from - 1.5 { out[k].from = min(out[k].from, l.from); out[k].to = max(out[k].to, l.to); placed = true; break }
                k -= 1
            }
            if !placed { out.append(l) }
        }
        return out
    }
    private func text(in b: Box) -> [Text] { texts.filter { $0.box.overlap(b) > min($0.box.width * $0.box.height, b.width * b.height) * 0.12 } }
    private func isFree(_ b: Box) -> Bool { text(in: b).isEmpty && !taken.contains { $0.overlap(b) > b.width * b.height * 0.1 } && (isEmpty?(b) ?? true) }

    public func find() -> [Found] {
        var across = FieldFinder.merge(rules.filter { $0.width > $0.height }.map { Line(at: $0.midY, from: $0.x0, to: $0.x1) })
        let down = FieldFinder.merge(rules.filter { $0.height >= $0.width }.map { Line(at: ($0.x0 + $0.x1) / 2, from: $0.y0, to: $0.y1) })
        across = across.filter { $0.to - $0.from >= 5 }
        var found: [Found] = [], cells = self.cells(across, down)
        var used: [Box] = cells

        // Rows of touching letter boxes.
        cells.sort { abs($0.y0 - $1.y0) > 2 ? $0.y0 < $1.y0 : $0.x0 < $1.x0 }
        var single: [Box] = [], i = 0
        while i < cells.count {
            var j = i
            func small(_ b: Box) -> Bool { b.width >= 8 && b.width <= 26 && b.height >= 9 && b.height <= 32 }
            while small(cells[i]), j + 1 < cells.count, small(cells[j + 1]), abs(cells[j + 1].y0 - cells[i].y0) < 2, abs(cells[j + 1].x0 - cells[j].x1) < 2, abs(cells[j + 1].width - cells[i].width) < 3 { j += 1 }
            let row = cells[i...j]
            if row.count >= 3 {
                let b = Box(cells[i].x0, cells[i].y0, cells[j].x1, cells[j].y1)
                if row.allSatisfy({ isFree($0.inset(1.5)) }) { found.append(Found(label: label(b), box: b.inset(0.5), kind: .letters(row.count))) }
            } else { single += row }
            i = j + 1
        }
        // Squares to tick.
        var large: [Box] = []
        for b in single {
            if b.width <= 22, b.height <= 22, min(b.width, b.height) >= 5 {
                if max(b.width, b.height) / min(b.width, b.height) < 1.35, isFree(b.inset(1)) { found.append(Found(label: checkLabel(b), box: b, kind: .checkbox)) }
            } else { large.append(b) }
        }
        for b in squares { found.append(Found(label: checkLabel(b), box: b, kind: .checkbox)) }

        // Boxes and table cells. A table that is mostly text is there to be read.
        for group in groups(large) {
            let full = group.filter { !text(in: $0.inset(1)).isEmpty }.count
            if group.count >= 4, Double(full) > Double(group.count) * 0.7 { continue }
            for b in group where b.width >= 24 && b.height >= 10 && b.width * b.height < width * height * 0.45 {
                let own = text(in: b.inset(1))
                if own.isEmpty {
                    if isFree(b.inset(1.5)) { found.append(Found(label: label(b), box: b.inset(1), kind: .text(multiline: b.height > 36))) }
                    continue
                }
                let title = own.sorted { abs($0.box.y0 - $1.box.y0) > 3 ? $0.box.y0 < $1.box.y0 : $0.box.x0 < $1.box.x0 }.map(\.text).joined(separator: " ")
                guard title.count <= 60 else { continue }
                let bottom = own.map(\.box.y1).max() ?? b.y0, right = own.map(\.box.x1).max() ?? b.x0
                let below = Box(b.x0 + 1, bottom + 1, b.x1 - 1, b.y1 - 1), beside = Box(right + 4, b.y0 + 1, b.x1 - 1, b.y1 - 1)
                if below.height >= 11, b.y1 - bottom > (b.height) * 0.4, isFree(below) { found.append(Found(label: clean(title), box: below, kind: .text(multiline: below.height > 36))) } else if b.x1 - right > 50, title.hasSuffix(":") || group.count == 1 || b.x1 - right > b.width * 0.6 && group.count < 4, isFree(beside) {
                    found.append(Found(label: clean(title), box: beside, kind: .text(multiline: false)))
                }
            }
        }

        // Lines to write on: those that aren't an edge of a box and don't underline a word.
        used += found.map(\.box)
        let free = across.filter { l in
            guard l.to - l.from >= 28 else { return false }
            let isEdge = cells.contains { (abs($0.y0 - l.at) < 2 || abs($0.y1 - l.at) < 2) && min($0.x1, l.to) - max($0.x0, l.from) > 3 }
            return !isEdge && !down.contains { ($0.at - l.from > -2 && $0.at - l.to < 2) && $0.from < l.at - 4 && $0.to > l.at - 2 }
        }
        for l in free {
            let above = free.filter { $0.at < l.at - 6 && min($0.to, l.to) - max($0.from, l.from) > 10 }.map(\.at).max() ?? 0
            let inked = texts.filter { $0.box.x1 > l.from + 1 && $0.box.x0 < l.to - 1 && $0.box.y0 < l.at - 1 && $0.box.midY < l.at }
            let resting = inked.filter { $0.box.y1 > l.at - 5 }
            if !resting.isEmpty { continue }
            let roof = max(above + 1, inked.map(\.box.y1).max() ?? 0), room = l.at - roof
            guard room >= 8.5 else { continue }
            let b = Box(l.from, l.at - min(room, 17), l.to, l.at - 0.3)
            let name = label(b, underline: l.at)
            let isRuled = free.contains { abs($0.from - l.from) < 3 && abs($0.to - l.to) < 3 && abs(abs($0.at - l.at)) > 8 && abs($0.at - l.at) < 42 }
            // A long line without a caption separates sections.
            if l.to - l.from > width * 0.6, !isRuled, !hasNeighbor(b, l.at) { continue }
            guard isFree(b.inset(0.5)) else { continue }
            found.append(Found(label: name, box: b, kind: .text(multiline: false)))
        }
        for b in blanks {
            let h = max(10, min(b.height, 18)), r = Box(b.x0, b.y1 - h, b.x1, b.y1)
            if texts.contains(where: { $0.box.overlap(r.inset(2)) > 4 }) { continue }
            // Dots that lead to a page number belong to a table of contents.
            if let next = texts.filter({ abs($0.box.midY - b.midY) < b.height / 2 && $0.box.x0 >= b.x1 - 1 }).min(by: { $0.box.x0 < $1.box.x0 }), next.box.x0 - b.x1 < 30, next.text.allSatisfy({ $0.isNumber || $0 == "." }) { continue }
            found.append(Found(label: label(r, underline: b.y1), box: r, kind: .text(multiline: false)))
        }

        var out: [Found] = []
        for f in found where !taken.contains(where: { $0.overlap(f.box) > f.box.width * f.box.height * 0.2 }) {
            if out.contains(where: { $0.box.overlap(f.box) > min(f.box.width * f.box.height, $0.box.width * $0.box.height) * 0.3 }) { continue }
            out.append(f)
        }
        return out.sorted { abs($0.box.midY - $1.box.midY) > 6 ? $0.box.midY < $1.box.midY : $0.box.x0 < $1.box.x0 }
    }

    /// Smallest rectangles whose four sides are all drawn.
    private func cells(_ across: [Line], _ down: [Line]) -> [Box] {
        guard across.count <= 1500, down.count <= 1500 else { return [] }
        let slack = 2.0
        // For every horizontal line, the vertical lines that meet it, from left to right.
        let meets = across.map { h in down.indices.filter { down[$0].at >= h.from - slack && down[$0].at <= h.to + slack && down[$0].from <= h.at + slack && down[$0].to >= h.at - slack }.sorted { down[$0].at < down[$1].at } }
        var out: [Box] = []
        for (i, top) in across.enumerated() {
            for (k, v) in meets[i].enumerated() {
                let left = down[v]
                guard left.to > top.at + 4 else { continue }
                search: for w in meets[i].dropFirst(k + 1) where down[w].to > top.at + 4 && down[w].at - left.at >= 4 {
                    for j in across.indices where across[j].at > top.at + 4 {
                        let bottom = across[j]
                        if bottom.at > left.to + slack || bottom.at > down[w].to + slack { break }
                        if meets[j].contains(v), meets[j].contains(w) { out.append(Box(left.at, top.at, down[w].at, bottom.at)); break search }
                    }
                }
            }
        }
        return out
    }
    /// Cells that share edges.
    private func groups(_ cells: [Box]) -> [[Box]] {
        var left = cells, out: [[Box]] = []
        while let first = left.popLast() {
            var group = [first], n = 0
            while n < group.count {
                let g = group[n], reach = Box(g.x0 - 2, g.y0 - 2, g.x1 + 2, g.y1 + 2)
                let near = left.filter { $0.overlap(reach) > 0 }
                left.removeAll { $0.overlap(reach) > 0 }
                group += near; n += 1
            }
            out.append(group)
        }
        return out
    }

    // MARK: Labels

    private func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(t.trimmingCharacters(in: CharacterSet(charactersIn: " :.;,*\u{2026}-\u{2013}|")).prefix(60)).trimmingCharacters(in: .whitespaces)
    }
    private func beside(_ b: Box, reach: Double = 90) -> Text? {
        texts.filter { t in
            t.box.x1 <= b.x0 + 3 && t.box.midY < b.y1 + 3 && t.box.midY > b.y0 - 2 && b.x0 - t.box.x1 < reach && !clean(t.text).isEmpty
                // Nothing else to fill in lies between.
                && !(rules + blanks).contains { $0.x0 > t.box.x1 - 1 && $0.x1 < b.x0 - 1 && $0.y1 > b.y0 - 2 && $0.y1 < b.y1 + 4 && $0.width > 12 }
        }.max { $0.box.x1 < $1.box.x1 }
    }
    private func under(_ b: Box, _ line: Double) -> Text? {
        texts.filter { $0.box.y0 >= line - 1.5 && $0.box.y0 - line < 9 && $0.box.x0 < b.x1 && $0.box.x1 > b.x0 && $0.box.width < b.width * 1.3 && !clean($0.text).isEmpty }.min { $0.box.y0 < $1.box.y0 }
    }
    private func isChoice(_ t: Text) -> Bool { squares.contains { t.box.x0 - $0.x1 > -2 && t.box.x0 - $0.x1 < 12 && abs($0.midY - t.box.midY) < 6 } }
    private func over(_ b: Box) -> Text? {
        texts.filter { b.y0 - $0.box.y1 > -4 && b.y0 - $0.box.y1 < 16 && $0.box.x0 < b.x1 && $0.box.x1 > b.x0 && $0.text.count <= 60 && !clean($0.text).isEmpty && !isChoice($0) }.max { $0.box.y1 < $1.box.y1 }
    }
    private func hasNeighbor(_ b: Box, _ line: Double) -> Bool { beside(b) != nil || under(b, line).map { $0.box.height < 13 && $0.text.count < 50 } ?? false }
    private func label(_ b: Box, underline: Double? = nil) -> String {
        // In a table the caption can sit at the far side of its own cell.
        if let t = beside(b, reach: underline == nil ? 260 : 90) { return clean(t.text) }
        if let y = underline, let t = under(b, y) { return clean(t.text) }
        if let t = over(b) { return clean(t.text) }
        return ""
    }
    private func checkLabel(_ b: Box) -> String {
        let right = texts.filter { $0.box.x0 >= b.x1 - 2 && $0.box.x0 - b.x1 < 24 && $0.box.midY < b.y1 + 2 && $0.box.midY > b.y0 - 2 }.min { $0.box.x0 < $1.box.x0 }
        if let right, !clean(right.text).isEmpty { return clean(right.text) }
        return label(b)
    }

    /// The caption closest to a form field that has no name of its own.
    public func caption(for b: Box, isCheckbox: Bool) -> String { isCheckbox ? checkLabel(b) : label(b, underline: b.y1) }
}
