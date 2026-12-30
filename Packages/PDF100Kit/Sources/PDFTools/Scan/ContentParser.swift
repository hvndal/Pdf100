import Foundation
import QPDFKit

/// Splits page content into operators. It reports byte ranges, so whatever is kept can be copied back unchanged.
enum ContentParser {
    /// An operator name such as "Tj", packed into a number so comparing is cheap.
    struct Name: Equatable, ExpressibleByStringLiteral {
        let raw: UInt32
        init(stringLiteral value: String) { raw = value.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        init(raw: UInt32) { self.raw = raw }
    }
    struct Operation {
        var name: Name
        /// Plain number operands, in order. Numbers inside arrays are left out.
        var numbers: [Double]
        /// The last name operand, with its slash.
        var label: String?
        /// The operands and the operator. For an inline image, everything from BI to EI.
        var range: Range<Int>
    }

    static func parse(_ data: Data, _ visit: (Operation) throws -> Void) rethrows {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            let n = b.count
            var i = 0, start = -1
            var numbers: [Double] = [], label: String?
            while i < n {
                let c = b[i]
                if isSpace(c) { i += 1; continue }
                if c == 0x25 { while i < n, b[i] != 10, b[i] != 13 { i += 1 }; continue }
                if start < 0 { start = i }
                switch c {
                case 0x28: i = skipString(b, i)
                case 0x3C: i = i + 1 < n && b[i + 1] == 0x3C ? skipNested(b, i) : skipHex(b, i)
                case 0x5B: i = skipNested(b, i)
                case 0x2F:
                    let from = i
                    i += 1
                    while i < n, !isSpace(b[i]), !isDelimiter(b[i]) { i += 1 }
                    label = name(b, from, i)
                case 0x29, 0x3E, 0x5D, 0x7B, 0x7D: i += 1
                default:
                    let from = i
                    while i < n, !isSpace(b[i]), !isDelimiter(b[i]) { i += 1 }
                    if let v = number(b, from, i) { numbers.append(v); continue }
                    let length = i - from
                    let isLiteral = (length == 4 && b[from] == 0x74) || (length == 5 && b[from] == 0x66) || (length == 4 && b[from] == 0x6E)
                    if isLiteral { continue }
                    var packed: UInt32 = 0
                    for k in from..<min(i, from + 4) { packed = packed << 8 | UInt32(b[k]) }
                    let op = Name(raw: packed)
                    if op == "BI" { i = skipInlineImage(b, i) }
                    try visit(Operation(name: op, numbers: numbers, label: label, range: start..<i))
                    numbers.removeAll(keepingCapacity: true); label = nil; start = -1
                }
            }
        }
    }

    private typealias Bytes = UnsafeBufferPointer<UInt8>
    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0 }
    private static func isDelimiter(_ c: UInt8) -> Bool {
        switch c { case 0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x7B, 0x7D, 0x2F, 0x25: return true; default: return false }
    }
    private static func skipString(_ b: Bytes, _ at: Int) -> Int {
        var i = at + 1, depth = 1
        while i < b.count, depth > 0 {
            if b[i] == 0x5C { i += 2; continue }
            if b[i] == 0x28 { depth += 1 } else if b[i] == 0x29 { depth -= 1 }
            i += 1
        }
        return min(i, b.count)
    }
    private static func skipHex(_ b: Bytes, _ at: Int) -> Int {
        var i = at + 1
        while i < b.count, b[i] != 0x3E { i += 1 }
        return min(i + 1, b.count)
    }
    /// Skips an array or dictionary, including anything nested in it.
    private static func skipNested(_ b: Bytes, _ at: Int) -> Int {
        var i = at, depth = 0
        while i < b.count {
            switch b[i] {
            case 0x28: i = skipString(b, i); continue
            case 0x25: while i < b.count, b[i] != 10, b[i] != 13 { i += 1 }; continue
            case 0x5B: depth += 1; i += 1
            case 0x5D: depth -= 1; i += 1
            case 0x3C:
                if i + 1 < b.count, b[i + 1] == 0x3C { depth += 1; i += 2 } else { i = skipHex(b, i); continue }
            case 0x3E:
                if i + 1 < b.count, b[i + 1] == 0x3E { depth -= 1; i += 2 } else { i += 1 }
            default: i += 1
            }
            if depth <= 0 { return i }
        }
        return b.count
    }
    /// Finds the end of an inline image. Image bytes can contain "EI" by chance, so what follows has to look like content.
    private static func skipInlineImage(_ b: Bytes, _ at: Int) -> Int {
        var i = at
        while i + 2 < b.count, !(b[i] == 0x49 && b[i + 1] == 0x44 && isSpace(b[i + 2]) && (isSpace(b[i - 1]) || isDelimiter(b[i - 1]))) {
            if b[i] == 0x28 { i = skipString(b, i) } else { i += 1 }
        }
        i += 3
        while i + 1 < b.count {
            if b[i] == 0x45, b[i + 1] == 0x49, isSpace(b[i - 1]), i + 2 >= b.count || isSpace(b[i + 2]) {
                let tail = b[min(i + 2, b.count)..<min(i + 14, b.count)]
                if tail.allSatisfy({ ($0 >= 32 && $0 < 127) || isSpace($0) }) { return i + 2 }
            }
            i += 1
        }
        return b.count
    }
    private static func number(_ b: Bytes, _ from: Int, _ to: Int) -> Double? {
        var i = from, negative = false, value = 0.0, scale = 0.0, digits = 0
        while i < to, b[i] == 0x2D || b[i] == 0x2B { if b[i] == 0x2D { negative = true }; i += 1 }
        while i < to {
            let c = b[i]
            if c == 0x2E { if scale != 0 { return nil }; scale = 1 } else if c >= 48, c <= 57 {
                digits += 1
                if scale == 0 { value = value * 10 + Double(c - 48) } else { scale /= 10; value += Double(c - 48) * scale }
            } else if c == 0x2D, digits > 0 { break } else { return nil }
            i += 1
        }
        return digits > 0 || scale != 0 ? (negative ? -value : value) : nil
    }
    private static func name(_ b: Bytes, _ from: Int, _ to: Int) -> String {
        var out: [UInt8] = [], i = from
        while i < to {
            if b[i] == 0x23, i + 2 < to, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3 } else { out.append(b[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
    private static func hex(_ c: UInt8) -> UInt8? {
        switch c { case 48...57: return c - 48; case 65...70: return c - 55; case 97...102: return c - 87; default: return nil }
    }
}

/// A picture drawn on a page.
struct ImagePlacement {
    var image: PDFObject
    /// Maps the unit square to page space.
    var matrix: PDFMatrix
    var pixelWidth: Int { image["/Width"]?.int ?? 0 }
    var pixelHeight: Int { image["/Height"]?.int ?? 0 }
    /// Size on the page in points.
    var width: Double { (matrix.a * matrix.a + matrix.b * matrix.b).squareRoot() }
    var height: Double { (matrix.c * matrix.c + matrix.d * matrix.d).squareRoot() }
    /// The box around it, as left, bottom, right, top.
    var bounds: [Double] {
        let p = [matrix.apply(0, 0), matrix.apply(1, 0), matrix.apply(0, 1), matrix.apply(1, 1)]
        let xs = p.map(\.x), ys = p.map(\.y)
        return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0]
    }
}

/// What a page is made of.
struct PageSurvey {
    /// Every picture the page draws, including those inside reusable drawings.
    var pictures: [ImagePlacement] = []
    /// Length of the visible and the invisible text, in bytes of content. Good enough to tell "none", "a stamp" and "a page of text" apart.
    var visibleText = 0, hiddenText = 0

    init(_ page: PDFObject) {
        guard let content = page.pageContent else { return }
        walk(content, page.inherited("/Resources"), .identity, 0, 0)
    }
    private mutating func walk(_ content: Data, _ resources: PDFObject?, _ base: PDFMatrix, _ mode: Int, _ depth: Int) {
        guard depth < 12 else { return }
        var known: [String: PDFObject] = [:]
        if let objects = resources?["/XObject"] { for key in objects.keys { known[key] = objects[key] } }
        var matrix = base, hidden = mode == 3, stack: [(PDFMatrix, Bool)] = []
        ContentParser.parse(content) { op in
            switch op.name {
            case "q": stack.append((matrix, hidden))
            case "Q": if let s = stack.popLast() { (matrix, hidden) = s }
            case "Tr": hidden = op.numbers.first == 3
            case "Tj", "TJ", "'", "\"": if hidden { hiddenText += op.range.count } else { visibleText += op.range.count }
            case "cm":
                let v = op.numbers
                if v.count >= 6 { matrix = PDFMatrix(v[0], v[1], v[2], v[3], v[4], v[5]).then(matrix) }
            case "Do":
                guard let label = op.label, let object = known[label], object.isStream, pictures.count < 20_000 else { return }
                if object["/Subtype"]?.name == "/Image" { pictures.append(ImagePlacement(image: object, matrix: matrix)); return }
                guard object["/Subtype"]?.name == "/Form", let inner = object.streamData() else { return }
                var place = matrix
                if let m = object["/Matrix"]?.numbers, m.count == 6 { place = PDFMatrix(m[0], m[1], m[2], m[3], m[4], m[5]).then(matrix) }
                walk(inner, object["/Resources"] ?? resources, place, hidden ? 3 : 0, depth + 1)
            default: break
            }
        }
    }
}

/// Copies page content while leaving some of it out.
struct ContentFilter {
    enum Mode {
        /// Keeps the words and where they stand, but makes them invisible. Everything drawn is dropped.
        case onlyText
        /// Drops invisible words, as an older text layer has, and keeps everything else.
        case withoutHiddenText
    }
    let document: QPDFDocument
    let mode: Mode

    struct Output { var data: Data; var resources: PDFObject?; var hasText = false; var changed = false }

    func run(_ content: Data, resources: PDFObject?, depth: Int = 0, hiddenAtStart: Bool = false) -> Output {
        var out = Data(), result = Output(data: Data(), resources: resources)
        var objects: PDFObject?
        var hidden = hiddenAtStart, stack: [Bool] = [], fresh = 0
        let base = content.startIndex
        func keep(_ range: Range<Int>) { out.append(content[(base + range.lowerBound)..<(base + range.upperBound)]); out.append(10) }
        if mode == .onlyText { out.append(Data("3 Tr\n".utf8)) }
        ContentParser.parse(content) { op in
            switch op.name {
            case "q": stack.append(hidden); keep(op.range)
            case "Q":
                if let h = stack.popLast() { hidden = h } else if mode == .onlyText { return }
                keep(op.range)
            case "Tr":
                hidden = op.numbers.first == 3
                if mode == .withoutHiddenText { keep(op.range) }
            case "Tj", "TJ", "'", "\"":
                if mode == .withoutHiddenText, hidden {
                    result.changed = true
                    if op.name == "'" { out.append(Data("T*\n".utf8)) }
                    if op.name == "\"", op.numbers.count >= 2 {
                        out.append(Data("\(PDFNumber.text(op.numbers[0])) Tw \(PDFNumber.text(op.numbers[1])) Tc T*\n".utf8))
                    }
                    return
                }
                result.hasText = true
                keep(op.range)
            case "Do":
                guard let label = op.label, depth < 8 else { if mode == .withoutHiddenText { keep(op.range) }; return }
                let form = resources?["/XObject"]?[label]
                guard let form, form.isStream, form["/Subtype"]?.name == "/Form", let inner = form.streamData() else {
                    if mode == .withoutHiddenText { keep(op.range) }
                    return
                }
                let nested = run(inner, resources: form["/Resources"] ?? resources, depth: depth + 1, hiddenAtStart: hidden)
                if mode == .onlyText, !nested.hasText { return }
                if mode == .withoutHiddenText, !nested.changed { result.hasText = result.hasText || nested.hasText; keep(op.range); return }
                result.hasText = result.hasText || nested.hasText
                result.changed = true
                let copy = document.newStream(nested.data)
                for key in form.keys where !["/Length", "/Filter", "/DecodeParms", "/Resources", "/Group"].contains(key) { copy[key] = form[key] }
                if mode == .withoutHiddenText, let group = form["/Group"] { copy["/Group"] = group }
                copy["/Resources"] = nested.resources
                if objects == nil { objects = PDFCopy.dictionary(resources?["/XObject"], in: document) }
                while objects?.has("/P100F\(fresh)") == true { fresh += 1 }
                objects?["/P100F\(fresh)"] = copy
                out.append(Data("/P100F\(fresh) Do\n".utf8))
            case "cm", "BT", "ET", "Tc", "Tw", "Tz", "TL", "Tf", "Ts", "Td", "TD", "Tm", "T*", "BMC", "BDC", "EMC", "MP", "DP": keep(op.range)
            default: if mode == .withoutHiddenText { keep(op.range) }
            }
        }
        // Broken files leave states open. Closing them keeps what is drawn afterwards in place.
        if mode == .onlyText { for _ in stack { out.append(Data("Q\n".utf8)) } }
        result.data = out
        if let objects {
            let copy = PDFCopy.dictionary(resources, in: document)
            copy["/XObject"] = objects
            result.resources = copy
        }
        return result
    }
}

enum PDFCopy {
    /// A new dictionary with the same entries, so changing it doesn't change pages that share the original.
    static func dictionary(_ source: PDFObject?, in document: QPDFDocument) -> PDFObject {
        let copy = document.newDictionary()
        if let source { for key in source.keys { copy[key] = source[key] } }
        return copy
    }
}
