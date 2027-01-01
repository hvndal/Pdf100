import Foundation

/// The order of letters in Hebrew, Arabic and other scripts that run from right to left.
///
/// A page stores shapes by position, so such a line comes out backwards when it is read from left to right. Words have to be
/// searched, shown and typed the way people read them. Numbers and Latin words inside keep their own direction.
public enum ReadingOrder {
    public static func isRightToLeft(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0660...0x0669, 0x06F0...0x06F9: false
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }
    static func isRightToLeft(_ s: String) -> Bool { s.unicodeScalars.contains(where: isRightToLeft) }
    /// True if letters change their shape or place depending on their neighbors, so only a text engine can write them.
    static func needsShaping(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            switch u.value { case 0x0600...0x07FF, 0x0840...0x0DFF, 0x1000...0x109F, 0x1780...0x17FF: u.properties.isAlphabetic; default: false }
        }
    }

    private enum Kind { case left, right, digit, separator, hyphen, sign, other }
    private static func kind(_ u: Unicode.Scalar) -> Kind {
        if isRightToLeft(u) { return .right }
        if u.properties.numericType != nil { return .digit }
        if u.properties.isAlphabetic { return .left }
        if "%#°‰′″".unicodeScalars.contains(u) || u.properties.generalCategory == .currencySymbol { return .sign }
        if ".,:/".unicodeScalars.contains(u) { return .separator }
        return "+-\u{2010}\u{2011}\u{2212}".unicodeScalars.contains(u) ? .hyphen : .other
    }
    private static func isArabic(_ u: Unicode.Scalar) -> Bool {
        switch u.value { case 0x0600...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFC: u.properties.isAlphabetic; default: false }
    }
    /// The direction of a printed line, told from the letters at its two ends.
    static func startsRight(_ line: [Unicode.Scalar]) -> Bool {
        let letters = line.map(kind).filter { $0 == .left || $0 == .right }
        guard let a = letters.first, let b = letters.last else { return false }
        if a == b { return a == .right }
        return letters.filter { $0 == .right }.count * 2 > letters.count
    }

    /// Turns the printed order of a line into the order it is read in, or the other way around: the same steps lead both ways.
    /// - Parameters:
    ///   - owners: Scalars that came from one shape have the same number and stay together. -1 stands alone.
    ///   - fromRight: True if the line starts at its right end.
    /// - Returns: Positions in `line`.
    static func turned(_ line: [Unicode.Scalar], owners: [Int] = [], fromRight: Bool) -> [Int] {
        var units: [(range: Range<Int>, kind: Kind)] = []
        for (i, u) in line.enumerated() {
            if i > 0, i < owners.count, owners[i] >= 0, owners[i] == owners[i - 1] { units[units.count - 1].range = units[units.count - 1].range.lowerBound..<(i + 1) } else { units.append((i..<(i + 1), kind(u))) }
        }
        // Among Arabic letters a percent sign or a hyphen is no part of a number, so both sides of it change places.
        let inArabic = line.contains(where: isArabic)
        /// The end of a number that starts at `i`, with its signs: "$1,200.50".
        func number(_ i: Int, _ limit: Int) -> (end: Int, hasDigits: Bool) {
            var end = i, hasDigits = false
            while end < limit {
                switch units[end].kind {
                case .digit: hasDigits = true
                case .sign where !inArabic: break
                case .separator where end > i && units[end - 1].kind == .digit && end + 1 < limit && units[end + 1].kind == .digit: break
                case .hyphen where !inArabic && end > i && units[end - 1].kind == .digit && end + 1 < limit && units[end + 1].kind == .digit: break
                default: return (end, hasDigits)
                }
                end += 1
            }
            return (end, hasDigits)
        }
        /// How far a run that starts at `i` reaches: to the last unit in `ends` before one of the kind `stop`.
        func reach(_ i: Int, _ ends: Set<Kind>, before stop: Kind) -> Int {
            var last = i, k = i + 1
            while k < units.count, units[k].kind != stop { if ends.contains(units[k].kind) { last = k }; k += 1 }
            return last
        }
        func backwards(_ part: Range<Int>) -> [Int] {
            var runs: [Range<Int>] = [], i = part.lowerBound
            while i < part.upperBound {
                var end = i + 1
                if units[i].kind == .left {
                    end = min(reach(i, [.left, .digit], before: .right) + 1, part.upperBound)
                    if units[end - 1].kind == .digit { end = number(end - 1, part.upperBound).end }
                } else if units[i].kind == .digit || units[i].kind == .sign {
                    let n = number(i, part.upperBound)
                    if n.hasDigits { end = n.end } else if n.end > i { runs += (i..<n.end).map { $0..<($0 + 1) }; i = n.end; continue }
                }
                runs.append(i..<end); i = end
            }
            return runs.reversed().flatMap { Array($0) }
        }
        var order: [Int] = []
        if fromRight { order = backwards(0..<units.count) } else {
            var i = 0
            while i < units.count {
                let last = units[i].kind == .right ? reach(i, [.right], before: .left) : i
                order += units[i].kind == .right ? backwards(i..<(last + 1)) : [i]
                i = last + 1
            }
        }
        return order.flatMap { Array(units[$0].range) }
    }
    /// A word or line as printed, put into the order it is read in, or the other way around.
    static func turned(_ s: String, fromRight: Bool? = nil) -> String {
        guard isRightToLeft(s) else { return s }
        let u = Array(s.unicodeScalars)
        return String(String.UnicodeScalarView(turned(u, fromRight: fromRight ?? startsRight(u)).map { u[$0] }))
    }

    /// The letters of a word from a text that runs from right to left, from the left end as they are printed. Accents stay with their letter.
    public static func printed(_ word: String) -> [String] {
        let letters = word.map(String.init), owners = letters.enumerated().flatMap { i, c in c.unicodeScalars.map { _ in i } }
        var out: [String] = [], last = -1
        for i in turned(letters.flatMap { Array($0.unicodeScalars) }, owners: owners, fromRight: true).map({ owners[$0] }) where i != last { out.append(letters[i]); last = i }
        return out
    }

    /// Ready-made shapes, such as "ﬁ" or an Arabic letter as it looks inside a word, as the letters they stand for.
    /// Programs often write down these shapes, and a search for the word would miss them.
    static func letters(_ s: String) -> String {
        func isShape(_ u: Unicode.Scalar) -> Bool { switch u.value { case 0xFB00...0xFB4F, 0xFB50...0xFDFF, 0xFE70...0xFEFC: true; default: false } }
        guard s.unicodeScalars.contains(where: isShape) else { return s }
        return s.unicodeScalars.map { isShape($0) ? String($0).precomposedStringWithCompatibilityMapping : String($0) }.joined()
    }
}
