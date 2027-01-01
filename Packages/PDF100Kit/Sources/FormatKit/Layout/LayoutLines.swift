import Foundation

/// Lines into paragraphs, list items and plain text.
enum LayoutLines {
    /// One line in reading order. `near` says that the text around it reads from the right.
    static func line(_ words: [LayoutWord], near: Bool = false) -> LayoutLine {
        var sorted = words.sorted { $0.rect.x < $1.rect.x }
        if !sorted.isEmpty { sorted[0].spaceBefore = true }
        let rtl = LayoutBidi.isRightToLeft(sorted, near: near)
        guard rtl || sorted.contains(where: { LayoutBidi.isRTL($0.text) }) else { return LayoutLine(words: sorted) }
        let letters = sorted.reduce(0) { $0 + (LayoutBidi.isRTL($1.text) ? 1 : LayoutBidi.isLTR($1.text) ? -1 : 0) }
        var ordered = LayoutBidi.order(sorted, rightToLeft: rtl)
        // A bullet on the left of right-to-left text still comes first.
        if rtl, ordered.count > 1, let last = ordered.last, last.text.count == 1, last.text.first.map(bullets.contains) == true {
            ordered.insert(ordered.removeLast(), at: 0)
            ordered[1].spaceBefore = true
        }
        return LayoutLine(words: ordered, rightToLeft: rtl || letters > 0)
    }

    static func isIdeographic(_ s: String) -> Bool { s.unicodeScalars.contains(where: isIdeographic) }
    static func isIdeographic(_ s: Unicode.Scalar) -> Bool {
        switch s.value { case 0x2E80...0x303F, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF: true; default: false }
    }

    // MARK: List markers

    struct Marker { var ordered: Bool; var number: Int?; var count: Int }
    private static let bullets: Set<Character> = ["•", "◦", "▪", "▫", "‣", "●", "○", "■", "□", "➢", "➤", "►", "▶", "✓", "✔", "❖", "◆", "◇", "⁃", "∙", "\u{F0B7}", "\u{F0A7}", "\u{F0D8}", "\u{F0FC}", "\u{F076}", "\u{F0A8}", "\u{F06E}", "\u{F071}"]

    /// Reads a bullet or number at the start of a line. `count` is how many words the marker takes.
    static func marker(_ words: [LayoutWord]) -> Marker? {
        guard let first = words.first, words.count > 1 else { return nil }
        var token = first.text, used = 1
        while used < words.count, !words[used].spaceBefore, token.count < 6 { token += words[used].text; used += 1 }
        guard used < words.count else { return nil }
        if token.count == 1, let c = token.first {
            if bullets.contains(c) { return Marker(ordered: false, number: nil, count: used) }
            if "-–—*·o§".contains(c), space(words[used - 1], words[used]) > 0.2 * first.style.size, c != "o" || first.style.font.lowercased().contains("courier") { return Marker(ordered: false, number: nil, count: used) }
            return nil
        }
        var t = Substring(token)
        let open = t.first == "("
        if open { t = t.dropFirst() }
        let rtl = LayoutBidi.isRTL(words[used].text)
        // "1-" is a usual way to number Arabic lists.
        guard let end = t.last, end == ")" || (end == "." && !open) || (end == "-" && rtl && !open) else { return nil }
        t = t.dropLast()
        let digits = t.compactMap(\.wholeNumberValue)
        if !t.isEmpty, t.count <= 3, digits.count == t.count, digits.allSatisfy({ $0 < 10 }), rtl || t.allSatisfy(\.isASCII) { return Marker(ordered: true, number: digits.reduce(0) { $0 * 10 + $1 }, count: used) }
        guard end != "-" else { return nil }
        if t.count == 1, let c = t.first, c.isASCII, c.isLowercase || (c.isLetter && end == ")") { return Marker(ordered: true, number: nil, count: used) }
        if t.count == 1, rtl, LayoutBidi.isRTL(String(t)) { return Marker(ordered: true, number: nil, count: used) }
        if (2...4).contains(t.count), t.allSatisfy({ "ivx".contains($0) }) { return Marker(ordered: true, number: nil, count: used) }
        return nil
    }

    /// Cuts a bullet that touches its text off into its own word.
    static func loosenBullet(_ line: LayoutLine) -> LayoutLine {
        guard var first = line.words.first, let c = first.text.first, first.text.count > 1, bullets.contains(c) else { return line }
        let width = first.rect.width / Double(first.text.count)
        var mark = first
        mark.text = String(c); mark.rect.width = width
        first.text.removeFirst(); first.rect.width -= width; first.spaceBefore = true
        if line.rightToLeft { mark.rect.x = first.rect.maxX } else { first.rect.x += width }
        return LayoutLine(words: [mark, first] + line.words.dropFirst(), rightToLeft: line.rightToLeft)
    }

    /// The white space between two words, whichever way they read.
    private static func space(_ a: LayoutWord, _ b: LayoutWord) -> Double { max(b.rect.x - a.rect.maxX, a.rect.x - b.rect.maxX) }

    // MARK: Paragraphs

    /// What the lines of a column are measured against.
    struct Column {
        var left, right: Double
        /// How far lines could have run to either side. On a page of short lines only, that is more than they use.
        var reach: ClosedRange<Double>
        /// The size of ordinary text.
        var body: Double
        /// The usual distance between lines for a text size.
        var spacing: (Double) -> Double
        /// The page reads from right to left.
        var rightToLeft = false
    }

    /// Groups the lines of one column into paragraphs.
    static func paragraphs(_ rows: [LayoutRow], page: Int, in column: Column) -> [LayoutBlock] {
        let left = column.left, right = column.right
        let lines = rows.map { loosenBullet(line($0.words, near: column.rightToLeft)) }
        guard !lines.isEmpty else { return [] }
        let marks = lines.map { marker($0.words) }

        // First cut where spacing, size or weight changes.
        var groups: [[Int]] = [[0]]
        for n in lines.indices.dropFirst() {
            let a = lines[n - 1], b = lines[n]
            let step = b.baseline - a.baseline
            let same = abs(a.size - b.size) <= 0.1 * max(a.size, b.size)
            let usual = column.spacing(b.size)
            let loose = step > max(usual * 1.16, usual + 0.8)
            let weight = allBold(a) != allBold(b)
            if !same || loose || weight { groups.append([n]) } else { groups[groups.count - 1].append(n) }
        }
        var out: [LayoutBlock] = []
        for g in groups {
            let l = g.map { lines[$0].rect.x }.min() ?? left, r = g.map { lines[$0].rect.maxX }.max() ?? right
            let em = lines[g[0]].size
            let rtl = 2 * g.filter { lines[$0].rightToLeft }.count >= g.count
            // Lines begin at the right edge where text reads from there.
            func indent(_ n: Int) -> Double { rtl ? r - lines[n].rect.maxX : lines[n].rect.x - l }
            func room(_ n: Int) -> Double { rtl ? lines[n].rect.x - l : r - lines[n].rect.maxX }
            func fits(_ n: Int, after p: Int) -> Bool { room(p) > wordWidth(lines[n]) + 0.4 * em }
            if g.allSatisfy({ marks[$0] == nil }),
               areShort(g.map { lines[$0] }, free: rtl ? l - column.reach.lowerBound : column.reach.upperBound - r, of: rtl ? r - column.reach.lowerBound : column.reach.upperBound - l, body: column.body, fits: zip(g.dropFirst(), g).map { fits($0, after: $1) }) {
                var b = block(g.map { lines[$0] }, marker: nil, page: page, left: left, right: right)
                b.keepsLines = true
                out.append(b)
                continue
            }
            // The more common of the two edges is where text continues; the other one is where paragraphs start.
            let plain = g.filter { marks[$0] == nil }
            let atEdge = plain.filter { indent($0) < 0.7 * em }.count
            let hanging = plain.count - atEdge > atEdge && plain.count >= 4
            var current: [Int] = []
            let centered = g.allSatisfy { isCentered(lines[$0], left, right) }
            func close() { if !current.isEmpty { out.append(block(current.map { lines[$0] }, marker: marks[current[0]], page: page, left: left, right: right)); current = [] } }
            for n in g {
                guard let p = current.last, let start = current.first else { current = [n]; continue }
                let a = lines[p], b = lines[n]
                var cut = false
                let bothCentered = centered && (abs(a.rect.x - b.rect.x) > 1 || abs(a.rect.maxX - b.rect.maxX) > 1)
                let fits = fits(n, after: p)
                let ends = a.text.last.map { ".!?:;。！？：؟۔…)\"”»".contains($0) } ?? false
                let opens = b.text.first.map { !$0.isLowercase && $0 != "(" || $0 == "•" } ?? false
                if let m = marks[n] {
                    cut = !m.ordered || m.number == nil && indent(n) >= indent(p) - 0.5 * em && (ends || fits) || m.number != nil && (ends || fits || marks[start]?.ordered == true || gap(b, m) > 0.45 * em)
                }
                if !cut, fits, opens || ends, !bothCentered { cut = true }
                if !cut, !bothCentered, !centered, marks[start] == nil {
                    let inset = indent(n)
                    if hanging { cut = inset < 0.7 * em && p != start } else if inset >= 0.8 * em, inset < 6 * em, indent(p) < 0.7 * em, ends || room(p) < 3 * em { cut = true }
                }
                if !cut, marks[start] != nil, marks[n] == nil, indent(n) < indent(start) - 0.5 * em { cut = true }
                if cut { close(); current = [n] } else { current.append(n) }
            }
            close()
        }
        return out
    }

    /// Whether every one of these lines was ended on purpose, as in an address or a poem: they all stop well short of
    /// the edge they could have reached, and each opens like a new line would. `free` is the room left beside the longest one.
    private static func areShort(_ lines: [LayoutLine], free: Double, of width: Double, body: Double, fits: [Bool]) -> Bool {
        guard let first = lines.first, lines.count >= 2, first.size < 1.14 * body, !allBold(first) || lines.count >= 3 else { return false }
        guard free > (lines.count == 2 ? 0.4 * width : max(4 * first.size, 0.2 * width)) else { return false }
        func isAddress(_ word: String) -> Bool { word.contains("@") || word.contains("://") || word.hasPrefix("www.") }
        // One word below another line is more often the rest of it.
        if lines.count == 2, !lines[1].text.contains(" "), !isAddress(lines[1].text) { return false }
        var caseless = false
        for (l, fits) in zip(lines.dropFirst(), fits) {
            guard let c = l.text.first(where: { $0.isLetter || $0.isNumber }) else { return false }
            if c.isLetter, !c.isUppercase, !c.isLowercase { caseless = true; continue }
            if c.isLowercase, !fits, !isAddress(String(l.text.prefix { !$0.isWhitespace })) { return false }
        }
        // Scripts without capitals only tell by lines that had room for more.
        return !caseless || 2 * fits.filter { $0 }.count >= fits.count
    }

    static func allBold(_ l: LayoutLine) -> Bool { l.words.allSatisfy { $0.style.bold || !$0.text.contains(where: { $0.isLetter || $0.isNumber }) } && l.words.contains(where: \.style.bold) }
    private static func gap(_ l: LayoutLine, _ m: Marker) -> Double { space(l.words[m.count - 1], l.words[m.count]) }
    private static func wordWidth(_ l: LayoutLine) -> Double {
        guard let f = l.words.first else { return 0 }
        if isIdeographic(f.text) { return l.size }
        var w = f.rect.width
        for x in l.words.dropFirst() { if x.spaceBefore { break }; w += x.rect.width }
        return w
    }
    private static func isCentered(_ l: LayoutLine, _ left: Double, _ right: Double) -> Bool {
        let a = l.rect.x - left, b = right - l.rect.maxX
        return a > 1.2 * l.size && abs(a - b) < max(3, 0.03 * (right - left))
    }

    private static func block(_ lines: [LayoutLine], marker m: Marker?, page: Int, left: Double, right: Double) -> LayoutBlock {
        let rect = LayoutRect.union(lines.map(\.rect))
        if let m, let first = lines.first, m.count < first.words.count {
            var words = Array(first.words[m.count...])
            words[0].spaceBefore = true
            var b = LayoutBlock(kind: .listItem(ordered: m.ordered, level: 0), page: page, rect: rect, lines: [LayoutLine(words: words, rightToLeft: first.rightToLeft)] + lines.dropFirst())
            b.marker = Array(first.words[..<m.count])
            return b
        }
        return LayoutBlock(kind: .paragraph(alignment(lines, left, right)), page: page, rect: rect, lines: lines)
    }

    private static func alignment(_ lines: [LayoutLine], _ left: Double, _ right: Double) -> RichDocument.Alignment {
        guard let size = lines.first?.size, right > left else { return .left }
        if lines.allSatisfy({ isCentered($0, left, right) }) { return .center }
        let rtl = lines.contains(where: \.rightToLeft)
        let starts = lines.map(\.rect.x), ends = lines.map(\.rect.maxX)
        let flushRight = ends.allSatisfy { right - $0 < 2.5 }
        if flushRight, !rtl, let a = starts.min(), let b = starts.max(), a - left > 0.35 * (right - left) || (lines.count >= 3 && b - a > 2 * size && a - left > size) { return .right }
        if lines.count >= 3 {
            let body = lines.dropLast()
            let l = body.dropFirst().map(\.rect.x), r = body.map(\.rect.maxX)
            if let l0 = l.min(), let l1 = l.max(), let r0 = r.min(), let r1 = r.max(), l1 - l0 < 1.5, r1 - r0 < 1.5 { return .justify }
        }
        return rtl ? .right : .left
    }
}
