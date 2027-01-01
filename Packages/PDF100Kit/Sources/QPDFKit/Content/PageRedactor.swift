import Foundation

/// Takes everything under some boxes out of a page's content, rather than covering it.
public final class PageRedactor {
    public enum Outcome: Equatable {
        case edited
        /// The content can't be changed with certainty. The page must be turned into a picture.
        case needsPicture
    }
    public let content: PageContent
    public let boxes: [ContentRect]
    /// What was taken out, one string per piece of a line.
    public private(set) var removedText: [String] = []
    public private(set) var glyphCount = 0, imageCount = 0, pathCount = 0

    public init(_ content: PageContent, boxes: [ContentRect]) { self.content = content; self.boxes = boxes.filter { $0.area > 0 } }

    /// True if a glyph's ink lies in one of the boxes.
    public static func isHit(_ g: ContentGlyph, _ boxes: [ContentRect]) -> Bool {
        let near = g.box
        guard near.area < 1e-3 || boxes.contains(where: { $0.overlaps(near) }) else { return false }
        let x0 = g.width > 0.02 ? g.width * 0.1 : -0.05, x1 = g.width > 0.02 ? g.width * 0.9 : 0.05
        let quad = [(x0, 0.0), (x1, 0.0), (x1, 0.62), (x0, 0.62)].map { g.matrix.point(ContentPoint($0.0, $0.1)) }
        let whole = ContentShapes.area(quad)
        // Text of size zero can't be seen, but can still be copied.
        if whole < 1e-4 { return boxes.contains { $0.contains(g.origin) } }
        return boxes.contains { ContentShapes.area(ContentShapes.clip(quad, to: $0)) > max(1e-9, whole * 0.02) }
    }

    /// Edits the content. Commit it afterwards if the result is `.edited`.
    public func run(decoder: ImageRedaction.Decoder) throws -> Outcome {
        guard !boxes.isEmpty else { return .edited }
        if !content.problems.isDisjoint(with: ["syntax", "nesting", "size", "drawing"]) { return .needsPicture }
        if content.masks.contains(where: isShown) { return .needsPicture }

        var hits = Set<Int>()
        for (i, g) in content.glyphs.enumerated() {
            if !g.font.isReliable, boxes.contains(where: { $0.inset(-40).overlaps(g.box) }) { return .needsPicture }
            guard PageRedactor.isHit(g, boxes) else { continue }
            // Patterns can hold words and pictures that this can't cut. And a very wide "letter" is a word cut from a scan, which would stay in the font.
            if content.shows[g.show].pattern != nil || (g.font.isType3 && g.width > 2 * (g.font.ascent - g.font.descent)) { return .needsPicture }
            hits.insert(i)
        }
        glyphCount = hits.count
        removedText = PageRedactor.pieces(content, hits)
        for show in Set(hits.map { content.glyphs[$0].show }) {
            let s = content.shows[show]
            let pieces: [PageContent.ShowPiece] = content.pieces(show: show).map { glyph, piece in
                if let glyph, hits.contains(glyph) { return .move(content.advance(content.glyphs[glyph])) }
                return piece
            }
            content.scopes[s.scope].edits[s.op] = content.syntax(show: show, pieces: pieces)
        }
        for g in hits { content.stripText(from: content.glyphs[g].marked) }

        for image in content.images {
            let touching = boxes.filter { box in
                guard box.overlaps(image.box) else { return false }
                return ContentShapes.area(ContentShapes.clip([(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].map { image.matrix.point(ContentPoint($0.0, $0.1)) }, to: box)) > 0
            }
            guard !touching.isEmpty else { continue }
            if image.isPatterned { return .needsPicture }
            imageCount += 1
            content.stripText(from: image.marked)
            let scope = content.scopes[image.scope]
            if touching.contains(where: { $0.contains(image.box) }) || image.matrix.reversed == nil { scope.edits[image.op] = ""; continue }
            guard let source = try image.object ?? ImageRedaction.object(scope.operators[image.op], bytes: scope.bytes, resources: scope.resources, document: content.document),
                  let copy = try ImageRedaction.clear(source, boxes: touching, matrix: image.matrix, resources: scope.resources, document: content.document, decoder: decoder) else { return .needsPicture }
            scope.edits[image.op] = scope.add(copy, category: "/XObject", prefix: "P100I") + " Do"
        }

        for path in content.paths {
            let reach = path.isStroked ? path.lineWidth / 2 : 0
            let touching = boxes.filter { $0.overlaps(path.box.inset(-max(reach, 0.01))) }
            guard !touching.isEmpty else { continue }
            if path.pattern != nil { return .needsPicture }
            if cut(path, touching) { content.stripText(from: path.marked) }
        }
        return .edited
    }

    /// True if a transparency mask draws something in a box, or can't be read. A shape stands out through its mask even if the content itself is only a colored area.
    private func isShown(_ mask: ContentMask) -> Bool {
        guard mask.form["/Resources"] != nil, let inside = try? PageContent(document: content.document, form: mask.form, matrix: mask.matrix) else { return true }
        if !inside.problems.isEmpty || !inside.masks.isEmpty { return true }
        func touches(_ r: ContentRect) -> Bool { boxes.contains { $0.overlaps(r) } }
        return inside.glyphs.contains { touches($0.box) } || inside.images.contains { touches($0.box) }
            || inside.paths.contains { p in
                let r = p.box.inset(-max(p.isStroked ? p.lineWidth / 2 : 0, 0.01))
                // A plain area behind the whole box says nothing.
                return touches(r) && !(p.isRectangle && !p.isStroked && p.pattern == nil && boxes.allSatisfy { !$0.overlaps(r) || r.contains($0) })
            }
    }

    /// Returns true if anything of the path was in the boxes.
    private func cut(_ path: ContentPath, _ boxes: [ContentRect]) -> Bool {
        let parts = ContentShapes.subpaths(path.elements)
        let closing = path.isFilled || path.clip != 0
        // A clip in the shape of a plain box says nothing, and changing it could hide the rest of the page.
        if !path.isFilled, !path.isStroked, path.isRectangle { return false }
        guard parts.contains(where: { s in boxes.contains { ContentShapes.touches(s, $0, closing: closing) } }) else { return false }
        let scope = content.scopes[path.scope]
        pathCount += 1
        for i in path.ops where ["m", "l", "c", "v", "y", "h", "re", "W", "W*"].contains(scope.operators[i].name) { scope.edits[i] = "" }
        guard let back = path.ctm.reversed else { scope.edits[path.ops.upperBound] = "n"; return true }

        func text(_ p: ContentPoint) -> String { let q = back.point(p); return PDFNumber.text(q.x) + " " + PDFNumber.text(q.y) }
        func original(_ s: ContentShapes.Subpath) -> String {
            s.elements.map { e in
                switch e {
                case let .move(p): text(p) + " m"
                case let .line(p): text(p) + " l"
                case let .curve(a, b, c): text(a) + " " + text(b) + " " + text(c) + " c"
                case .close: "h"
                }
            }.joined(separator: " ")
        }
        func polyline(_ p: [ContentPoint], close: Bool) -> String {
            p.enumerated().map { text($1) + ($0 == 0 ? " m" : " l") }.joined(separator: " ") + (close ? " h" : "")
        }
        var out: [String] = []
        if path.isFilled || path.clip != 0 {
            var area: [String] = []
            for s in parts {
                let near = boxes.filter { ContentShapes.touches(s, $0, closing: true) }
                if near.isEmpty { area.append(original(s)); continue }
                var pieces = [s.points]
                for b in near { pieces = pieces.flatMap { ContentShapes.subtract(b, from: $0) } }
                area += pieces.map { polyline($0, close: true) }
            }
            let shape = area.joined(separator: " ")
            if path.isFilled, !shape.isEmpty { out.append(shape + (path.isEvenOdd ? " f*" : " f")) }
            if path.isStroked { out.append(contentsOf: [line()].filter { !$0.isEmpty }) }
            if path.clip != 0 { out.append((shape.isEmpty ? "0 0 0 0 re" : shape) + (path.clip == 2 ? " W* n" : " W n")) }
        } else if path.isStroked { out.append(line()) }

        func line() -> String {
            var lines: [String] = []
            for s in parts {
                let near = boxes.filter { ContentShapes.touches(s, $0, closing: false) }
                if near.isEmpty { lines.append(original(s)); continue }
                var pieces = [s.isClosed ? s.points + [s.points[0]] : s.points]
                for b in near { pieces = pieces.flatMap { ContentShapes.subtract(b, fromLine: $0) } }
                lines += pieces.map { polyline($0, close: false) }
            }
            return lines.isEmpty ? "" : lines.joined(separator: " ") + " S"
        }
        scope.edits[path.ops.upperBound] = out.isEmpty ? "n" : out.joined(separator: "\n")
        return true
    }

    /// The words in the boxes, for pages that can't be edited and turn into a picture.
    public static func text(of content: PageContent, in boxes: [ContentRect]) -> [String] {
        pieces(content, Set(content.glyphs.indices.filter { isHit(content.glyphs[$0], boxes) }))
    }

    /// The removed letters as readable pieces.
    static func pieces(_ content: PageContent, _ hits: Set<Int>) -> [String] {
        var out: [String] = []
        for line in content.lines() {
            var piece = "", scalars = Array(line.text.unicodeScalars)[...]
            for g in line.map {
                let u = scalars.removeFirst()
                if g >= 0 ? hits.contains(g) : !piece.isEmpty { piece.unicodeScalars.append(u) } else { out.append(piece); piece = "" }
            }
            out.append(piece)
        }
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
