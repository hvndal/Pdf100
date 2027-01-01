import Foundation

/// Finds tables, first from their lines, then from text that lines up in columns.
enum LayoutTables {
    struct Found { var table: LayoutTable; var rect: LayoutRect }

    // MARK: From lines

    static func ruled(_ rows: [LayoutRow], rules: [LayoutRule]) -> [Found] {
        let borders = rules.filter { rule in !rows.contains { LayoutWords.isUnderline(rule, $0) } }
        let flat = merge(borders.filter { $0.isHorizontal && $0.y1 - $0.y0 <= 3 }, horizontal: true).filter { $0.x1 - $0.x0 >= 8 }
        let tall = merge(borders.filter { !$0.isHorizontal && $0.x1 - $0.x0 <= 3 }, horizontal: false).filter { $0.y1 - $0.y0 >= 5 }
        guard !flat.isEmpty, !tall.isEmpty, flat.count + tall.count < 6000 else { return [] }
        // Lines that touch belong to the same table.
        var parent = Array(0..<(flat.count + tall.count))
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        let slack = 3.0
        for (h, a) in flat.enumerated() {
            for (v, b) in tall.enumerated() where b.x0 >= a.x0 - slack && b.x0 <= a.x1 + slack && a.y0 >= b.y0 - slack && a.y0 <= b.y1 + slack {
                parent[root(h)] = root(flat.count + v)
            }
        }
        var groups: [Int: (h: [LayoutRule], v: [LayoutRule])] = [:]
        for (h, a) in flat.enumerated() { groups[root(h), default: ([], [])].h.append(a) }
        for (v, b) in tall.enumerated() { groups[root(flat.count + v), default: ([], [])].v.append(b) }
        let boxes = groups.values.filter { $0.h.count >= 1 && $0.v.count >= 1 && $0.h.count + $0.v.count >= 3 }.map { g -> (LayoutRect, [LayoutRule], [LayoutRule]) in
            let all = g.h + g.v
            return (LayoutRect(left: all.map(\.x0).min() ?? 0, top: all.map(\.y0).min() ?? 0, right: all.map(\.x1).max() ?? 0, bottom: all.map(\.y1).max() ?? 0), g.h, g.v)
        }.sorted { $0.0.area > $1.0.area }
        var out: [Found] = []
        for (rect, h, v) in boxes where !out.contains(where: { $0.rect.grown(2).contains(rect.midX, rect.midY) }) {
            if let t = grid(rows, rect: rect, flat: h, tall: v) { out.append(Found(table: t, rect: rect)) }
        }
        return out
    }

    /// Joins pieces of the same line, so dashed and per-cell borders become whole ones.
    private static func merge(_ rules: [LayoutRule], horizontal: Bool) -> [LayoutRule] {
        func at(_ r: LayoutRule) -> Double { horizontal ? (r.y0 + r.y1) / 2 : (r.x0 + r.x1) / 2 }
        func start(_ r: LayoutRule) -> Double { horizontal ? r.x0 : r.y0 }
        func end(_ r: LayoutRule) -> Double { horizontal ? r.x1 : r.y1 }
        let byPlace = rules.sorted { at($0) < at($1) }
        var bands: [[LayoutRule]] = []
        for r in byPlace {
            if let f = bands.last?.first, at(r) - at(f) <= 1.6 { bands[bands.count - 1].append(r) } else { bands.append([r]) }
        }
        var out: [LayoutRule] = []
        for band in bands {
            let place = band.map(at).reduce(0, +) / Double(band.count)
            var from = 0.0, to = -1.0
            func add() { if to > from { out.append(horizontal ? LayoutRule(x0: from, y0: place, x1: to, y1: place) : LayoutRule(x0: place, y0: from, x1: place, y1: to)) } }
            for r in band.sorted(by: { start($0) < start($1) }) {
                if to < from { from = start(r); to = end(r) } else if start(r) <= to + 3.5 { to = max(to, end(r)) } else { add(); from = start(r); to = end(r) }
            }
            add()
        }
        return out
    }

    private static func places(_ values: [Double], ends: (Double, Double)) -> [Double] {
        var out: [Double] = []
        for v in values.sorted() { if let l = out.last, v - l < 4 { continue }; out.append(v) }
        if let f = out.first, f - ends.0 > 4 { out.insert(ends.0, at: 0) }
        if let l = out.last, ends.1 - l > 4 { out.append(ends.1) }
        return out
    }

    private static func grid(_ rows: [LayoutRow], rect: LayoutRect, flat: [LayoutRule], tall: [LayoutRule]) -> LayoutTable? {
        let xs = places(tall.map(\.x0), ends: (rect.x, rect.maxX)), ys = places(flat.map(\.y0), ends: (rect.y, rect.maxY))
        let nc = xs.count - 1, nr = ys.count - 1
        guard nc >= 2, nr >= 1, nc <= 60, nr <= 400 else { return nil }
        func wall(_ x: Double, _ y0: Double, _ y1: Double) -> Bool {
            if abs(x - rect.x) < 4 || abs(x - rect.maxX) < 4 { return true }
            return tall.reduce(0) { $0 + (abs($1.x0 - x) < 4 ? max(0, min($1.y1, y1) - max($1.y0, y0)) : 0) } >= 0.5 * (y1 - y0)
        }
        func floor(_ y: Double, _ x0: Double, _ x1: Double) -> Bool {
            if abs(y - rect.y) < 4 || abs(y - rect.maxY) < 4 { return true }
            return flat.reduce(0) { $0 + (abs($1.y0 - y) < 4 ? max(0, min($1.x1, x1) - max($1.x0, x0)) : 0) } >= 0.5 * (x1 - x0)
        }
        var cells = [[LayoutTable.Cell]](repeating: [LayoutTable.Cell](repeating: LayoutTable.Cell(lines: []), count: nc), count: nr)
        var home = [[(Int, Int)]](repeating: [], count: nr)
        for r in 0..<nr { home[r] = (0..<nc).map { (r, $0) } }
        for r in 0..<nr {
            var c = 0
            while c < nc {
                if cells[r][c].covered { c += 1; continue }
                var wide = 1
                while c + wide < nc, !cells[r][c + wide].covered, !wall(xs[c + wide], ys[r], ys[r + 1]) { wide += 1 }
                var high = 1
                while r + high < nr, !floor(ys[r + high], xs[c], xs[c + wide]),
                      !(1..<wide).contains(where: { wall(xs[c + $0], ys[r + high], ys[r + high + 1]) }) { high += 1 }
                cells[r][c].columns = wide; cells[r][c].rows = high
                for a in r..<(r + high) { for b in c..<(c + wide) where a != r || b != c { cells[a][b].covered = true; home[a][b] = (r, c) } }
                c += wide
            }
        }
        // Each word goes to the cell its middle is in.
        var content: [Int: [Int: [LayoutWord]]] = [:]
        for (n, row) in rows.enumerated() where row.rect.maxY > rect.y && row.rect.y < rect.maxY {
            for w in row.words where rect.contains(w.rect.midX, w.rect.midY) {
                guard let c = xs.lastIndex(where: { $0 <= w.rect.midX }), let r = ys.lastIndex(where: { $0 <= w.rect.midY }) else { continue }
                let h = home[min(r, nr - 1)][min(c, nc - 1)]
                content[h.0 * nc + h.1, default: [:]][n, default: []].append(w)
            }
        }
        for (key, lines) in content {
            cells[key / nc][key % nc].lines = lines.keys.sorted().compactMap { n in lines[n].map { LayoutLines.line($0) } }
        }
        var out: [[LayoutTable.Cell]] = []
        for r in 0..<nr { out += unlined(cells[r], content: content, row: r, columns: nc) }
        let used = (0..<nc).filter { c in out.contains { !$0[c].lines.isEmpty } }
        let open = out.joined().filter { !$0.covered }
        guard used.count >= 2, out.filter({ $0.contains { !$0.lines.isEmpty } }).count >= 2,
              Double(open.filter { !$0.lines.isEmpty }.count) >= 0.3 * Double(open.count) else { return nil }
        // Thin slivers between double lines are not columns.
        let kept = (0..<nc).filter { c in used.contains(c) || xs[c + 1] - xs[c] > 12 || out.contains { $0[c].covered == false && $0[c].columns > 1 } }
        let trimmed = kept.count == nc ? out : out.map { row in kept.map { row[$0] } }
        let edges = kept.count == nc ? xs : kept.map { xs[$0] } + [xs[nc]]
        return LayoutTable(rows: trimmed, header: hasHeader(trimmed), edges: edges)
    }

    /// Splits a table row that holds several lines of figures without lines between them.
    private static func unlined(_ row: [LayoutTable.Cell], content: [Int: [Int: [LayoutWord]]], row r: Int, columns: Int) -> [[LayoutTable.Cell]] {
        guard row.allSatisfy({ !$0.covered && $0.rows == 1 && $0.columns == 1 }) else { return [row] }
        var count: [Int: Int] = [:]
        var words: [Int] = []
        for c in 0..<columns { for (n, w) in content[r * columns + c] ?? [:] { count[n, default: 0] += 1; words.append(w.filter { $0.spaceBefore }.count + 1) } }
        guard count.count >= 2, Double(count.values.filter { $0 >= 2 }.count) >= 0.7 * Double(count.count), words.sorted()[words.count / 2] <= 3 else { return [row] }
        return count.keys.sorted().map { n in
            (0..<columns).map { c in LayoutTable.Cell(lines: (content[r * columns + c]?[n]).map { [LayoutLines.line($0)] } ?? []) }
        }
    }

    static func hasHeader(_ rows: [[LayoutTable.Cell]]) -> Bool {
        guard rows.count >= 2, let first = rows.first else { return false }
        func bold(_ row: [LayoutTable.Cell]) -> Bool {
            let w = row.flatMap { $0.lines.flatMap(\.words) }
            return !w.isEmpty && w.allSatisfy(\.style.bold)
        }
        if bold(first) { return !rows.dropFirst().allSatisfy(bold) }
        func figures(_ c: LayoutTable.Cell) -> Bool { let t = c.text; return t.contains(where: \.isNumber) && t.filter(\.isLetter).count <= 3 }
        let below = rows.dropFirst().flatMap { $0 }.filter { !$0.lines.isEmpty }
        let titles = first.filter { !$0.lines.isEmpty }
        return titles.count >= 2 && !titles.contains(where: figures) && !below.isEmpty && Double(below.filter(figures).count) >= 0.35 * Double(below.count)
    }

    // MARK: From alignment

    /// Column edges shared by all these rows, or nil if they don't look like a table.
    static func aligned(_ rows: [LayoutRow]) -> LayoutTable? {
        guard rows.count >= 2 else { return nil }
        let size = rows.map(\.size).sorted()[rows.count / 2]
        let left = rows.map(\.rect.x).min() ?? 0, right = rows.map(\.rect.maxX).max() ?? 0
        guard right - left > 20 else { return nil }
        // How many rows have ink at each position.
        let cells = min(4000, Int((right - left).rounded(.up)) + 1)
        var ink = [Int](repeating: 0, count: cells)
        for r in rows {
            var last = -1
            for s in segments(r, gap: 0.62) {
                let a = max(last + 1, Int((s.x - left).rounded(.down))), b = min(cells - 1, Int((s.maxX - left).rounded(.down)))
                if a <= b { for x in a...b { ink[x] += 1 }; last = b }
            }
        }
        let allowed = rows.count >= 12 ? rows.count / 12 : 0
        var edges = [left]
        var x = 0
        while x < cells {
            guard ink[x] <= allowed else { x += 1; continue }
            var e = x
            while e < cells, ink[e] <= allowed { e += 1 }
            if x > 0, e < cells, Double(e - x) >= max(4, 0.55 * size) { edges.append(left + Double(x + e) / 2) }
            x = e
        }
        edges.append(right + 0.5)
        let nc = edges.count - 1
        guard nc >= 2, nc <= 40 else { return nil }

        var grid: [[[LayoutWord]]] = rows.map { r in
            var c = [[LayoutWord]](repeating: [], count: nc)
            for w in r.words { c[min(nc - 1, edges.lastIndex { $0 <= w.rect.midX } ?? 0)].append(w) }
            return c
        }
        func count(_ w: [LayoutWord]) -> Int { let t = w.reduce(0) { $0 + $1.text.count }; return max(w.filter(\.spaceBefore).count, w.contains { LayoutLines.isIdeographic($0.text) } ? t / 3 : 0) }
        var prose = 0, short = 0, marks = 0
        for c in 0..<nc {
            let filled = grid.map { $0[c] }.filter { !$0.isEmpty }
            guard !filled.isEmpty else { continue }
            let words = filled.map(count).sorted()[filled.count / 2]
            let width = filled.map { ($0.last?.rect.maxX ?? 0) - ($0.first?.rect.x ?? 0) }.sorted()[filled.count / 2]
            if words >= 4, filled.count >= 3, width >= 0.55 * (edges[c + 1] - edges[c]) { prose += 1 }
            if words <= 3 { short += 1 }
            if 2 * filled.filter({ LayoutLines.marker(LayoutLines.line($0).words) != nil }).count > filled.count { marks += 1 }
        }
        let both = grid.filter { $0.filter { !$0.isEmpty }.count >= 2 }.count
        let share = Double(both) / Double(rows.count)
        guard marks == 0 else { return nil }
        if nc >= 3 {
            guard 2 * prose <= nc, share >= 0.5 else { return nil }
        } else {
            let lefts = grid.filter { !$0[0].isEmpty }
            let paired = Double(lefts.filter { !$0[1].isEmpty }.count) / Double(max(1, lefts.count))
            guard rows.count >= 3, short >= 1, prose < 2, lefts.count >= 2, share >= 0.6 || paired >= 0.9 else { return nil }
            // The second column of a table lines up on its left, right or middle. Numbered lines of code don't.
            let seconds = grid.compactMap { row -> LayoutRect? in row[1].isEmpty ? nil : LayoutRect.union(row[1].map(\.rect)) }
            func most(_ v: [Double]) -> Int { v.map { x in v.filter { abs($0 - x) < 2.5 }.count }.max() ?? 0 }
            guard 5 * max(most(seconds.map(\.x)), most(seconds.map(\.maxX)), most(seconds.map(\.midX))) >= 3 * seconds.count else { return nil }
        }
        // A line that only continues some cells of the row above belongs to that row.
        var gaps: [Double] = []
        for n in rows.indices.dropFirst() { gaps.append(rows[n].baseline - rows[n - 1].baseline) }
        let usual = gaps.sorted()[gaps.count / 2], tight = gaps.min() ?? 0
        var out: [[LayoutTable.Cell]] = []
        for n in rows.indices {
            let filled = grid[n].filter { !$0.isEmpty }.count
            let wraps = n > 0 && !out.isEmpty && grid[n][0].isEmpty && 2 * filled <= nc + 1 && gaps[n - 1] <= 1.45 * rows[n].size
                && (usual > 1.2 * tight || gaps[n - 1] <= tight * 1.05)
                && (0..<nc).allSatisfy { grid[n][$0].isEmpty || !(out.last?[$0].lines.isEmpty ?? true) }
            for c in 0..<nc where !grid[n][c].isEmpty { grid[n][c][0].spaceBefore = true }
            if wraps {
                for c in 0..<nc where !grid[n][c].isEmpty { out[out.count - 1][c].lines.append(LayoutLines.line(grid[n][c])) }
            } else {
                out.append(grid[n].map { LayoutTable.Cell(lines: $0.isEmpty ? [] : [LayoutLines.line($0)]) })
            }
        }
        guard out.count >= 2 else { return nil }
        return LayoutTable(rows: out, header: hasHeader(out), edges: edges)
    }

    /// Whether most parts of two rows, and at least so many, line up on their left, right or middle.
    static func shareColumns(_ a: LayoutRow, _ b: LayoutRow, least: Int) -> Bool {
        let x = segments(a, gap: 0.62), y = segments(b, gap: 0.62)
        let shared = x.filter { p in y.contains { q in abs(p.x - q.x) < 2.5 || abs(p.maxX - q.maxX) < 2.5 || abs(p.midX - q.midX) < 2.5 } }.count
        return shared >= least && 5 * shared >= 3 * max(x.count, y.count)
    }

    /// Stretches of a row without a gap wider than `gap` times the text size.
    static func segments(_ row: LayoutRow, gap: Double) -> [LayoutRect] {
        var out: [LayoutRect] = []
        for w in row.words.sorted(by: { $0.rect.x < $1.rect.x }) {
            if let last = out.last, w.rect.x - last.maxX < gap * max(row.size, 4) { out[out.count - 1] = last.union(w.rect) } else { out.append(w.rect) }
        }
        return out
    }
}
