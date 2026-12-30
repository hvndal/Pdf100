import Foundation
import QPDFKit

/// Writes recognized words onto pages as invisible text, so they can be searched, selected and copied.
///
/// The font has one empty-looking box for every character. Each character gets its own code with its real Unicode text
/// attached, which works the same for every script. Call `finish` once after the last page.
final class TextLayer {
    private let document: QPDFDocument
    private let font: PDFObject
    private let map: PDFObject
    private let glyphs: PDFObject
    private var codes: [String: Int] = [:]
    private var order: [String] = []

    init(_ document: QPDFDocument) throws {
        self.document = document
        guard let program = Data(base64Encoded: Self.program) else { throw QPDFError(.other, "The text layer font is missing.") }
        let file = document.newStream(program)
        file["/Length1"] = document.newInt(program.count)
        let descriptor = document.makeIndirect(try document.parse(
            "<< /Type /FontDescriptor /FontName /P100Text /Flags 5 /FontBBox [0 -1 500 1000] /ItalicAngle 0 /Ascent 1000 /Descent -1 /CapHeight 1000 /StemV 80 >>"))
        descriptor["/FontFile2"] = file
        glyphs = document.newStream(Data([0, 0]))
        map = document.newStream(Data())
        let descendant = document.makeIndirect(try document.parse(
            "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /P100Text /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /DW 500 >>"))
        descendant["/FontDescriptor"] = descriptor
        descendant["/CIDToGIDMap"] = glyphs
        font = document.makeIndirect(try document.parse("<< /Type /Font /Subtype /Type0 /BaseFont /P100Text /Encoding /Identity-H >>"))
        font["/DescendantFonts"] = document.newArray([descendant])
        font["/ToUnicode"] = map
    }

    /// Adds lines to a page. Their quads are fractions of the page as people see it.
    func add(_ lines: [OCRLine], toPage index: Int) throws {
        let g = document.geometry(ofPage: index)
        var text = ""
        for line in lines { text += content(line, width: g.displayWidth, height: g.displayHeight) }
        guard !text.isEmpty else { return }
        let name = document.addResource(font, category: "/Font", prefix: "P100T", toPage: index)
        let block = "\(g.toPage.operatorText)\nBT 3 Tr\n" + text.replacingOccurrences(of: "/FONT", with: name) + "ET"
        document.appendContent(Data(block.utf8), toPage: document.page(index))
        try document.check()
    }

    /// Completes the font with the characters that were used.
    func finish() {
        var bytes = Data([0, 0])
        for _ in order { bytes.append(contentsOf: [0, 1]) }
        glyphs.setStream(bytes)
        var t = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
        t += "/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
        var at = 0
        while at < order.count {
            let part = order[at..<min(order.count, at + 100)]
            t += "\(part.count) beginbfchar\n"
            for (n, s) in part.enumerated() { t += "<\(Self.hex(at + n + 1))> <\(s.utf16.map { Self.hex(Int($0)) }.joined())>\n" }
            t += "endbfchar\n"
            at += part.count
        }
        t += "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
        map.setStream(Data(t.utf8))
    }

    private func content(_ line: OCRLine, width: Double, height: Double) -> String {
        func point(_ p: CGPoint) -> (x: Double, y: Double) { (Double(p.x) * width, Double(p.y) * height) }
        var a = point(line.quad.bottomLeft), b = point(line.quad.bottomRight)
        let top = point(line.quad.topLeft)
        let size = ((top.x - a.x) * (top.x - a.x) + (top.y - a.y) * (top.y - a.y)).squareRoot()
        // Some viewers select text badly when a line is only slightly tilted, so nearly level lines are made level.
        if abs(b.y - a.y) < 2, abs(b.x - a.x) > 2 { let y = (a.y + b.y) / 2; a.y = y; b.y = y }
        let span = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        guard size > 0.5, span > 0.5 else { return "" }
        let ux = (b.x - a.x) / span, uy = (b.y - a.y) / span
        func along(_ p: CGPoint) -> Double { let q = point(p); return (q.x - a.x) * ux + (q.y - a.y) * uy }
        var out = "/FONT \(PDFNumber.text(size)) Tf\n"
        for (n, word) in line.words.enumerated() {
            let from = along(word.quad.bottomLeft), length = along(word.quad.bottomRight) - from
            let rightToLeft = Self.isRightToLeft(word.text)
            let units = rightToLeft ? Self.visualOrder(word.text) : word.text.map(String.init)
            guard length > 0.1, !units.isEmpty else { continue }
            let advance = length / Double(units.count)
            let spaced = n < line.words.count - 1
            // Right-to-left words are drawn from their left end, so the space that follows one stands on its left.
            let start = rightToLeft && spaced ? from - advance : from
            let glyphs = rightToLeft && spaced ? [" "] + units : spaced ? units + [" "] : units
            let x = a.x + ux * start, y = a.y + uy * start
            let stretch = advance / (size * 0.5) * 100
            out += "\(PDFNumber.text(stretch)) Tz \(PDFNumber.text(ux)) \(PDFNumber.text(uy)) \(PDFNumber.text(-uy)) \(PDFNumber.text(ux)) \(PDFNumber.text(x)) \(PDFNumber.text(y)) Tm <"
            out += glyphs.map { Self.hex(code($0)) }.joined()
            out += "> Tj\n"
        }
        return out
    }

    private func code(_ character: String) -> Int {
        if let c = codes[character] { return c }
        guard order.count < 65_000 else { return 0 }
        order.append(character)
        codes[character] = order.count
        return order.count
    }
    private static func hex(_ v: Int) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, 4 - s.count)) + s }

    static func isRightToLeft(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) && !(0x0660...0x0669).contains($0.value) || (0xFB1D...0xFDFF).contains($0.value) || (0xFE70...0xFEFC).contains($0.value) }
    }
    /// Characters from left to right as printed. Numbers and Latin letters inside keep their own direction.
    static func visualOrder(_ s: String) -> [String] {
        var out: [String] = [], run: [String] = []
        for c in s.reversed() {
            let forward = c.isNumber || (c.isLetter && !isRightToLeft(String(c)))
            if forward { run.insert(String(c), at: 0) } else { out += run; run = []; out.append(String(c)) }
        }
        return out + run
    }

    /// A TrueType font with one box-shaped glyph, half as wide as it is tall.
    private static let program = "AAEAAAAKAIAAAwAgT1MvMkUBRT8AAAEoAAAAYGNtYXAADABzAAABkAAAADRnbHlmKOMxFAAAAcwAAAAYaGVhZGEKRMgAAACsAAAANmhoZWEF3gH1AAAA5AAAACRobXR4AfQAAAAAAYgAAAAGbG9jYQAMAAAAAAHEAAAABm1heHAABAAGAAABCAAAACBuYW1l98VSzgAAAeQAAAB7cG9zdAADAAEAAAJgAAAAIAABAAAAAQAACE58Al8PPPUAAwPoAAAAAAAAAAAAAAAAAAAAAAAAAAAB9APoAAAAAwACAAAAAAAAAAEAAAPo//8AAAH0AAAAAAH0AAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwH0AZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAACAAIAPo//8AAAPoAAEAAAAAAAAAAAAAAAAAAAAgAAAB9AAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAABAAAAIP//AAAAIP///+EAAQAAAAAAAAAAAAwAAAABAAAAAAH0A+gAAwAAMREhEQH0A+j8GAAAAAYATgABAAAAAAABAAgAAAABAAAAAAACAAcACAABAAAAAAAGAAgAAAADAAEECQABABAADwADAAEECQACAA4AHwADAAEECQAGABAAD1AxMDBUZXh0UmVndWxhcgBQADEAMAAwAFQAZQB4AHQAUgBlAGcAdQBsAGEAcgAAAwAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAA=="
}
