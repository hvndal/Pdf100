import Foundation

/// Writes lines of real text into a new drawing, picking fonts that can show every letter.
public final class TextSetter {
    public let document: QPDFDocument
    private let donor: TextEditor.Donor
    private var standard: [ContentStyle: StandardFont] = [:]
    private var names: [(object: PDFObject, name: String)] = []
    /// Letters that no font could show.
    public private(set) var missing = ""

    public init(_ document: QPDFDocument, donor: @escaping TextEditor.Donor) { self.document = document; self.donor = donor }

    public struct Line { public let runs: [FontRun]; public let width: Double }

    public func standardFont(_ style: ContentStyle) throws -> StandardFont {
        if let f = standard[style] { return f }
        let f = try StandardFont(document, style)
        standard[style] = f
        return f
    }
    /// Tries the wanted font, then a standard one, then an embedded one from the system.
    public func line(_ text: String, font: ContentFont? = nil, style: ContentStyle) throws -> Line {
        if text.isEmpty { return Line(runs: [], width: 0) }
        var runs: [FontRun]
        if let font = usable(font, for: text), let r = FontRun(text, font: font) { runs = [r] } else if let r = try standardFont(style).run(text) { runs = [r] } else if let r = try donor(text, style) { runs = r } else {
            // Show what can be shown and tell the caller about the rest.
            let base = try standardFont(style)
            let kept = text.filter { base.font.code(for: String($0)) != nil }
            missing += text.filter { base.font.code(for: String($0)) == nil }
            runs = [base.run(kept)].compactMap { $0 }
        }
        runs = runs.filter { $0.glyphCount > 0 || $0.width != 0 }
        return Line(runs: runs, width: runs.reduce(0) { $0 + $1.width } / 1000)
    }
    /// Writing letter by letter works from left to right only. Hebrew, Arabic and Hindi need the system to lay them out.
    private func usable(_ font: ContentFont?, for text: String) -> ContentFont? {
        guard let font, !font.isVertical, !ReadingOrder.isRightToLeft(text), !ReadingOrder.needsShaping(text) else { return nil }
        return font
    }
    /// Breaks text into lines no wider than `width` points.
    public func wrap(_ text: String, font: ContentFont? = nil, style: ContentStyle, size: Double, width: Double) throws -> [Line] {
        var out: [Line] = []
        for paragraph in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            var current = ""
            let level = try level(String(paragraph), font: font, style: style)
            func fits(_ s: String) throws -> Bool { try s.reduce(0) { try $0 + measure($1, level: level, font: font, style: style) } * size <= width + 0.01 }
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let next = current.isEmpty ? word : current + " " + word
                if try fits(next) { current = next; continue }
                if !current.isEmpty { out.append(try line(current, font: font, style: style)) }
                current = ""
                // A word wider than the box is split between letters.
                for ch in word { if !current.isEmpty, try !fits(current + String(ch)) { out.append(try line(current, font: font, style: style)); current = "" }; current.append(ch) }
            }
            out.append(try line(current, font: font, style: style))
        }
        return out
    }
    /// Which font a text needs: 0 for the wanted one, 1 for a standard one, 2 for one from the system.
    private func level(_ text: String, font: ContentFont?, style: ContentStyle) throws -> Int {
        if let font = usable(font, for: text), FontRun(text, font: font) != nil { return 0 }
        return try standardFont(style).run(text) != nil ? 1 : 2
    }
    private struct Letter: Hashable { let character: Character; let style: ContentStyle }
    private var measured: [Letter: Double] = [:]
    private func measure(_ ch: Character, level: Int, font: ContentFont?, style: ContentStyle) throws -> Double {
        if level == 0, let font { return (FontRun(String(ch), font: font)?.width ?? 0) / 1000 }
        if level == 1 { return try (standardFont(style).run(String(ch))?.width ?? 0) / 1000 }
        // Asking the system for each letter is slow, so remember the answers.
        let key = Letter(character: ch, style: style)
        if let w = measured[key] { return w }
        let runs = ch == " " ? nil : try donor(String(ch), style)
        let w = runs.map { $0.reduce(0) { $0 + $1.width } / 1000 } ?? (ch == " " ? 0.278 : 0.6)
        measured[key] = w
        return w
    }
    private func name(_ font: PDFObject) -> String {
        if let n = names.first(where: { $0.object.isIndirect && $0.object.objectID == font.objectID }) { return n.name }
        let f = font.isIndirect ? font : document.makeIndirect(font)
        names.append((f, "/P\(names.count)"))
        return names[names.count - 1].name
    }
    /// Operators that show a line, for use between BT and ET with the pen already in place.
    public func syntax(_ line: Line, size: Double) -> String {
        line.runs.map { "\(name($0.font)) \(PDFNumber.text(size)) Tf \(PageContent.array($0.pieces)) TJ" }.joined(separator: " ")
    }
    /// The fonts used so far, as a resource dictionary.
    public func resources() -> PDFObject {
        let fonts = document.newDictionary()
        for n in names { fonts[n.name] = n.object }
        return document.newDictionary(["/Font": fonts])
    }
    /// Forgets the fonts, to start the next drawing.
    public func reset() { names = [] }
}

/// Small helpers for drawings built by hand.
enum Draw {
    static func color(_ c: [Double]?, stroke: Bool) -> String? {
        guard let c, [1, 3, 4].contains(c.count) else { return nil }
        let op = c.count == 1 ? "g" : c.count == 3 ? "rg" : "k"
        return c.map(PDFNumber.text).joined(separator: " ") + " " + (stroke ? op.uppercased() : op)
    }
    static func n(_ v: Double...) -> String { v.map(PDFNumber.text).joined(separator: " ") }
    static func ellipse(_ r: ContentRect) -> String {
        let k = 0.5523, cx = r.midX, cy = r.midY, a = r.width / 2, b = r.height / 2
        return [n(cx + a, cy) + " m", n(cx + a, cy + k * b, cx + k * a, cy + b, cx, cy + b) + " c", n(cx - k * a, cy + b, cx - a, cy + k * b, cx - a, cy) + " c",
                n(cx - a, cy - k * b, cx - k * a, cy - b, cx, cy - b) + " c", n(cx + k * a, cy - b, cx + a, cy - k * b, cx + a, cy) + " c h"].joined(separator: " ")
    }
    static func form(_ d: QPDFDocument, _ content: String, box: ContentRect, matrix: PDFMatrix = .identity, resources: PDFObject? = nil) -> PDFObject {
        let s = d.newStream(Data(content.utf8))
        s["/Type"] = d.newName("XObject"); s["/Subtype"] = d.newName("Form")
        s["/BBox"] = d.newArray(numbers: box.numbers)
        if matrix != .identity { s["/Matrix"] = d.newArray(numbers: [matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f]) }
        s["/Resources"] = resources ?? d.newDictionary()
        return d.makeIndirect(s)
    }
}
