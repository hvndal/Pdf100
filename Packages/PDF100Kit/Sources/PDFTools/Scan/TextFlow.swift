import Foundation

/// Puts lines found on a page into reading order and joins them into paragraphs.
enum TextFlow {
    /// A line of text and its place, measured from the top left in points.
    struct Line: Equatable {
        var text: String
        var left, top, width, height: Double
        var right: Double { left + width }
        var bottom: Double { top + height }
        var middle: Double { top + height / 2 }
    }

    static func text(_ lines: [Line]) -> String {
        let clean = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.width > 0 && $0.height > 0 }
        guard !clean.isEmpty else { return "" }
        let rightToLeft = clean.filter { TextLayer.isRightToLeft($0.text) }.count * 2 > clean.count
        return blocks(clean, rightToLeft, 0).map { paragraphs($0, rightToLeft) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: Columns

    /// Groups of lines to be read one after the other.
    static func blocks(_ lines: [Line], _ rightToLeft: Bool, _ depth: Int) -> [[Line]] {
        let sorted = lines.sorted { $0.top < $1.top }
        guard depth < 4, sorted.count >= 6, let left = sorted.map(\.left).min(), let right = sorted.map(\.right).max(), right > left else { return [sorted] }
        let span = right - left
        var best: (x: Double, crossing: Int)?
        for step in 10...30 {
            let x = left + span * Double(step) / 40
            var crossing = 0
            var a: [Double] = [], b: [Double] = []
            for l in sorted {
                if l.right <= x { a.append(l.width) } else if l.left >= x { b.append(l.width) } else { crossing += 1 }
            }
            // Real columns are both filled with long lines. In a table or an invoice one side is short, and rows must stay together.
            guard a.count >= 3, b.count >= 3, crossing * 4 <= sorted.count, median(a) > span * 0.25, median(b) > span * 0.25 else { continue }
            let center = abs(x - left - span / 2)
            if let c = best, crossing > c.crossing || (crossing == c.crossing && center >= abs(c.x - left - span / 2)) { continue }
            best = (x, crossing)
        }
        guard let cut = best else { return [sorted] }
        var out: [[Line]] = [], one: [Line] = [], two: [Line] = [], wide: [Line] = []
        func flushColumns() {
            for side in rightToLeft ? [two, one] : [one, two] where !side.isEmpty { out += blocks(side, rightToLeft, depth + 1) }
            one = []; two = []
        }
        for l in sorted {
            if l.right <= cut.x { if !wide.isEmpty { out.append(wide); wide = [] }; one.append(l) } else if l.left >= cut.x { if !wide.isEmpty { out.append(wide); wide = [] }; two.append(l) } else {
                flushColumns(); wide.append(l)
            }
        }
        flushColumns()
        if !wide.isEmpty { out.append(wide) }
        return out
    }
    private static func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }

    // MARK: Rows and paragraphs

    /// Joins pieces that stand side by side, such as the cells of a table.
    static func rows(_ lines: [Line], _ rightToLeft: Bool) -> [Line] {
        var groups: [[Line]] = []
        for l in lines.sorted(by: { $0.middle < $1.middle }) {
            if let last = groups.last, let r = last.last {
                let overlap = min(l.bottom, r.bottom) - max(l.top, r.top)
                if overlap > 0.5 * min(l.height, r.height), !last.contains(where: { min($0.right, l.right) - max($0.left, l.left) > 0.3 * min($0.width, l.width) }) {
                    groups[groups.count - 1].append(l); continue
                }
            }
            groups.append([l])
        }
        return groups.map { g in
            let cells = g.sorted { rightToLeft ? $0.left > $1.left : $0.left < $1.left }
            var text = cells[0].text
            for (a, b) in zip(cells, cells.dropFirst()) {
                let gap = rightToLeft ? a.left - b.right : b.left - a.right
                text += (gap > 2 * max(a.height, b.height) ? "\t" : " ") + b.text
            }
            let left = g.map(\.left).min() ?? 0, top = g.map(\.top).min() ?? 0
            return Line(text: text, left: left, top: top, width: (g.map(\.right).max() ?? 0) - left, height: g.map(\.height).max() ?? 0)
        }
    }

    static func paragraphs(_ lines: [Line], _ rightToLeft: Bool) -> String {
        let rows = rows(lines, rightToLeft)
        guard let first = rows.first else { return "" }
        let left = rows.map(\.left).min() ?? 0, right = rows.map(\.right).max() ?? 0
        let gaps = zip(rows, rows.dropFirst()).map { $1.middle - $0.middle }.filter { $0 > 0 }.sorted()
        // The usual distance between lines, taken low so that a page of short paragraphs still counts as such.
        let step = gaps.isEmpty ? 0 : gaps[gaps.count / 3]
        var out: [String] = [], current = first.text, last = first
        for r in rows.dropFirst() {
            if startsParagraph(r, after: last, left, right, step, rightToLeft) { out.append(current); current = r.text } else { current = join(current, r.text) }
            last = r
        }
        out.append(current)
        // Lines that stand close together but aren't one paragraph, as in an address, stay on lines of their own.
        var text = out[0], n = 0
        var index = [0]
        var previous = first
        for r in rows.dropFirst() {
            if startsParagraph(r, after: previous, left, right, step, rightToLeft) { n += 1; index.append(r.middle - previous.middle > max(step * 1.25, r.height * 1.9) ? 1 : 0) }
            previous = r
        }
        for i in 1..<max(1, n + 1) where i < out.count { text += (index[i] == 1 ? "\n\n" : "\n") + out[i] }
        return text
    }

    private static func startsParagraph(_ r: Line, after p: Line, _ left: Double, _ right: Double, _ step: Double, _ rightToLeft: Bool) -> Bool {
        let h = max(r.height, p.height)
        if r.middle - p.middle > max(step * 1.25, h * 1.9) { return true }
        if max(r.height, p.height) > min(r.height, p.height) * 1.4 { return true }
        if r.text.contains("\t") || p.text.contains("\t") { return true }
        if isListItem(r.text) { return true }
        if p.text.hasSuffix(":") { return true }
        // If the first word would still have fitted on the line above, somebody ended that line on purpose.
        let count = Double(max(1, r.text.count))
        let word = Double(isIdeographic(r.text.first) ? 1 : r.text.prefix { !$0.isWhitespace }.count) / count * r.width
        let room = rightToLeft ? p.left - left : right - p.right
        let unit = r.width / count
        if room > word + 3 * unit { return true }
        let indent = rightToLeft ? right - r.right : r.left - left
        let before = rightToLeft ? right - p.right : p.left - left
        return indent > 1.2 * r.height && before < 0.4 * r.height && indent < 6 * r.height
    }

    static func isListItem(_ s: String) -> Bool {
        guard let c = s.first else { return false }
        if "•‣◦▪·–—*-".contains(c) { return s.dropFirst().first?.isWhitespace == true }
        let head = s.prefix { !$0.isWhitespace }
        guard head.count >= 2, head.count <= 4, head.count < s.count, let end = head.last, end == "." || end == ")" else { return false }
        let body = head.dropLast().drop { $0 == "(" }
        return body.allSatisfy(\.isNumber) || (body.count == 1 && body.first?.isLetter == true && end == ")")
    }
    static func isIdeographic(_ c: Character?) -> Bool {
        guard let v = c?.unicodeScalars.first?.value else { return false }
        // Chinese characters, kana and their punctuation. Korean puts spaces between words, so it isn't here.
        return (0x3000...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFFEF).contains(v) || (0x20000...0x3FFFF).contains(v)
    }
    static func join(_ a: String, _ b: String) -> String {
        if isIdeographic(a.last), isIdeographic(b.first) { return a + b }
        if a.hasSuffix("-") || a.hasSuffix("\u{AD}"), let before = a.dropLast().last, before.isLetter, let next = b.first, next.isLowercase { return String(a.dropLast()) + b }
        return a + " " + b
    }
}
