import Foundation

/// How substitute text should look.
public struct ContentStyle: Hashable, Sendable {
    public var isBold, isItalic, isSerif, isFixedPitch: Bool
    public init(isBold: Bool = false, isItalic: Bool = false, isSerif: Bool = false, isFixedPitch: Bool = false) { self.isBold = isBold; self.isItalic = isItalic; self.isSerif = isSerif; self.isFixedPitch = isFixedPitch }
    public init(_ f: ContentFont) { self.init(isBold: f.isBold, isItalic: f.isItalic, isSerif: f.isSerif, isFixedPitch: f.isFixedPitch) }
}

/// Text already turned into codes of one font.
public struct FontRun {
    /// A font object of the document being changed.
    public let font: PDFObject
    public let pieces: [PageContent.ShowPiece]
    /// In thousandths of the font size.
    public let width: Double
    /// How many of the pieces are plain one byte spaces, which word spacing widens.
    public let glyphCount: Int
    public init(font: PDFObject, pieces: [PageContent.ShowPiece], width: Double, glyphCount: Int) { self.font = font; self.pieces = pieces; self.width = width; self.glyphCount = glyphCount }

    /// Reads the text of a one line PDF, made by a system text engine, as runs of its embedded fonts, copied into `target`.
    /// Returns nil if part of the text is a picture, as emoji are.
    public static func runs(of source: QPDFDocument, into target: QPDFDocument) throws -> [FontRun]? {
        let content = try PageContent(document: source, page: 0, paths: false)
        guard content.images.isEmpty, !content.glyphs.isEmpty, content.problems.isEmpty else { return nil }
        var out: [FontRun] = [], pieces: [PageContent.ShowPiece] = [], width = 0.0, count = 0
        var font: ContentFont?, pen: Double?
        let size = content.glyphs.map(\.size).max() ?? 1
        // Marks set above or below the line, and the boxes a system draws for letters it doesn't know, can't be written as one line.
        guard let base = content.glyphs.map(\.origin.y).max(), content.glyphs.allSatisfy({ abs($0.origin.y - base) < size * 0.02 && abs($0.size - size) < size * 0.05 && !$0.font.baseName.contains("LastResort") }) else { return nil }
        func close() {
            if let font, count > 0 { out.append(FontRun(font: target.copyForeign(font.object), pieces: pieces, width: width, glyphCount: count)) }
            pieces = []; width = 0; count = 0
        }
        for g in content.glyphs.sorted(by: { $0.origin.x < $1.origin.x }) {
            guard g.font.isEmbedded, !g.font.isVertical else { return nil }
            if font !== g.font { close(); font = g.font }
            if let pen {
                let gap = (g.origin.x - pen) / size * 1000
                if abs(gap) > 0.5 { pieces.append(.move(gap)); width += gap }
            }
            pieces.append(.bytes(ContentFont.bytes(g.code)))
            width += g.width * 1000
            count += 1
            pen = g.end.x
        }
        close()
        return out
    }
}

/// One of the 14 fonts every reader has, for text in Western European languages.
public final class StandardFont {
    public let object: PDFObject
    public let font: ContentFont
    public init(_ document: QPDFDocument, _ style: ContentStyle = ContentStyle()) throws {
        let family = style.isFixedPitch ? "Courier" : style.isSerif ? "Times" : "Helvetica"
        let slant = style.isSerif && !style.isFixedPitch ? "Italic" : "Oblique"
        var name = family + (style.isBold || style.isItalic ? "-" : "") + (style.isBold ? "Bold" : "") + (style.isItalic ? slant : "")
        if name == "Times" { name = "Times-Roman" }
        object = document.makeIndirect(try document.parse("<< /Type /Font /Subtype /Type1 /BaseFont /\(name) /Encoding /WinAnsiEncoding >>"))
        font = ContentFont(object)
    }
    /// Nil if a character isn't in the font.
    public func run(_ text: String) -> FontRun? { FontRun(text, font: font) }
}

extension FontRun {
    /// Encodes text in an existing font. Nil if it lacks a character.
    public init?(_ text: String, font: ContentFont) {
        var pieces: [PageContent.ShowPiece] = [], width = 0.0, n = 0
        for ch in text {
            if let c = font.code(for: String(ch)) {
                pieces.append(.bytes(ContentFont.bytes(c)))
                width += font.isVertical ? font.vertical(c).advance * 1000 : font.width(c) * 1000
                n += 1
            } else if ch == " " || ch == "\u{A0}" || ch == "\t" {
                // Many subset fonts have no space; the original file then moves the pen instead.
                let gap = font.isVertical ? -500.0 : font.isFixedPitch ? 600.0 : 260.0
                pieces.append(.move(gap)); width += gap
            } else if ch.unicodeScalars.count > 1 {
                for u in ch.unicodeScalars {
                    guard let c = font.code(for: String(u)) else { return nil }
                    pieces.append(.bytes(ContentFont.bytes(c)))
                    width += font.width(c) * 1000
                    n += 1
                }
            } else { return nil }
        }
        self.init(font: font.object, pieces: pieces, width: width, glyphCount: n)
    }
}

/// Changes lines of text in place, keeping position, size, color and, where it can, the font.
public final class TextEditor {
    public typealias Donor = (String, ContentStyle) throws -> [FontRun]?
    public enum Failure: Error, Equatable { case unsupportedCharacters(String) }

    private let content: PageContent
    private let donor: Donor
    private var removed: Set<Int> = []
    /// Extra distance along the line for glyphs that follow a change, in points.
    private var shifted: [Int: Double] = [:]
    /// `shift` is where the new text starts, seen from the place of the old one, in points.
    private struct Insertion { let runs: [FontRun]; let ownFont: Bool; var shift = 0.0 }
    private var before: [Int: Insertion] = [:], after: [Int: Insertion] = [:]
    /// True if some text had to use another font.
    public private(set) var usedSubstitute = false
    /// How far each edited line now reaches past its old end, in points. Lines read from the right reach past their left end.
    public private(set) var growth: [(line: ContentLine, by: Double)] = []

    public init(_ content: PageContent, donor: @escaping Donor) { self.content = content; self.donor = donor }

    public func replace(_ line: ContentLine, with new: String) throws {
        // Everything here works from the left end of the line to its right end, whatever way it is read.
        let old = line.printed.text, map = line.printed.map, fromRight = line.startsRight
        let clean = new.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: "")
        if clean == line.text { return }
        var text = Array(ReadingOrder.turned(clean, fromRight: fromRight).unicodeScalars)
        var p = 0, s = 0
        while p < min(old.count, text.count), old[p] == text[p] { p += 1 }
        while s < min(old.count, text.count) - p, old[old.count - 1 - s] == text[text.count - 1 - s] { s += 1 }
        func tidy() {
            // Don't cut through a ligature or an accented letter.
            func joined(_ i: Int) -> Bool { i > 0 && i < old.count && (map[i] == map[i - 1] && map[i] >= 0 || old[i].properties.isGraphemeExtend) }
            func marks(_ i: Int) -> Bool { i > 0 && i < text.count && text[i].properties.isGraphemeExtend }
            while p > 0, joined(p) || marks(p) { p -= 1 }
            while s > 0, joined(old.count - s) || marks(text.count - s) { s -= 1 }
        }
        tidy()
        func middle() -> String { String(String.UnicodeScalarView(text[p..<(text.count - s)])) }
        func widen() {
            while p > 0, !old[p - 1].properties.isWhitespace { p -= 1 }
            while s > 0, !old[old.count - s].properties.isWhitespace { s -= 1 }
            tidy()
        }
        // In Arabic or Hindi a letter also changes the look of the ones next to it.
        let isShaped = ReadingOrder.needsShaping(middle() + String(String.UnicodeScalarView(old[p..<(old.count - s)])))
        if isShaped { widen() }

        func style() -> Int {
            let range = p..<(old.count - s)
            if let g = range.lazy.map({ map[$0] }).first(where: { $0 >= 0 }) { return g }
            if let g = map[..<p].last(where: { $0 >= 0 }) { return g }
            return map.first { $0 >= 0 } ?? line.glyphs[0]
        }
        var model = content.glyphs[style()]
        var insertion: Insertion?
        if p < text.count - s {
            if !isShaped, let run = FontRun(middle(), font: model.font) { insertion = Insertion(runs: [run], ownFont: true) } else {
                // Change whole words, so one word never mixes two fonts.
                widen()
                model = content.glyphs[style()]
                let words = ReadingOrder.turned(middle(), fromRight: fromRight)
                guard let runs = try donor(words, ContentStyle(model.font)), !runs.isEmpty else { throw Failure.unsupportedCharacters(words) }
                insertion = Insertion(runs: runs, ownFont: false)
                usedSubstitute = true
            }
        }

        let d = line.direction
        func along(_ q: ContentPoint) -> Double { q.x * d.x + q.y * d.y }
        let gone = (p..<(old.count - s)).map { map[$0] }.filter { $0 >= 0 }
        let previous = map[..<p].last { $0 >= 0 }, next = map[(old.count - s)...].first { $0 >= 0 }
        let state = content.shows[model.show]
        /// Points on the page per thousandth of the font size.
        let unit = model.font.isVertical ? abs(model.matrix.scaleY) / 1000 : model.matrix.scaleX / 1000

        // Where the change starts and how much room the old text took.
        let from: Double
        if let first = gone.first { from = along(content.ends(content.glyphs[first]).start) } else if let previous { from = along(content.ends(content.glyphs[previous]).end) } else { from = along(line.start) }
        var to = from
        if let next { to = along(content.ends(content.glyphs[next]).start) } else if let last = gone.last { to = along(content.ends(content.glyphs[last]).end) }
        var width = 0.0
        if let insertion {
            let spacing = state.size == 0 ? 0 : state.characterSpacing / state.size * 1000
            for r in insertion.runs { width += (abs(r.width) + Double(r.glyphCount) * spacing) * unit }
        }
        // A gap that stood for a space goes when the words around it go.
        let delta = from + width - to
        removed.formUnion(gone)
        // The end where reading starts stays in place.
        if fromRight {
            insertion?.shift = -delta
            for i in 0..<p where map[i] >= 0 { shifted[map[i]] = -delta }
        } else { for i in (old.count - s)..<old.count where map[i] >= 0 { shifted[map[i]] = delta } }
        if let insertion {
            if let first = gone.first { before[first] = insertion } else if let previous { after[previous] = insertion } else if let next { before[next] = insertion }
        }
        if delta > 0.01 { growth.append((line, delta)) }
        strip(glyphs: gone + [previous, next].compactMap { $0 })
    }

    /// Removes stored copies of the text, which would otherwise still be read aloud and copied.
    private func strip(glyphs: [Int]) { for g in glyphs { content.stripText(from: content.glyphs[g].marked) } }

    /// Puts the changes into the content's edit list. Call once, before `commit`.
    public func apply() {
        var touched = Set(removed.map { content.glyphs[$0].show })
        for g in shifted.keys { touched.insert(content.glyphs[g].show) }
        for g in before.keys { touched.insert(content.glyphs[g].show) }
        for g in after.keys { touched.insert(content.glyphs[g].show) }
        for index in touched {
            let show = content.shows[index], scope = content.scopes[show.scope]
            var parts: [(font: String?, pieces: [PageContent.ShowPiece])] = [(nil, [])]
            var offset = 0.0
            func put(_ p: PageContent.ShowPiece) { parts[parts.count - 1].pieces.append(p) }
            func insert(_ insertion: Insertion, unit: Double) {
                let spacing = show.size == 0 ? 0 : show.characterSpacing / show.size * 1000
                if insertion.shift != 0, unit != 0 { put(.move(insertion.shift / unit - offset)); offset = insertion.shift / unit }
                for run in insertion.runs {
                    if !insertion.ownFont { parts.append((scope.add(run.font, category: "/Font", prefix: "P100F"), [])) }
                    run.pieces.forEach(put)
                    offset += run.width + Double(run.glyphCount) * spacing
                    // Word spacing applies to one byte spaces only; undo it so the measured width is right.
                    if show.wordSpacing != 0, show.size != 0 {
                        for case let .bytes(b) in run.pieces where b == [32] { offset += show.wordSpacing / show.size * 1000 }
                    }
                }
                if !insertion.ownFont { parts.append((nil, [])) }
            }
            for (glyph, piece) in content.pieces(show: index) {
                guard let glyph else { put(piece); continue }
                let g = content.glyphs[glyph]
                let unit = (g.font.isVertical ? -g.matrix.scaleY : g.matrix.scaleX) / 1000
                if let i = before[glyph] { insert(i, unit: unit) }
                if removed.contains(glyph) { put(.move(content.advance(g))) } else {
                    let want = unit == 0 ? 0 : (shifted[glyph] ?? 0) / unit
                    if abs(want - offset) > 0.01 { put(.move(want - offset)); offset = want }
                    put(piece)
                }
                if let i = after[glyph] { insert(i, unit: unit) }
            }
            if abs(offset) > 0.01 { put(.move(-offset)) }

            var out = ""
            for (n, part) in parts.enumerated() {
                if n > 0 {
                    let name = part.font ?? show.fontName ?? scope.add(show.font.object, category: "/Font", prefix: "P100F")
                    out += " \(ContentValue.escape(name: name)) \(PDFNumber.text(show.size)) Tf "
                }
                if n == 0 { out += content.syntax(show: index, pieces: part.pieces) } else if !part.pieces.isEmpty { out += PageContent.array(part.pieces) + " TJ" }
            }
            scope.edits[show.op] = out
        }
    }
}

extension PageContent {
    static let textKeys: Set<String> = ["/ActualText", "/Alt", "/E", "/T", "/Contents", "/Title"]
    /// Drops replacement text from a marked section and everything around it.
    func stripText(from index: Int) {
        var i = index
        while i >= 0 {
            let m = marked[i], scope = scopes[m.scope]
            if scope.edits[m.op] == nil {
                if let values = m.inline, values.keys.contains(where: PageContent.textKeys.contains) {
                    let kept = values.filter { !PageContent.textKeys.contains($0.key) }
                    scope.edits[m.op] = "\(ContentValue.escape(name: m.tag)) \(ContentValue.dictionary(kept).syntax) BDC"
                } else if let p = m.properties, p.keys.contains(where: PageContent.textKeys.contains) {
                    let copy = document.newDictionary()
                    for key in p.keys where !PageContent.textKeys.contains(key) { copy[key] = p[key] }
                    let name = scope.add(copy, category: "/Properties", prefix: "P100M")
                    scope.edits[m.op] = "\(ContentValue.escape(name: m.tag)) \(name) BDC"
                }
            }
            i = m.parent
        }
    }
}
