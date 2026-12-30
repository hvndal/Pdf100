import Foundation

/// Lines into paragraphs, list items and plain text.
enum LayoutLines {
    static func line(_ words: [LayoutWord]) -> LayoutLine {
        var sorted = words.sorted { $0.rect.x < $1.rect.x }
        if !sorted.isEmpty { sorted[0].spaceBefore = true }
        guard sorted.contains(where: { LayoutBidi.isRTL($0.text) }) else { return LayoutLine(words: sorted) }
        var rtl = 0, ltr = 0
        for w in sorted { if LayoutBidi.isRTL(w.text) { rtl += w.text.count } else if LayoutBidi.isLTR(w.text) { ltr += w.text.count } }
        var ordered = LayoutBidi.order(sorted, rightToLeft: rtl >= ltr)
        // A full stop typed after right-to-left text in a left-to-right paragraph lands on the wrong side.
        if rtl >= ltr, ordered.count > 1, let first = ordered.first, ordered[1].spaceBefore == false, first.text.allSatisfy({ ".,!?;:؟،".contains($0) }) {
            ordered.append(ordered.removeFirst())
            ordered[ordered.count - 1].spaceBefore = false
            ordered[0].spaceBefore = true
        }
        return LayoutLine(words: ordered, rightToLeft: rtl >= ltr)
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
            if "-–—*·o§".contains(c), words[used].rect.x - words[used - 1].rect.maxX > 0.2 * first.style.size, c != "o" || first.style.font.lowercased().contains("courier") { return Marker(ordered: false, number: nil, count: used) }
            return nil
        }
        var t = Substring(token)
        let open = t.first == "("
        if open { t = t.dropFirst() }
        guard let end = t.last, end == ")" || (end == "." && !open) else { return nil }
        t = t.dropLast()
        if !t.isEmpty, t.count <= 3, t.allSatisfy({ $0.isASCII && $0.isNumber }) { return Marker(ordered: true, number: Int(t), count: used) }
        if t.count == 1, let c = t.first, c.isASCII, c.isLowercase || (c.isLetter && end == ")") { return Marker(ordered: true, number: nil, count: used) }
        if (2...4).contains(t.count), t.allSatisfy({ "ivx".contains($0) }) { return Marker(ordered: true, number: nil, count: used) }
        return nil
    }

    /// Cuts a bullet that touches its text off into its own word.
    static func loosenBullet(_ line: LayoutLine) -> LayoutLine {
        guard !line.rightToLeft, var first = line.words.first, let c = first.text.first, first.text.count > 1, bullets.contains(c) else { return line }
        let width = first.rect.width / Double(first.text.count)
        var mark = first
        mark.text = String(c); mark.rect.width = width
        first.text.removeFirst(); first.rect.x += width; first.rect.width -= width; first.spaceBefore = true
        return LayoutLine(words: [mark, first] + line.words.dropFirst())
    }

    // MARK: Paragraphs

    /// Groups the lines of one column into paragraphs. `spacing` is the usual distance between lines for a text size.
    static func paragraphs(_ rows: [LayoutRow], page: Int, left: Double, right: Double, spacing: (Double) -> Double) -> [LayoutBlock] {
        let lines = rows.map { loosenBullet(line($0.words)) }
        guard !lines.isEmpty else { return [] }
        let marks = lines.map { marker($0.words) }

        // First cut where spacing, size or weight changes.
        var groups: [[Int]] = [[0]]
        for n in lines.indices.dropFirst() {
            let a = lines[n - 1], b = lines[n]
            let step = b.baseline - a.baseline
            let same = abs(a.size - b.size) <= 0.1 * max(a.size, b.size)
            let usual = spacing(b.size)
            let loose = step > max(usual * 1.16, usual + 0.8)
            let weight = allBold(a) != allBold(b)
            if !same || loose || weight { groups.append([n]) } else { groups[groups.count - 1].append(n) }
        }
        var out: [LayoutBlock] = []
        for g in groups {
            let l = g.map { lines[$0].rect.x }.min() ?? left, r = g.map { lines[$0].rect.maxX }.max() ?? right
            // The more common of the two left edges is where text continues; the other one is where paragraphs start.
            let em = lines[g[0]].size
            let plain = g.filter { marks[$0] == nil }
            let atLeft = plain.filter { lines[$0].rect.x - l < 0.7 * em }.count
            let hanging = plain.count - atLeft > atLeft && plain.count >= 4
            var current: [Int] = []
            let centered = g.allSatisfy { isCentered(lines[$0], left, right) }
            func close() { if !current.isEmpty { out.append(block(current.map { lines[$0] }, marker: marks[current[0]], page: page, left: left, right: right)); current = [] } }
            for n in g {
                guard let p = current.last, let start = current.first else { current = [n]; continue }
                let a = lines[p], b = lines[n]
                var cut = false
                if b.rightToLeft || a.rightToLeft {
                    cut = a.rect.x - l > wordWidth(b) + 0.4 * em || marks[n] != nil && r - b.rect.maxX < 0.5 * em && a.rect.x - l > em
                } else {
                    let bothCentered = centered && (abs(a.rect.x - b.rect.x) > 1 || abs(a.rect.maxX - b.rect.maxX) > 1)
                    let room = r - a.rect.maxX
                    let fits = room > wordWidth(b) + 0.4 * em
                    let ends = a.text.last.map { ".!?:;。！？：…)\"”»".contains($0) } ?? false
                    let opens = b.text.first.map { !$0.isLowercase && $0 != "(" || $0 == "•" } ?? false
                    if let m = marks[n] {
                        cut = !m.ordered || m.number == nil && b.rect.x >= a.rect.x - 0.5 * em && (ends || fits) || m.number != nil && (ends || fits || marks[start]?.ordered == true || gap(b, m) > 0.45 * em)
                    }
                    if !cut, fits, opens || ends, !bothCentered { cut = true }
                    if !cut, !bothCentered, !centered, marks[start] == nil {
                        let indent = b.rect.x - l
                        if hanging { cut = indent < 0.7 * em && p != start } else if indent >= 0.8 * em, indent < 6 * em, a.rect.x - l < 0.7 * em, ends || room < 3 * em { cut = true }
                    }
                    if !cut, marks[start] != nil, marks[n] == nil, b.rect.x < lines[start].rect.x - 0.5 * em { cut = true }
                }
                if cut { close(); current = [n] } else { current.append(n) }
            }
            close()
        }
        return out
    }

    static func allBold(_ l: LayoutLine) -> Bool { l.words.allSatisfy { $0.style.bold || !$0.text.contains(where: { $0.isLetter || $0.isNumber }) } && l.words.contains(where: \.style.bold) }
    private static func gap(_ l: LayoutLine, _ m: Marker) -> Double { l.words[m.count].rect.x - l.words[m.count - 1].rect.maxX }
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
