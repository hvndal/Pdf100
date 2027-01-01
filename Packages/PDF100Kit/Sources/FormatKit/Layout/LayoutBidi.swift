import Foundation

/// Right-to-left text is drawn like any other, so letters found from left to right have to be put back in reading order.
///
/// This turns around what a program did when it laid out the line (the Unicode bidirectional rules): right-to-left
/// letters and the marks between them read from the right, while numbers and Latin words inside them keep their order.
enum LayoutBidi {
    static func isRTL(_ s: Unicode.Scalar) -> Bool {
        switch s.value { case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: !(0x0660...0x0669).contains(s.value) && !(0x06F0...0x06F9).contains(s.value); default: false }
    }
    static func isRTL(_ s: String) -> Bool { s.unicodeScalars.contains(where: isRTL) }
    static func isLTR(_ s: String) -> Bool { s.unicodeScalars.contains { $0.properties.isAlphabetic && !isRTL($0) } }
    private static func isArabic(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            switch s.value { case 0x0600...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: s.properties.isAlphabetic && isRTL(s); default: false }
        }
    }

    // MARK: Direction

    /// Whether a line, given as its words from left to right, reads from the right.
    /// `near` says that the text around it does.
    static func isRightToLeft(_ words: [LayoutWord], near: Bool = false) -> Bool {
        var tokens: [String] = []
        for w in words { if w.spaceBefore || tokens.isEmpty { tokens.append(w.text) } else { tokens[tokens.count - 1] += w.text } }
        let rtl = tokens.map { isRTL($0) }, ltr = tokens.indices.map { !rtl[$0] && isLTR(tokens[$0]) }
        let r = rtl.filter { $0 }.count, l = ltr.filter { $0 }.count
        guard r > 0 || near else { return false }
        // A comma stands at the end of its word: on the left of it where text runs from the right. Between two right-to-left
        // words it does so in any line, so only the outer ones tell.
        var right = 0, left = 0
        for n in tokens.indices where tokens[n].count > 1 {
            if let c = tokens[n].first, closing.contains(c), rtl[n] ? n == 0 || ltr[n - 1] : ltr[n] && (n == 0 || rtl[n - 1]) { right += 1 }
            if let c = tokens[n].last, closing.contains(c), rtl[n] || ltr[n] && (n + 1 == tokens.count || rtl[n + 1]) { left += 1 }
        }
        if right != left { return right > left }
        if near { return l < 3 * r || l == 0 }
        if r != l { return r > l }
        // "Email: name@example.com" has two words, and the address says nothing about the direction.
        if zip(tokens, ltr).contains(where: { $1 && ($0.contains("@") || $0.contains("://") || $0.hasPrefix("www.")) }) { return true }
        return tokens.indices.reduce(0) { $0 + (rtl[$1] ? tokens[$1].count : ltr[$1] ? -tokens[$1].count : 0) } >= 0
    }

    /// Whether most lines of a page do.
    static func isRightToLeft(_ rows: [LayoutRow]) -> Bool {
        var right = 0, left = 0
        for r in rows { if isRightToLeft(r.words) { right += 1 } else if r.words.contains(where: { isLTR($0.text) }) { left += 1 } }
        return right > left
    }

    // MARK: Order

    private struct Letter { var word, at: Int; var char: Character; var kind: Kind }
    private enum Kind { case rtl, ltr, digit, arabicDigit, separator, sign, unit, space, other }
    private static let closing: Set<Character> = [".", ",", ";", ":", "!", "?", "…", "،", "؛", "؟", "۔"]
    private static let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "<": ">", "«": "»", "‹": "›"]
    private static let mirror: [Character: Character] = pairs.reduce(into: [:]) { $0[$1.key] = $1.value; $0[$1.value] = $1.key }

    private static func kind(_ c: Character) -> Kind {
        guard let s = c.unicodeScalars.first else { return .other }
        if s.properties.isWhitespace { return .space }
        if ",.:/\u{60C}\u{66B}\u{66C}\u{2044}".contains(c) { return .separator }
        if "+-\u{2212}".contains(c) { return .sign }
        if "%#°‰′″\u{66A}".contains(c) || s.properties.generalCategory == .currencySymbol { return .unit }
        if let n = c.wholeNumberValue, (0...9).contains(n), c.isNumber { return (0x0660...0x0669).contains(s.value) ? .arabicDigit : .digit }
        if c.unicodeScalars.contains(where: isRTL) { return .rtl }
        return s.properties.isAlphabetic ? .ltr : .other
    }

    /// Text in reading order the way it stands on the page, or the other way round: one undoes the other.
    static func turned(_ text: String) -> String {
        var out: [Letter] = [], turned: [Int] = []
        reverse(text.enumerated().map { Letter(word: 0, at: $0.offset, char: $0.element, kind: kind($0.element)) }[...], into: &out, turned: &turned)
        return String(out.map(\.char))
    }

    /// Puts the words of one line, given from left to right, in reading order.
    static func order(_ words: [LayoutWord], rightToLeft: Bool) -> [LayoutWord] {
        var letters: [Letter] = []
        for (n, w) in words.enumerated() {
            if n > 0, w.spaceBefore { letters.append(Letter(word: -1, at: 0, char: " ", kind: .space)) }
            for (k, c) in w.text.enumerated() { letters.append(Letter(word: n, at: k, char: c, kind: kind(c))) }
        }
        var out: [Letter] = [], turned: [Int] = []
        if rightToLeft { reverse(letters[...], into: &out, turned: &turned) } else {
            // Without a Latin word it is a sentence from right to left in a paragraph that isn't marked as such.
            let sentence = !letters.contains { $0.kind == .ltr } && letters.last.map { closing.contains($0.char) } == true
            var n = 0
            while n < letters.count {
                guard let end = stretch(letters, from: n, sentence: sentence) else { out.append(letters[n]); n += 1; continue }
                reverse(letters[n..<end], into: &out, turned: &turned)
                n = end
            }
        }
        // Most files name the bracket that was written, some the one that is seen. Brackets that close before they open tell.
        let seen = matches(out), other = matches(out, turning: Set(turned))
        if other > seen { for n in turned { out[n].char = mirror[out[n].char] ?? out[n].char } }
        return rebuild(out, words)
    }

    /// Where a right-to-left part of a left-to-right line that starts at `n` ends.
    private static func stretch(_ l: [Letter], from n: Int, sentence: Bool) -> Int? {
        var partner: Character?
        if l[n].kind != .rtl {
            guard n == 0 || l[n - 1].kind == .space || l[n - 1].kind == .other else { return nil }
            if let m = mirror[l[n].char] { partner = m } else if ![.digit, .arabicDigit, .unit].contains(l[n].kind) { return nil }
        }
        var end: Int?, closed = partner == nil
        for k in n..<l.count {
            // A number belongs to the part if it touches its first word, or if it is the last word of a sentence.
            if l[k].kind == .ltr || l[k].kind == .space && end == nil && !(sentence && partner == nil && l[n..<k].allSatisfy { [.digit, .arabicDigit, .unit].contains($0.kind) }) { break }
            if l[k].kind == .rtl { end = k + 1 }
        }
        // A bracket belongs to the part if the other one is inside.
        if let partner, let end { closed = l[(n + 1)..<end].contains { $0.char == partner } }
        return closed ? end : nil
    }

    /// Reads a part from the right, with the numbers and Latin words in it the way they stand.
    private static func reverse(_ part: ArraySlice<Letter>, into out: inout [Letter], turned: inout [Int]) {
        let l = Array(part)
        let fixed = leftToRight(l)
        var end = l.count
        while end > 0 {
            if let run = fixed.last(where: { $0.contains(end - 1) }) {
                out += l[run]
                end = run.lowerBound
            } else {
                if mirror[l[end - 1].char] != nil { turned.append(out.count) }
                out.append(l[end - 1])
                end -= 1
            }
        }
    }

    /// The numbers and Latin parts of a right-to-left line.
    private static func leftToRight(_ l: [Letter]) -> [Range<Int>] {
        func at(_ n: Int) -> Kind? { l.indices.contains(n) ? l[n].kind : nil }
        func digit(_ n: Int) -> Bool { at(n) == .digit || at(n) == .arabicDigit }
        let arabicLine = l.contains { isArabic($0.char) }
        var runs: [(range: Range<Int>, latin: Bool)] = []
        var n = 0
        while n < l.count {
            var start = n, end = n
            if at(n) == .ltr { end = n + 1 } else if digit(n) {
                // After Arabic letters a minus or percent sign is not part of the number, so it stands on the other side.
                let before = l[n...].first { $0.kind == .ltr || $0.kind == .rtl && ($0.char.isLetter) }?.char
                let arabic = at(n) == .arabicDigit || before.map(isArabic) ?? false
                end = n + 1
                while digit(end) || digit(end + 1) && (at(end) == .separator || at(end) == .sign && !arabic) { end += 1 }
                if !arabic, before != nil || !arabicLine {
                    let least = runs.last?.range.upperBound ?? 0
                    while start > least, at(start - 1) == .unit { start -= 1 }
                    while at(end) == .unit { end += 1 }
                }
                // A minus, or the plus of a phone number, that was kept in front of its number on purpose.
                if start > 0, at(start - 1) == .sign, start == 1 || ![.rtl, .ltr, .digit, .arabicDigit].contains(at(start - 2)), !"+".contains(l[start - 1].char) || l[start..<end].filter({ $0.kind == .digit }).count >= 8 { start -= 1 }
            } else { n += 1; continue }
            var range = start..<end, latin = at(n) == .ltr
            // A Latin phrase runs on across spaces and marks, and takes the numbers in it along.
            while let last = runs.last, last.latin || latin, joins(l[last.range.upperBound..<range.lowerBound]) {
                range = last.range.lowerBound..<range.upperBound; latin = true
                runs.removeLast()
            }
            runs.append((range, latin))
            n = range.upperBound
        }
        // No line begins with a full stop that is followed by a space: there the mark ends the Latin part before it.
        return runs.map { run in
            var end = run.range.upperBound
            while end < l.count, closing.contains(l[end].char) || "/%".contains(l[end].char) { end += 1 }
            return end == l.count || l[end].kind == .space ? run.range.lowerBound..<end : run.range
        }
    }
    /// Whether two Latin parts with this between them are one phrase. A comma with the space on its left was written from the right.
    private static func joins(_ gap: ArraySlice<Letter>) -> Bool {
        !gap.contains { $0.kind == .rtl } && !zip(gap, gap.dropFirst()).contains { $0.kind == .space && closing.contains($1.char) }
    }

    private static func matches(_ l: [Letter], turning: Set<Int> = []) -> Int {
        var open: [Character] = [], count = 0
        for (n, x) in l.enumerated() {
            let c = turning.contains(n) ? mirror[x.char] ?? x.char : x.char
            if let end = pairs[c] { open.append(end) } else if mirror[c] != nil, open.last == c { open.removeLast(); count += 1 }
        }
        return count
    }

    /// Words again, now in reading order. A word whose letters ended up apart, such as a full stop after a number, becomes two.
    private static func rebuild(_ letters: [Letter], _ words: [LayoutWord]) -> [LayoutWord] {
        var out: [LayoutWord] = []
        var space = true
        var n = 0
        while n < letters.count {
            let first = letters[n]
            guard first.word >= 0 else { space = true; n += 1; continue }
            var end = n
            while end < letters.count, letters[end].word == first.word { end += 1 }
            var w = words[first.word]
            let part = letters[n..<end], all = Double(max(1, w.text.count))
            if part.count < w.text.count, let low = part.map(\.at).min(), let high = part.map(\.at).max() {
                w.rect = LayoutRect(x: w.rect.x + w.rect.width * Double(low) / all, y: w.rect.y, width: w.rect.width * Double(high - low + 1) / all, height: w.rect.height)
            }
            w.text = plain(String(part.map(\.char)))
            w.spaceBefore = space
            out.append(w)
            space = false
            n = end
        }
        return out
    }
    /// Arabic shapes (isolated, initial, medial, final) become plain letters.
    private static func plain(_ s: String) -> String {
        s.unicodeScalars.contains { (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) } ? s.precomposedStringWithCompatibilityMapping : s
    }
}
