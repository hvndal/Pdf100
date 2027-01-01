import Foundation

/// Turns the text of a page into text boxes that lie where the text was.
public struct LayoutSlides: Sendable {
    private let composer: LayoutComposer

    public init(_ result: LayoutResult) {
        var detail = LayoutResult.Detail(styled: true)
        detail.exactColors = true
        composer = LayoutComposer(words: result.vocabulary, detail: detail)
    }

    private struct Piece { var lines: [LayoutLine]; var together: Bool }

    /// The boxes, and the pieces of text in the page's content they stand for. Slanted text and text without
    /// readable letters is not among them, so it can stay in the page picture.
    public func boxes(_ page: LayoutPageResult) -> (boxes: [SlideContent.TextBox], sources: Set<LayoutSource>) {
        var pieces: [Piece] = page.furniture.map { Piece(lines: [$0], together: false) }
        for b in page.blocks {
            switch b.kind {
            case .image: continue
            case let .table(t):
                for row in t.rows { for c in row where !c.covered && !c.lines.isEmpty { pieces.append(Piece(lines: c.lines, together: true)) } }
            case let .paragraph(a): pieces.append(Piece(lines: b.lines, together: (a == .left || a == .justify) && !b.keepsLines))
            case .heading: pieces.append(Piece(lines: b.lines, together: false))
            case .listItem:
                // Bullets often come from a symbol font whose characters mean nothing in another font.
                let marker = b.marker.map { w in
                    var w = w
                    if Self.isPrivate(w.text) { w.text = "\u{2022}"; w.style.font = "" }
                    return w
                }
                if !marker.isEmpty { pieces.append(Piece(lines: [LayoutLine(words: marker)], together: false)) }
                pieces.append(Piece(lines: b.lines, together: true))
            }
        }
        func words(_ p: Piece) -> [LayoutWord] { p.lines.flatMap(\.words) }
        var kept: Set<LayoutSource> = []
        // One instruction can draw text of several pieces, and it is either in the picture or in boxes, never in both.
        var changed = true
        while changed {
            changed = false
            pieces.removeAll { p in
                let all = words(p)
                guard all.contains(where: { w in w.angle != 0 || w.text.contains("\u{FFFD}") || Self.isPrivate(w.text) || w.sources.contains(where: kept.contains) }) else { return false }
                for w in all { kept.formUnion(w.sources) }
                changed = true
                return true
            }
        }
        var boxes: [SlideContent.TextBox] = [], sources: Set<LayoutSource> = []
        for p in pieces {
            for w in words(p) { sources.formUnion(w.sources) }
            // Centered lines, lines from right to left and lines that don't run on keep their place only one by one.
            if p.together, p.lines.count > 1, !p.lines.contains(where: \.rightToLeft) {
                if let b = box(p.lines) { boxes.append(b) }
            } else { boxes += p.lines.flatMap(Self.parts).compactMap { box([$0]) } }
        }
        return (boxes, sources)
    }

    private static func isPrivate(_ text: String) -> Bool { text.unicodeScalars.contains { (0xE000...0xF8FF).contains($0.value) } }

    /// A line cut at its wide gaps, so that a page number at the other edge stays there.
    private static func parts(_ line: LayoutLine) -> [LayoutLine] {
        var out: [[LayoutWord]] = []
        for w in line.words {
            if let last = out.last?.last, LayoutLines.space(last, w) < 3 * line.size { out[out.count - 1].append(w) } else { out.append([w]) }
        }
        return out.map { LayoutLine(words: $0, rightToLeft: line.rightToLeft) }
    }

    private func box(_ lines: [LayoutLine]) -> SlideContent.TextBox? {
        guard let first = lines.first else { return nil }
        let rect = lines.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let runs: [RichDocument.Run] = composer.runs(lines).map { r in
            var r = r
            if r.size == nil { r.size = (first.size * 2).rounded() / 2 }
            return r
        }
        guard runs.contains(where: { !$0.text.allSatisfy(\.isWhitespace) }) else { return nil }
        // A little room keeps a replacement font with wider letters from breaking lines elsewhere.
        let width = rect.width * 1.03 + 2
        return SlideContent.TextBox(x: first.rightToLeft ? rect.maxX - width : rect.x, y: rect.y, width: width, height: rect.height, paragraphs: [runs])
    }
}
