import Foundation
import QPDFKit

/// Compares two lists of words.
enum TextDiff {
    enum Step: Equatable { case same(Int, Int), removed(Int), added(Int) }

    /// The words of a text with where they are, in UTF-16 units.
    static func words(_ text: String) -> [(word: String, range: NSRange)] {
        let s = text as NSString
        var out: [(String, NSRange)] = [], i = 0
        let space = CharacterSet.whitespacesAndNewlines
        func isSpace(_ c: unichar) -> Bool { guard let u = Unicode.Scalar(c) else { return false }; return space.contains(u) || c == 0xFFFC || c == 0 }
        while i < s.length {
            if isSpace(s.character(at: i)) { i += 1; continue }
            var j = i
            while j < s.length, !isSpace(s.character(at: j)) { j += 1 }
            let r = NSRange(location: i, length: j - i)
            out.append((normal(s.substring(with: r)), r)); i = j
        }
        return out
    }
    /// The same letters written differently (ligatures, curly quotes, soft hyphens, radicals) are the same word.
    static func normal(_ w: String) -> String {
        var s = CJKRadicals.fold(w).precomposedStringWithCompatibilityMapping
        for (a, b) in [("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{00AD}", ""), ("\u{2010}", "-"), ("\u{2011}", "-")] where s.contains(a) { s = s.replacingOccurrences(of: a, with: b) }
        return s
    }

    /// A shortest list of steps from `a` to `b` (Myers). Very different texts fall back to removing and adding everything between the matches found.
    static func steps(_ a: [String], _ b: [String]) -> [Step] {
        var start = 0, endA = a.count, endB = b.count
        while start < endA, start < endB, a[start] == b[start] { start += 1 }
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        var out: [Step] = (0..<start).map { .same($0, $0) }
        out += middle(a, b, start, endA, start, endB)
        for k in 0..<(a.count - endA) { out.append(.same(endA + k, endB + k)) }
        return out
    }
    private static func middle(_ a: [String], _ b: [String], _ a0: Int, _ a1: Int, _ b0: Int, _ b1: Int) -> [Step] {
        let n = a1 - a0, m = b1 - b0
        if n == 0 { return (b0..<b1).map { .added($0) } }
        if m == 0 { return (a0..<a1).map { .removed($0) } }
        let limit = min(n + m, 1500) // about 10 MB of history at most
        var v = [Int](repeating: 0, count: 2 * limit + 3), history: [[Int32]] = []
        let mid = limit + 1
        var found = false
        search: for d in 0...limit {
            // Only the part of `v` this round can read.
            history.append(v[(mid - d - 1)...(mid + d + 1)].map(Int32.init))
            for k in stride(from: -d, through: d, by: 2) {
                var x = k == -d || (k != d && v[mid + k - 1] < v[mid + k + 1]) ? v[mid + k + 1] : v[mid + k - 1] + 1
                var y = x - k
                while x < n, y < m, a[a0 + x] == b[b0 + y] { x += 1; y += 1 }
                v[mid + k] = x
                if x >= n, y >= m { found = true; break search }
            }
        }
        guard found else { return (a0..<a1).map { .removed($0) } + (b0..<b1).map { .added($0) } }
        var x = n, y = m, back: [Step] = []
        for d in stride(from: history.count - 1, through: 0, by: -1) {
            let h = history[d], c = d + 1 // h[c + k] is v at diagonal k
            let k = x - y
            let prev = k == -d || (k != d && h[c + k - 1] < h[c + k + 1]) ? k + 1 : k - 1
            let px = d == 0 ? 0 : Int(h[c + prev]), py = d == 0 ? 0 : px - prev
            while x > px, y > py, x > 0, y > 0, a[a0 + x - 1] == b[b0 + y - 1] { x -= 1; y -= 1; back.append(.same(a0 + x, b0 + y)) }
            if d > 0 { if x == px { y -= 1; back.append(.added(b0 + y)) } else { x -= 1; back.append(.removed(a0 + x)) } }
        }
        return back.reversed()
    }

    /// Words as sorted numbers, so whole pages compare quickly.
    struct Lexicon {
        private var numbers: [String: Int32] = [:]
        mutating func bag(_ words: [String]) -> [Int32] {
            words.map { w in
                if let n = numbers[w] { return n }
                let n = Int32(numbers.count)
                numbers[w] = n
                return n
            }.sorted()
        }
    }
    /// How alike two bags of words are, 0 to 1.
    static func likeness(_ a: [Int32], _ b: [Int32]) -> Double {
        guard a.count + b.count > 0 else { return 0 }
        var i = 0, j = 0, shared = 0
        while i < a.count, j < b.count { if a[i] == b[j] { shared += 1; i += 1; j += 1 } else if a[i] < b[j] { i += 1 } else { j += 1 } }
        return 2 * Double(shared) / Double(a.count + b.count)
    }

    /// Lines up two rows of pages in order. `score` is 0 to 1; pairs under `least` don't match.
    /// Returns pairs, with nil where a page has no partner.
    static func align(_ n: Int, _ m: Int, least: Double, _ score: (Int, Int) -> Double) -> [(Int?, Int?)] {
        var best = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
        var s = [[Double]](repeating: [Double](repeating: 0, count: m), count: n)
        for i in 0..<n { for j in 0..<m { s[i][j] = score(i, j) } }
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                best[i][j] = max(best[i + 1][j], best[i][j + 1], s[i][j] >= least ? s[i][j] + best[i + 1][j + 1] : 0)
            }
        }
        var out: [(Int?, Int?)] = [], i = 0, j = 0, left: [Int] = [], right: [Int] = []
        /// Pages between two matches: the same number on both sides means they were rewritten in place.
        func flush() {
            if left.count == right.count { for (a, b) in zip(left, right) { out.append((a, b)) } } else { out += left.map { ($0, nil) } + right.map { (nil, $0) } }
            left = []; right = []
        }
        while i < n || j < m {
            if i < n, j < m, s[i][j] >= least, best[i][j] == s[i][j] + best[i + 1][j + 1] { flush(); out.append((i, j)); i += 1; j += 1 } else if j >= m || (i < n && best[i + 1][j] >= best[i][j + 1]) { left.append(i); i += 1 } else { right.append(j); j += 1 }
        }
        flush()
        return out
    }
}
