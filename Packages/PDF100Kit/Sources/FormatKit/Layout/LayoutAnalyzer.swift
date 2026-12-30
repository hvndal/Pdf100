import Foundation

/// Rebuilds the structure of a document from where its text sits on the pages.
///
/// Add pages one at a time, so the letters of a page can be dropped before the next one is read. Then call `finish`.
public final class LayoutAnalyzer {
    public struct Options: Sendable {
        /// Take out headers, footers and page numbers that repeat.
        public var removeFurniture = true
        public init(removeFurniture: Bool = true) { self.removeFurniture = removeFurniture }
    }
    private struct Pending {
        var index: Int
        var frame: LayoutFrame
        var rows: [LayoutRow]
        /// Text running in other directions, each with its own frame.
        var others: [(LayoutFrame, [LayoutRow])]
        var slanted: [LayoutLine]
        var images: [LayoutImage]
        var rules: [LayoutRule]
        var furniture: [LayoutLine]
    }
    private var pages: [Pending] = []
    private let options: Options
    public init(_ options: Options = Options()) { self.options = options }

    public static func analyze(_ pages: [LayoutPage], options: Options = Options()) -> LayoutResult {
        let a = LayoutAnalyzer(options)
        for p in pages { a.add(p) }
        return a.finish()
    }

    // MARK: One page

    public func add(_ page: LayoutPage) {
        var page = page
        var furniture: [LayoutLine] = []
        if options.removeFurniture, page.glyphs.contains(where: \.artifact) {
            let edge = page.glyphs.filter { $0.artifact && ($0.y < 0.13 * page.height || $0.y > 0.88 * page.height) }
            if edge.count < page.glyphs.count {
                page.glyphs.removeAll { $0.artifact && ($0.y < 0.13 * page.height || $0.y > 0.88 * page.height) }
                let f = LayoutFrame(turns: 0, width: page.width, height: page.height)
                furniture = LayoutWords.rows(edge.filter { abs($0.angle) < 4 }, frame: f, links: [], rules: []).map { LayoutLines.line($0.words) }
            }
        }
        let (upright, slanted) = LayoutWords.split(page)
        let main = upright.max { $0.value.count < $1.value.count }?.key ?? 0
        let frame = LayoutFrame(turns: main, width: page.width, height: page.height)
        func turned(_ f: LayoutFrame) -> [LayoutRule] {
            page.rules.map { r in
                let a = f.enter(r.x0, r.y0), b = f.enter(r.x1, r.y1)
                return LayoutRule(x0: a.x, y0: a.y, x1: b.x, y1: b.y)
            }
        }
        let rules = turned(frame)
        let rows = LayoutWords.rows(upright[main] ?? [], frame: frame, links: page.links, rules: rules)
        let others = upright.keys.sorted().filter { $0 != main }.map { t -> (LayoutFrame, [LayoutRow]) in
            let f = LayoutFrame(turns: t, width: page.width, height: page.height)
            return (f, LayoutWords.rows(upright[t] ?? [], frame: f, links: page.links, rules: []))
        }
        pages.append(Pending(index: page.index, frame: frame, rows: rows, others: others, slanted: Self.slanted(slanted),
                             images: page.images.map { LayoutImage(id: $0.id, rect: frame.enter($0.rect), source: $0.source) }, rules: rules, furniture: furniture))
    }

    /// Slanted text keeps the order it was drawn in.
    private static func slanted(_ glyphs: [LayoutGlyph]) -> [LayoutLine] {
        var out: [LayoutLine] = [], words: [LayoutWord] = []
        var last: LayoutGlyph?
        for g in glyphs {
            let a = g.angle * .pi / 180
            let rect = LayoutRect(x: min(g.x, g.x + g.advance * cos(a)), y: min(g.y, g.y + g.advance * sin(a)) - 0.3 * g.ascent, width: abs(g.advance * cos(a)) + 1, height: abs(g.advance * sin(a)) + 0.6 * g.ascent)
            let blank = g.text.allSatisfy(\.isWhitespace)
            var gap = Double.infinity, off = Double.infinity
            if let l = last {
                let b = l.angle * .pi / 180
                let dx = g.x - (l.x + l.advance * cos(b)), dy = g.y - (l.y + l.advance * sin(b))
                gap = dx * cos(b) + dy * sin(b); off = abs(dy * cos(b) - dx * sin(b))
            }
            let follows = last.map { abs($0.angle - g.angle) < 2 && off < 0.4 * g.style.size && gap > -0.5 * g.style.size && gap < 2.5 * g.style.size } ?? false
            if !follows, !words.isEmpty { out.append(LayoutLine(words: words)); words = [] }
            if !blank {
                let afterBlank = last?.text.allSatisfy(\.isWhitespace) ?? false
                if follows, !afterBlank, gap < 0.17 * g.style.size, var w = words.last, w.style == g.style {
                    w.text += g.text; w.rect = w.rect.union(rect)
                    if w.sources.last != g.source { w.sources.append(g.source) }
                    words[words.count - 1] = w
                } else {
                    var w = LayoutWord(text: g.text, rect: rect, baseline: g.y, style: g.style, spaceBefore: words.isEmpty || afterBlank || gap >= 0.17 * g.style.size, sources: [g.source])
                    w.angle = g.angle
                    words.append(w)
                }
            }
            last = g
        }
        if !words.isEmpty { out.append(LayoutLine(words: words)) }
        return out
    }

    // MARK: The whole document

    public func finish() -> LayoutResult {
        if options.removeFurniture { removeFurniture() }
        var weight: [Double: Int] = [:]
        for p in pages { for r in p.rows { for w in r.words { weight[(w.style.size * 2).rounded() / 2, default: 0] += w.text.count } } }
        let body = weight.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 11

        var out: [LayoutPageResult] = []
        for p in pages {
            let spacing = Self.spacing(p.rows)
            let found = LayoutTables.ruled(p.rows, rules: p.rules)
            let page = LayoutRect(x: 0, y: 0, width: p.frame.frameWidth, height: p.frame.frameHeight)
            var free = p.rows
            for t in found {
                free = free.compactMap { r in
                    let w = r.words.filter { !t.rect.contains($0.rect.midX, $0.rect.midY) }
                    return w.count == r.words.count ? r : w.isEmpty ? nil : LayoutRow(w, baseline: w[0].baseline)
                }
            }
            let count = p.rows.reduce(0) { $0 + $1.words.count }
            var objects = found.map { LayoutRegions.Object(rect: $0.rect, kind: .table($0.table)) }
            for i in p.images {
                guard let seen = i.rect.intersection(page) else { continue }
                // A picture behind the whole page is its background, or the scan the text was read from.
                if count > 5, seen.area > 0.8 * page.area { continue }
                // Pictures of lines are only decoration.
                if min(seen.width, seen.height) < 7, max(seen.width, seen.height) > 10 * min(seen.width, seen.height) { continue }
                if found.contains(where: { $0.rect.contains(seen.midX, seen.midY) }) { continue }
                objects.append(LayoutRegions.Object(rect: seen, kind: .image(i.id)))
            }
            var blocks: [LayoutBlock] = []
            for part in LayoutRegions.parts(free, objects: objects) {
                switch part {
                case let .text(rows, left, right): blocks += LayoutLines.paragraphs(rows, page: p.index, left: left, right: right, spacing: spacing)
                case let .object(o): blocks.append(LayoutBlock(kind: o.kind, page: p.index, rect: o.rect, lines: []))
                }
            }
            blocks = blocks.map { Self.leave($0, p.frame) }
            for (frame, rows) in p.others where !rows.isEmpty {
                let s = Self.spacing(rows)
                for part in LayoutRegions.parts(rows, objects: []) {
                    if case let .text(r, l, e) = part { blocks += LayoutLines.paragraphs(r, page: p.index, left: l, right: e, spacing: s).map { Self.leave($0, frame) } }
                    if case let .object(o) = part { blocks.append(Self.leave(LayoutBlock(kind: o.kind, page: p.index, rect: o.rect, lines: []), frame)) }
                }
            }
            for l in p.slanted { blocks.append(LayoutBlock(kind: .paragraph(.left), page: p.index, rect: l.rect, lines: [l])) }
            var all = p.rows.map { Self.leave(LayoutLines.line($0.words), p.frame) }
            for (f, rows) in p.others { all += rows.map { Self.leave(LayoutLines.line($0.words), f) } }
            all += p.slanted + p.furniture
            out.append(LayoutPageResult(index: p.index, width: p.frame.width, height: p.frame.height, blocks: blocks, furniture: p.furniture, hasText: !all.isEmpty, allLines: all))
        }
        pages = []
        Self.dropRepeatedPictures(&out)
        Self.headings(&out, body: body)
        Self.lists(&out)
        Self.join(&out)
        return LayoutResult(pages: out, bodySize: body)
    }

    private static func leave(_ l: LayoutLine, _ f: LayoutFrame) -> LayoutLine {
        guard f.turns != 0 else { return l }
        var out = l
        out.words = l.words.map { w in var w = w; w.rect = f.leave(w.rect); return w }
        out.rect = f.leave(l.rect)
        return out
    }
    private static func leave(_ b: LayoutBlock, _ f: LayoutFrame) -> LayoutBlock {
        guard f.turns != 0 else { return b }
        var out = b
        out.rect = f.leave(b.rect); out.lines = b.lines.map { leave($0, f) }
        out.marker = b.marker.map { w in var w = w; w.rect = f.leave(w.rect); return w }
        if case let .table(t) = b.kind {
            var t = t
            t.rows = t.rows.map { $0.map { c in var c = c; c.lines = c.lines.map { leave($0, f) }; return c } }
            out.kind = .table(t)
        }
        return out
    }

    /// The usual distance between baselines, for text of about the given size.
    private static func spacing(_ rows: [LayoutRow]) -> (Double) -> Double {
        var steps: [(size: Double, step: Double)] = []
        let sorted = rows.sorted { $0.baseline < $1.baseline }
        for (n, r) in sorted.enumerated() {
            // The next row that sits under this one.
            guard let next = sorted[(n + 1)...].prefix(8).first(where: { $0.rect.x < r.rect.maxX && $0.rect.maxX > r.rect.x && abs($0.size - r.size) <= 0.1 * r.size }) else { continue }
            let d = next.baseline - r.baseline
            if d > 0.8 * r.size, d < 2.4 * r.size { steps.append((r.size, d)) }
        }
        return { size in
            let near = steps.filter { abs($0.size - size) <= 0.1 * size }.map(\.step).sorted()
            guard near.count >= 3 else { return min(near.first ?? 1.25 * size, 1.5 * size) }
            // Steps bunch up at the line spacing; larger ones are gaps between paragraphs.
            var best = near[0], most = 0
            for s in near {
                let c = near.filter { abs($0 - s) <= 0.04 * size }.count
                if c > most { most = c; best = s }
            }
            let tight = near[near.count / 10]
            return most >= 2 && best < 1.35 * tight ? best : tight
        }
    }

    // MARK: Headers and footers

    private func removeFurniture() {
        // Titles that open every page alike, such as "Chapter 1" and "Chapter 2", are content. Their size tells.
        var sizes: [Double: Int] = [:]
        for p in pages { for r in p.rows { sizes[r.size.rounded(), default: 0] += r.words.reduce(0) { $0 + $1.text.count } } }
        let usual = sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 10
        struct Spot { var page, row: Int; var top: Bool; var distance: Double; var key: String; var number: Int?; var alone: Bool }
        var spots: [Spot] = []
        for (n, p) in pages.enumerated() {
            let h = p.frame.frameHeight
            let rows = p.rows
            for top in [true, false] {
                let order = top ? Array(rows.indices) : rows.indices.reversed()
                for (k, r) in order.prefix(4).enumerated() {
                    let row = rows[r]
                    let distance = top ? row.baseline : h - row.baseline
                    guard distance < 0.125 * h, row.size < 30 else { break }
                    if row.size > max(14, 1.6 * usual) { continue }
                    let text = LayoutLines.line(row.words).text.lowercased()
                    var key = "", digits = false
                    for c in text { if c.isNumber { if !digits { key += "#" }; digits = true } else { digits = false; if !c.isWhitespace { key.append(c) } } }
                    var number: Int?
                    if !key.contains(where: \.isLetter) || Self.pageWords.contains(key.filter(\.isLetter)) {
                        number = Int(text.split { !$0.isNumber }.first.map(String.init) ?? "")
                    } else if let roman = Self.roman(text) { key = "#"; number = roman }
                    let inner = order.dropFirst(k + 1).first.map { abs(rows[$0].baseline - row.baseline) > 1.5 * row.size } ?? true
                    spots.append(Spot(page: n, row: r, top: top, distance: distance, key: key, number: number, alone: inner))
                }
            }
        }
        var remove: [Int: Set<Int>] = [:]
        for group in Dictionary(grouping: spots, by: { "\($0.top)\($0.key)" }).values {
            guard let key = group.first?.key, !key.isEmpty else { continue }
            let near = group.map(\.distance).sorted()[group.count / 2]
            let same = group.filter { abs($0.distance - near) < 10 }
            if !key.contains(where: \.isLetter) || group.first?.number != nil {
                // Page numbers go up with the pages.
                let offsets = Dictionary(grouping: same.filter { $0.number != nil }) { $0.number! - pages[$0.page].index }
                for (_, s) in offsets where Set(s.map(\.page)).count >= 2 { for x in s { remove[x.page, default: []].insert(x.row) } }
                if key.contains("#") { continue }
            }
            let count = Set(same.map(\.page)).count
            if count >= max(2, Int((0.3 * Double(pages.count)).rounded(.up))) || (count >= 3 && same.allSatisfy(\.alone)) { for x in same { remove[x.page, default: []].insert(x.row) } }
        }
        for (n, rows) in remove {
            // Never empty a page completely.
            guard rows.count < pages[n].rows.count || pages.count > 2 else { continue }
            let frame = pages[n].frame
            pages[n].furniture += rows.sorted().map { Self.leave(LayoutLines.line(pages[n].rows[$0].words), frame) }
            pages[n].rows = pages[n].rows.enumerated().filter { !rows.contains($0.offset) }.map(\.element)
        }
        // A slanted line that repeats is a watermark.
        var marks: [String: Set<Int>] = [:]
        for (n, p) in pages.enumerated() { for l in p.slanted { marks[l.text, default: []].insert(n) } }
        for n in pages.indices {
            let gone = pages[n].slanted.filter { marks[$0.text]?.count ?? 0 >= 2 }
            pages[n].furniture += gone
            pages[n].slanted.removeAll { marks[$0.text]?.count ?? 0 >= 2 }
        }
    }
    private static let pageWords: Set<String> = ["page", "pageof", "of", "seite", "seitevon", "von", "páginade", "página", "pagina", "paginadi", "pagedf", "p", "pg", "стр", "страница", "сторінка", "صفحة"]
    private static func roman(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: CharacterSet(charactersIn: " -–—.|"))
        guard !t.isEmpty, t.count <= 7, t.allSatisfy({ "ivxlc".contains($0) }) else { return nil }
        let v: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        var total = 0, last = 0
        for c in t.reversed() { let x = v[c] ?? 0; if x < last { total -= x } else { total += x; last = x } }
        return total
    }

    /// A logo in the same place on most pages is needed only once.
    private static func dropRepeatedPictures(_ pages: inout [LayoutPageResult]) {
        guard pages.count >= 3 else { return }
        func key(_ r: LayoutRect) -> String { [r.x, r.y, r.width, r.height].map { String(Int(($0 / 3).rounded())) }.joined(separator: ",") }
        var seen: [String: Int] = [:]
        for p in pages { for b in p.blocks { if case .image = b.kind { seen[key(b.rect), default: 0] += 1 } } }
        var kept: Set<String> = []
        for n in pages.indices {
            let limit = 0.12 * pages[n].width * pages[n].height, total = pages.count
            pages[n].blocks.removeAll { b in
                guard case .image = b.kind, b.rect.area < limit else { return false }
                let k = key(b.rect)
                guard let c = seen[k], c >= 3, 2 * c > total else { return false }
                return !kept.insert(k).inserted
            }
        }
    }

    // MARK: Headings

    private static func headings(_ pages: inout [LayoutPageResult], body: Double) {
        struct Look: Hashable { var size: Double; var bold: Bool }
        func look(_ b: LayoutBlock) -> Look? {
            let ordered: Bool
            switch b.kind {
            case .paragraph: ordered = false
            case .listItem(true, _): ordered = true
            default: return nil
            }
            let text = b.text
            guard b.lines.count <= 4, text.count <= 220, text.contains(where: \.isLetter), let size = b.lines.first?.size, b.lines.allSatisfy({ $0.words.allSatisfy { $0.angle == 0 } }) else { return nil }
            let bold = b.lines.allSatisfy(LayoutLines.allBold)
            let s = (size * 2).rounded() / 2
            if s >= 1.14 * body { return ordered && !bold && s < 1.3 * body ? nil : Look(size: s, bold: bold) }
            // Bold text as large as the body counts when it is short and doesn't read like a sentence.
            if bold, s >= 0.95 * body, b.lines.count <= 2, text.count <= 110, let end = text.last, !".,;:!?-".contains(end), text.range(of: "^(Figure|Fig\\.|Table|Abbildung|Tabelle|Tableau|Tabla|Рис\\.|Табл) ?\\d", options: .regularExpression) == nil { return Look(size: body, bold: true) }
            return nil
        }
        // Body text that is mostly bold, or mostly large, has no headings of that look.
        var chars: [Look: Int] = [:], total = 0
        for p in pages { for b in p.blocks { let c = b.text.count; total += c; if let l = look(b) { chars[l, default: 0] += c } } }
        let real = chars.filter { $0.key.size > body * 1.1 || Double($0.value) < 0.35 * Double(max(1, total)) }.keys
            .sorted { ($0.size, $0.bold ? 1 : 0) > ($1.size, $1.bold ? 1 : 0) }
        var level: [Look: Int] = [:]
        var n = 0
        var last: Look?
        for l in real {
            // Nearly equal sizes share a level.
            if let p = last, p.size / l.size < 1.07, p.bold == l.bold || l.size > body * 1.1 { level[l] = n } else { n += 1; level[l] = n }
            last = l
        }
        for p in pages.indices {
            for b in pages[p].blocks.indices {
                let block = pages[p].blocks[b]
                guard let l = look(block), let found = level[l] else { continue }
                // Bold items in the middle of a numbered list stay list items.
                if case .listItem = block.kind {
                    func item(_ i: Int) -> Bool { guard pages[p].blocks.indices.contains(i) else { return false }; if case .listItem = pages[p].blocks[i].kind { return true }; return false }
                    if l.size <= body * 1.1, item(b - 1) || item(b + 1) { continue }
                    var first = block.lines[0]
                    first = LayoutLine(words: block.marker + first.words, rightToLeft: first.rightToLeft)
                    pages[p].blocks[b].lines[0] = first
                    pages[p].blocks[b].marker = []
                }
                pages[p].blocks[b].kind = .heading(min(6, found))
            }
            // Long titles run over several lines, often set further apart than body text.
            var n = 1
            while n < pages[p].blocks.count {
                let a = pages[p].blocks[n - 1], b = pages[p].blocks[n]
                if case let .heading(x) = a.kind, case let .heading(y) = b.kind, x == y, let u = a.lines.last, let v = b.lines.first, look(a) == look(b),
                   v.baseline - u.baseline > 0, v.baseline - u.baseline < 1.75 * v.size, u.rect.width > 0.5 * pages[p].width, let end = u.text.last, !".?!".contains(end),
                   LayoutLines.marker(v.words) == nil, a.lines.count + b.lines.count <= 4 {
                    pages[p].blocks[n - 1].lines += b.lines
                    pages[p].blocks[n - 1].rect = a.rect.union(b.rect)
                    pages[p].blocks.remove(at: n)
                } else { n += 1 }
            }
        }
    }

    // MARK: Lists

    private static func lists(_ pages: inout [LayoutPageResult]) {
        struct Spot { var page, block: Int; var x: Double; var ordered: Bool; var number: Int? }
        func plain(_ s: Spot) {
            var b = pages[s.page].blocks[s.block]
            b.lines[0] = LayoutLine(words: b.marker + b.lines[0].words, rightToLeft: b.lines[0].rightToLeft)
            b.marker = []
            b.kind = .paragraph(.left)
            pages[s.page].blocks[s.block] = b
        }
        func settle(_ run: [Spot]) {
            guard !run.isEmpty else { return }
            // Indents, grouped, give the levels.
            var steps: [Double] = []
            for x in run.map(\.x).sorted() where steps.last.map({ x - $0 > 6 }) ?? true { steps.append(x) }
            var next: [Int: Int] = [:]
            var keep: [(Spot, Int)] = []
            var fine: [Int: Bool] = [:]
            for s in run {
                let level = min(5, steps.lastIndex { $0 <= s.x + 0.01 } ?? 0)
                for k in next.keys where k > level { next[k] = nil }
                if s.ordered {
                    let want = next[level] ?? 1
                    if s.number != want { fine[level] = false }
                    next[level] = want + 1
                }
                keep.append((s, level))
            }
            for (s, level) in keep {
                // Writers number lists from 1, so any other numbering is kept as written.
                if s.ordered, fine[level] == false { plain(s) } else { pages[s.page].blocks[s.block].kind = .listItem(ordered: s.ordered, level: level) }
            }
        }
        var run: [Spot] = []
        for p in pages.indices {
            for b in pages[p].blocks.indices {
                let block = pages[p].blocks[b]
                if case let .listItem(ordered, _) = block.kind, let first = block.marker.first {
                    let digits = block.marker.map(\.text).joined().filter(\.isNumber)
                    let x = block.lines.first?.rightToLeft == true ? pages[p].width - first.rect.maxX : first.rect.x
                    run.append(Spot(page: p, block: b, x: x, ordered: ordered, number: Int(digits)))
                } else if run.count > 0 { settle(run); run = [] }
            }
        }
        settle(run)
    }

    // MARK: Text that continues

    private static func join(_ pages: inout [LayoutPageResult]) {
        var last: (page: Int, block: Int)?
        for p in pages.indices {
            for b in pages[p].blocks.indices {
                let block = pages[p].blocks[b]
                if case .image = block.kind { continue } // pictures may float inside a paragraph
                defer { last = (p, b) }
                guard let l = last else { continue }
                let before = pages[l.page].blocks[l.block]
                switch (before.kind, block.kind) {
                case (.paragraph, .paragraph), (.listItem, .paragraph):
                    guard let a = before.lines.last, let c = block.lines.first, abs(a.size - c.size) < 0.6, a.rightToLeft == c.rightToLeft, block.lines[0].words.first?.angle == before.lines[0].words.first?.angle,
                          let end = a.text.last, let start = c.text.first else { continue }
                    // Only text that moved to a new column or page can continue.
                    guard l.page != p || block.rect.y < before.rect.maxY - 2 else { continue }
                    let open = !".!?:。！？\"”»)".contains(end)
                    if open, start.isLowercase || (end == "-" && start.isLetter) || LayoutLines.isIdeographic(a.text) && LayoutLines.isIdeographic(c.text) && before.lines.count > 1 { pages[p].blocks[b].continues = true }
                case let (.table(a), .table(c)):
                    if l.page != p, a.columnCount == c.columnCount, zip(a.edges.dropLast(), c.edges.dropLast()).allSatisfy({ abs($0 - $1) < 6 }) { pages[p].blocks[b].continues = true }
                default: break
                }
            }
        }
    }
}
