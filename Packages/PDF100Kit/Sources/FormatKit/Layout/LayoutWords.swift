import Foundation

/// Turns the page so text that runs down or up the page can be read like normal text.
struct LayoutFrame: Sendable {
    /// Quarter turns clockwise of the reading direction: 0 to 3.
    let turns: Int
    let width, height: Double
    var frameWidth: Double { turns % 2 == 0 ? width : height }
    var frameHeight: Double { turns % 2 == 0 ? height : width }
    func enter(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        switch turns { case 1: (y, width - x); case 2: (width - x, height - y); case 3: (height - y, x); default: (x, y) }
    }
    func leave(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        switch turns { case 1: (width - y, x); case 2: (width - x, height - y); case 3: (y, height - x); default: (x, y) }
    }
    func enter(_ r: LayoutRect) -> LayoutRect { map(r, enter) }
    func leave(_ r: LayoutRect) -> LayoutRect { map(r, leave) }
    private func map(_ r: LayoutRect, _ f: (Double, Double) -> (x: Double, y: Double)) -> LayoutRect {
        if turns == 0 { return r }
        let a = f(r.x, r.y), b = f(r.maxX, r.maxY)
        return LayoutRect(left: min(a.x, b.x), top: min(a.y, b.y), right: max(a.x, b.x), bottom: max(a.y, b.y))
    }
}

/// Words that share a baseline, from left to right.
struct LayoutRow {
    var words: [LayoutWord]
    var baseline: Double
    var rect: LayoutRect
    var size: Double
    init(_ words: [LayoutWord], baseline: Double) {
        self.words = words; self.baseline = baseline
        rect = LayoutRect.union(words.map(\.rect))
        size = LayoutLine(words: words).size
    }
}

enum LayoutWords {
    /// Splits the glyphs by reading direction. Slanted text (often a watermark) comes back on its own.
    static func split(_ page: LayoutPage) -> (upright: [Int: [LayoutGlyph]], slanted: [LayoutGlyph]) {
        var out: [Int: [LayoutGlyph]] = [:], slanted: [LayoutGlyph] = []
        for g in page.glyphs {
            let a = (g.angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            let quarter = (a / 90).rounded()
            if abs(a - quarter * 90) <= 4 { out[Int(quarter) % 4, default: []].append(g) } else { slanted.append(g) }
        }
        return (out, slanted)
    }

    private struct Piece { var glyph: LayoutGlyph; var rect: LayoutRect; var baseline: Double }

    static func rows(_ glyphs: [LayoutGlyph], frame: LayoutFrame, links: [LayoutLink], rules: [LayoutRule]) -> [LayoutRow] {
        var pieces: [Piece] = []
        pieces.reserveCapacity(glyphs.count)
        for g in glyphs {
            let p = frame.enter(g.x, g.y)
            let left = min(p.x, p.x + g.advance), right = max(p.x, p.x + g.advance)
            pieces.append(Piece(glyph: g, rect: LayoutRect(left: left, top: p.y - g.ascent, right: right, bottom: p.y + max(g.descent, 0)), baseline: p.y))
        }
        pieces.sort { ($0.baseline, $0.rect.x) < ($1.baseline, $1.rect.x) }
        var rows: [LayoutRow] = []
        var current: [Piece] = []
        func flush() {
            guard !current.isEmpty else { return }
            let words = words(in: current, frame: frame, links: links)
            if let first = words.first { rows.append(LayoutRow(words, baseline: first.baseline)) }
            current = []
        }
        for p in pieces {
            if let first = current.first, p.baseline - first.baseline > max(0.6, 0.14 * min(first.glyph.style.size, p.glyph.style.size)) { flush() }
            current.append(p)
        }
        flush()
        attachScripts(&rows)
        attachInitials(&rows)
        underline(&rows, rules)
        return rows
    }

    private static func isSpace(_ s: String) -> Bool { !s.isEmpty && s.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0.value == 0x200B } }

    private static func words(in row: [Piece], frame: LayoutFrame, links: [LayoutLink]) -> [LayoutWord] {
        let sorted = row.sorted { $0.rect.x < $1.rect.x }
        var out: [LayoutWord] = []
        var letters: [Piece] = []
        var bold: Set<Int> = []
        var spaceAfter: Set<Int> = []
        var marks: [Piece] = []
        for p in sorted {
            if isSpace(p.glyph.text) {
                if !letters.isEmpty, !spaceAfter.contains(letters.count - 1) { spaceAfter.insert(letters.count - 1) }
                continue
            }
            if p.glyph.text.isEmpty { // a glyph whose text was given to its neighbor
                if var last = letters.last, p.rect.x - last.rect.maxX < p.glyph.style.size { last.rect = last.rect.union(p.rect); letters[letters.count - 1] = last }
                continue
            }
            if combining(p.glyph.text) != nil { marks.append(p); continue }
            // Text drawn twice, slightly shifted, is how some files fake bold.
            if let n = letters.indices.suffix(4).last(where: { letters[$0].glyph.text == p.glyph.text && abs(letters[$0].rect.x - p.rect.x) < 0.09 * p.glyph.style.size }) {
                if abs(letters[n].rect.x - p.rect.x) > 0.01 { bold.insert(n) }
                continue
            }
            letters.append(p)
        }
        // Accents drawn as their own glyph join the letter they sit on.
        for m in marks {
            let c = m.rect.midX
            func off(_ r: LayoutRect) -> Double { c < r.x ? r.x - c : c > r.maxX ? c - r.maxX : 0 }
            let near = letters.indices.min { (off(letters[$0].rect), abs(letters[$0].rect.midX - c)) < (off(letters[$1].rect), abs(letters[$1].rect.midX - c)) }
            let spacing = m.glyph.text.unicodeScalars.allSatisfy { !$0.properties.isGraphemeExtend }
            if let n = near, off(letters[n].rect) < 0.25 * m.glyph.style.size, let mark = combining(m.glyph.text),
               !spacing || (letters[n].glyph.text.last?.isLetter == true && abs(letters[n].rect.midX - c) < 0.2 * m.glyph.style.size) {
                letters[n].glyph.text = (letters[n].glyph.text + mark).precomposedStringWithCanonicalMapping
            } else {
                let at = letters.firstIndex { $0.rect.x > m.rect.x } ?? letters.count
                letters.insert(m, at: at)
                spaceAfter = Set(spaceAfter.map { $0 >= at ? $0 + 1 : $0 })
                bold = Set(bold.map { $0 >= at ? $0 + 1 : $0 })
            }
        }
        guard !letters.isEmpty else { return [] }
        // Spaced-out titles have wide gaps between all letters, so the limit adapts to the row.
        var gaps: [Double] = []
        for n in letters.indices.dropFirst() where !spaceAfter.contains(n - 1) {
            gaps.append((letters[n].rect.x - letters[n - 1].rect.maxX) / max(1, letters[n].glyph.style.size))
        }
        gaps.sort()
        var usual = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
        if letters.count < 6 || usual > 0.4 || usual < 0.03 { usual = 0 }

        for (n, p) in letters.enumerated() {
            var g = p.glyph
            // The letters of a right-to-left word are reversed later; what one glyph stands for is already in order.
            if g.text.count > 1, LayoutBidi.isRTL(g.text) { g.text = String(g.text.reversed()) }
            var style = g.style
            if bold.contains(n) { style.bold = true }
            var link: String?
            if !links.isEmpty {
                let c = frame.leave(p.rect.midX, p.rect.midY)
                link = links.first { $0.rect.contains(c.x, c.y) }?.url
            }
            var space = true
            if n > 0, let last = out.last {
                let em = min(g.style.size, letters[n - 1].glyph.style.size)
                let gap = p.rect.x - letters[n - 1].rect.maxX
                let explicit = spaceAfter.contains(n - 1)
                space = explicit ? gap > 0.05 * em || last.rect.maxX <= p.rect.x + 0.3 * em : gap > (usual + 0.17) * em
                // Letters of right-to-left scripts carry their own spacing.
                if !space, last.style == style, last.link == link {
                    var w = last
                    w.text += g.text; w.rect = w.rect.union(p.rect)
                    if w.sources.last != g.source { w.sources.append(g.source) }
                    out[out.count - 1] = w
                    continue
                }
            }
            var w = LayoutWord(text: g.text, rect: p.rect, baseline: p.baseline, style: style, spaceBefore: space, sources: [g.source], link: link)
            w.angle = Double(frame.turns) * 90
            out.append(w)
        }
        return LayoutBidi.logical(out)
    }

    /// The combining form of an accent, or nil if this is not one.
    private static func combining(_ s: String) -> String? {
        guard let u = s.unicodeScalars.first, s.unicodeScalars.count == 1 else { return nil }
        if u.properties.generalCategory == .nonspacingMark { return s }
        let table: [UInt32: String] = [0xB4: "\u{301}", 0x60: "\u{300}", 0xA8: "\u{308}", 0x2C6: "\u{302}", 0x2DC: "\u{303}", 0xB8: "\u{327}",
                                       0x2C7: "\u{30C}", 0x2DA: "\u{30A}", 0xAF: "\u{304}", 0x2D8: "\u{306}", 0x2D9: "\u{307}", 0x2DD: "\u{30B}"]
        return table[u.value]
    }

    /// Moves small raised or lowered text, such as footnote numbers, into the line it belongs to.
    private static func attachScripts(_ rows: inout [LayoutRow]) {
        guard rows.count > 1 else { return }
        var n = 0
        while n < rows.count {
            var moved: Set<Int> = []
            for (wi, w) in rows[n].words.enumerated() where w.text.count <= 12 {
                for t in [n - 1, n + 1, n - 2, n + 2] where rows.indices.contains(t) {
                    guard let near = rows[t].words.first(where: { o in
                        w.style.size <= 0.86 * o.style.size && o.script == .none
                            && min(w.rect.maxY, o.rect.maxY) - max(w.rect.y, o.rect.y) > 0.4 * w.rect.height
                            && ((w.rect.x >= o.rect.midX && w.rect.x - o.rect.maxX < 0.35 * o.style.size) || (w.rect.maxX <= o.rect.midX && o.rect.x - w.rect.maxX < 0.35 * o.style.size))
                    }) else { continue }
                    let shift = near.baseline - w.baseline
                    guard abs(shift) > 0.08 * near.style.size, abs(shift) < 0.75 * near.style.size else { continue }
                    var word = w
                    word.script = shift > 0 ? .raised : .lowered
                    let gap = w.rect.x >= near.rect.midX ? w.rect.x - near.rect.maxX : 1
                    if gap < 0.12 * near.style.size { word.spaceBefore = false }
                    var words = rows[t].words
                    let at = words.firstIndex { $0.rect.x > word.rect.x } ?? words.count
                    if at < words.count, at > 0 || word.rect.maxX <= words[at].rect.x, words[at].rect.x - word.rect.maxX < 0.12 * near.style.size { words[at].spaceBefore = false }
                    words.insert(word, at: at)
                    rows[t] = LayoutRow(words, baseline: rows[t].baseline)
                    moved.insert(wi)
                    break
                }
            }
            if !moved.isEmpty {
                let rest = rows[n].words.enumerated().filter { !moved.contains($0.offset) }.map(\.element)
                if rest.isEmpty { rows.remove(at: n); continue }
                rows[n] = LayoutRow(rest, baseline: rows[n].baseline)
            }
            n += 1
        }
    }

    /// Joins a large first letter that spans several lines to the word it starts.
    private static func attachInitials(_ rows: inout [LayoutRow]) {
        for n in rows.indices.reversed() {
            guard let w = rows[n].words.first(where: { $0.text.count <= 2 && $0.text.first?.isLetter == true }) else { continue }
            let beside = rows.indices.filter { m in
                m != n && rows[m].baseline < rows[n].baseline + 1 && rows[m].baseline > w.rect.y
                    && rows[m].words.contains { $0.rect.x >= w.rect.maxX - 1 && $0.rect.x - w.rect.maxX < 0.6 * w.style.size && $0.style.size * 1.8 < w.style.size }
            }
            let sameRow = rows[n].words.contains { $0 != w && $0.rect.x >= w.rect.maxX - 1 && $0.style.size * 1.8 < w.style.size }
            guard let top = beside.first, beside.count + (sameRow ? 1 : 0) >= 2,
                  let at = rows[top].words.firstIndex(where: { $0.rect.x >= w.rect.maxX - 1 }) else { continue }
            var words = rows[top].words
            var initial = w
            initial.style = words[at].style
            // Keep the initial from stretching its line over the ones below.
            initial.rect = LayoutRect(left: w.rect.x, top: words[at].rect.y, right: w.rect.maxX, bottom: words[at].rect.maxY)
            initial.baseline = words[at].baseline
            words[at].spaceBefore = false
            words.insert(initial, at: at)
            rows[top] = LayoutRow(words, baseline: rows[top].baseline)
            let rest = rows[n].words.filter { $0 != w }
            if rest.isEmpty { rows.remove(at: n) } else { rows[n] = LayoutRow(rest, baseline: rows[n].baseline) }
        }
    }

    private static func underline(_ rows: inout [LayoutRow], _ rules: [LayoutRule]) {
        let flat = rules.filter { $0.isHorizontal && $0.y1 - $0.y0 < 2 }.sorted { $0.y0 < $1.y0 }
        guard !flat.isEmpty else { return }
        for r in rows.indices {
            for rule in flat where rule.y0 > rows[r].baseline && rule.y0 < rows[r].baseline + 0.24 * rows[r].size {
                for w in rows[r].words.indices {
                    let word = rows[r].words[w]
                    if word.rect.x >= rule.x0 - 2, word.rect.maxX <= rule.x1 + 2, isUnderline(rule, rows[r]) { rows[r].words[w].underline = true }
                }
            }
        }
    }
    /// A line under text is an underline if it starts and ends with words. Otherwise it is a border.
    static func isUnderline(_ rule: LayoutRule, _ row: LayoutRow) -> Bool {
        let em = row.size
        guard rule.isHorizontal, rule.y0 > row.baseline, rule.y0 < row.baseline + 0.24 * em else { return false }
        return row.words.contains { abs($0.rect.x - rule.x0) < 0.4 * em } && row.words.contains { abs($0.rect.maxX - rule.x1) < 0.4 * em }
    }
}

/// Right-to-left text is drawn like any other, so letters found from left to right have to be put back in reading order.
enum LayoutBidi {
    static func isRTL(_ s: Unicode.Scalar) -> Bool {
        switch s.value { case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: !(0x0660...0x0669).contains(s.value) && !(0x06F0...0x06F9).contains(s.value); default: false }
    }
    static func isRTL(_ s: String) -> Bool { s.unicodeScalars.contains(where: isRTL) }
    static func isLTR(_ s: String) -> Bool { s.unicodeScalars.contains { $0.properties.isAlphabetic && !isRTL($0) } }

    /// Words come in from left to right. Letters of each right-to-left word are reversed here; the order of words is set by `order`.
    static func logical(_ words: [LayoutWord]) -> [LayoutWord] {
        guard words.contains(where: { isRTL($0.text) }) else { return words }
        return words.map { w in
            guard isRTL(w.text) else { return w }
            var out = w
            out.text = reversed(w.text)
            return out
        }
    }
    static func reversed(_ text: String) -> String {
        // Numbers and Latin parts inside the word keep their order.
        var runs: [(rtl: Bool, text: String)] = []
        for c in text {
            let rtl = c.unicodeScalars.contains(where: isRTL) || !(c.isLetter || c.isNumber)
            if let last = runs.last, last.rtl == rtl { runs[runs.count - 1].text = rtl ? String(c) + last.text : last.text + String(c) } else { runs.append((rtl, String(c))) }
        }
        let joined = runs.reversed().map(\.text).joined()
        // Arabic shapes (isolated, initial, medial, final) become plain letters.
        guard joined.unicodeScalars.contains(where: { (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }) else { return joined }
        return joined.precomposedStringWithCompatibilityMapping
    }
    /// Puts the words of one line in reading order.
    static func order(_ words: [LayoutWord], rightToLeft: Bool) -> [LayoutWord] {
        guard words.contains(where: { isRTL($0.text) }) else { return words }
        // Runs that read against the line's direction.
        var groups: [[LayoutWord]] = []
        var against: [Bool] = []
        for w in words {
            let a = rightToLeft ? !isRTL(w.text) && (isLTR(w.text) || w.text.contains(where: \.isNumber)) : isRTL(w.text)
            if let last = against.last, last == a { groups[groups.count - 1].append(w) } else { groups.append([w]); against.append(a) }
        }
        var out: [LayoutWord] = []
        for (g, a) in rightToLeft ? Array(zip(groups, against)).reversed() : Array(zip(groups, against)) {
            out += rightToLeft == a ? g : g.reversed()
        }
        // A space belongs between two words if there was one between them on the page.
        let place = Dictionary(uniqueKeysWithValues: words.enumerated().map { (Key($0.element), $0.offset) }.reduce(into: [Key: Int]()) { $0[$1.0] = $1.1 }.map { ($0.key, $0.value) })
        for n in out.indices.dropFirst() {
            guard let i = place[Key(out[n - 1])], let j = place[Key(out[n])] else { continue }
            out[n].spaceBefore = abs(i - j) == 1 ? words[max(i, j)].spaceBefore : true
        }
        return out
    }
    private struct Key: Hashable { let x, y: Double; let text: String; init(_ w: LayoutWord) { x = w.rect.x; y = w.rect.y; text = w.text } }
}
