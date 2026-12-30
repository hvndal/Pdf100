import Foundation
import QPDFKit

/// The text of one page together with where each letter stands, from the page's own text and from words read in its pictures.
struct PageTextIndex {
    private var scalars = String.UnicodeScalarView()
    /// For each scalar: the piece it belongs to, or -1 for spaces and line breaks in between.
    private var owner: [Int] = []
    /// Glyphs or scanned words, in page space, and the line each belongs to. Glyphs of a line that runs at an angle stay apart, with line -1.
    private var pieces: [(box: ContentRect, line: Int)] = []
    private var lineCount = 0
    var text: String { String(scalars) }

    /// Adds the page's own text, hidden text included.
    mutating func add(_ content: PageContent) {
        for line in content.lines() {
            let d = line.direction, isStraight = abs(d.x) < 0.001 || abs(d.y) < 0.001
            var index: [Int: Int] = [:]
            var letters = line.text.unicodeScalars.makeIterator()
            for g in line.map {
                guard let u = letters.next() else { break }
                if g >= 0, index[g] == nil {
                    index[g] = pieces.count
                    pieces.append((box: content.glyphs[g].box, line: isStraight ? lineCount : -1))
                }
                scalars.append(u)
                owner.append(g >= 0 ? index[g] ?? -1 : -1)
            }
            breakLine()
        }
    }
    /// Adds lines read from a picture, each a list of words with their boxes in page space.
    mutating func add(_ lines: [[(text: String, box: ContentRect)]]) {
        for line in lines {
            for (n, w) in line.enumerated() {
                if n > 0 { scalars.append(" "); owner.append(-1) }
                for u in w.text.unicodeScalars { scalars.append(u); owner.append(pieces.count) }
                pieces.append((box: w.box, line: lineCount))
            }
            breakLine()
        }
    }
    private mutating func breakLine() { scalars.append("\n"); owner.append(-1); lineCount += 1 }

    /// The areas to clear for some positions: one box per line.
    func boxes(_ range: Range<Int>) -> [ContentRect] {
        var out: [ContentRect] = [], line = -1
        for i in Set(owner[range]).filter({ $0 >= 0 }).sorted() {
            let p = pieces[i]
            if p.line >= 0, p.line == line, let last = out.last { out[out.count - 1] = last.union(p.box) } else { out.append(p.box) }
            line = p.line
        }
        return out
    }
}
