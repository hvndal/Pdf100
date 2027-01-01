import Foundation

/// A value written in a content stream.
public indirect enum ContentValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    /// With its leading slash.
    case name(String)
    case string([UInt8])
    case array([ContentValue])
    case dictionary([String: ContentValue])

    public var number: Double? { if case let .number(v) = self { v } else { nil } }
    public var name: String? { if case let .name(v) = self { v } else { nil } }
    public var string: [UInt8]? { if case let .string(v) = self { v } else { nil } }
    public var array: [ContentValue]? { if case let .array(v) = self { v } else { nil } }
    public var dictionary: [String: ContentValue]? { if case let .dictionary(v) = self { v } else { nil } }

    /// PDF syntax for this value.
    public var syntax: String {
        switch self {
        case .null: return "null"
        case let .bool(v): return v ? "true" : "false"
        case let .number(v): return PDFNumber.text(v)
        case let .name(v): return ContentValue.escape(name: v)
        case let .string(v): return ContentValue.hex(v)
        case let .array(v): return "[" + v.map(\.syntax).joined(separator: " ") + "]"
        case let .dictionary(v): return "<<" + v.sorted { $0.key < $1.key }.map { ContentValue.escape(name: $0.key) + " " + $0.value.syntax }.joined(separator: " ") + ">>"
        }
    }
    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = [60]
        out.reserveCapacity(bytes.count * 2 + 2)
        for b in bytes { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)]) }
        out.append(62)
        return String(decoding: out, as: UTF8.self)
    }
    static func escape(name: String) -> String {
        var out = "/"
        for b in PDFName.bytes(name.hasPrefix("/") ? String(name.dropFirst()) : name) {
            if b > 32, b < 127, !ContentLexer.isDelimiter(b), b != 35 { out.unicodeScalars.append(Unicode.Scalar(b)) } else { out += String(format: "#%02X", b) }
        }
        return out
    }
}

/// One operator with its operands, and where it sits in the stream.
public struct ContentOperator: Sendable {
    public struct InlineImage: Sendable {
        /// Keys as written, usually abbreviated.
        public var dictionary: [String: ContentValue]
        public var data: Range<Int>
    }
    public var name: String
    public var operands: [ContentValue]
    /// From the first operand to the end of the operator.
    public var range: Range<Int>
    public var inlineImage: InlineImage?
}

/// Splits a content stream into operators. Forgiving: real files contain stray bytes and broken numbers.
public struct ContentLexer {
    let bytes: [UInt8]
    var at = 0
    /// True if something had to be skipped or guessed.
    public private(set) var isDamaged = false

    public init(_ bytes: [UInt8]) { self.bytes = bytes }

    public static func operators(in bytes: [UInt8]) -> (operators: [ContentOperator], isDamaged: Bool) {
        var lexer = ContentLexer(bytes)
        var out: [ContentOperator] = []
        while let op = lexer.next() { out.append(op) }
        return (out, lexer.isDamaged)
    }

    /// How many saved states a stream leaves open, and how many it restores without having saved them.
    static func balance(_ content: Data) -> (open: Int, extra: Int) {
        var lexer = ContentLexer([UInt8](content)), open = 0, extra = 0
        while let op = lexer.next() { if op.name == "q" { open += 1 } else if op.name == "Q" { if open > 0 { open -= 1 } else { extra += 1 } } }
        return (open, extra)
    }

    static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 10 || b == 13 || b == 9 || b == 0 || b == 12 }
    static func isDelimiter(_ b: UInt8) -> Bool {
        switch b { case 40, 41, 60, 62, 91, 93, 123, 125, 47, 37: true; default: false }
    }
    static func isRegular(_ b: UInt8) -> Bool { !isSpace(b) && !isDelimiter(b) }

    private mutating func skipSpace() {
        while at < bytes.count {
            if ContentLexer.isSpace(bytes[at]) { at += 1 } else if bytes[at] == 37 {
                while at < bytes.count, bytes[at] != 10, bytes[at] != 13 { at += 1 }
            } else { return }
        }
    }

    /// The next operator, or nil at the end.
    public mutating func next() -> ContentOperator? {
        var operands: [ContentValue] = []
        var start: Int?
        while true {
            skipSpace()
            guard at < bytes.count else {
                if !operands.isEmpty { isDamaged = true }
                return nil
            }
            let here = at
            if let value = value(depth: 0) {
                if start == nil { start = here }
                operands.append(value)
                if operands.count > 400_000 { operands.removeFirst(200_000); isDamaged = true }
                continue
            }
            guard at < bytes.count, ContentLexer.isRegular(bytes[at]) else { at = max(at, here) + 1; isDamaged = true; continue }
            let word = word()
            if word == "BI" { return inlineImage(from: start ?? here) }
            return ContentOperator(name: word, operands: operands, range: (start ?? here)..<at, inlineImage: nil)
        }
    }

    private mutating func word() -> String {
        let s = at
        while at < bytes.count, ContentLexer.isRegular(bytes[at]) { at += 1 }
        return String(decoding: bytes[s..<at], as: UTF8.self)
    }

    /// Reads an operand. Returns nil, without moving, if an operator or a stray byte comes next.
    private mutating func value(depth: Int) -> ContentValue? {
        guard at < bytes.count, depth < 64 else { return nil }
        let b = bytes[at]
        switch b {
        case 47: at += 1; return .name("/" + nameText())
        case 40: return .string(literal())
        case 60:
            if at + 1 < bytes.count, bytes[at + 1] == 60 { at += 2; return dictionary(depth: depth) }
            return .string(hexString())
        case 91:
            at += 1
            var items: [ContentValue] = []
            while true {
                skipSpace()
                guard at < bytes.count else { isDamaged = true; return .array(items) }
                if bytes[at] == 93 { at += 1; return .array(items) }
                if let v = value(depth: depth + 1) { items.append(v) } else {
                    isDamaged = true
                    // A missing bracket must not swallow the rest of the page.
                    if ContentLexer.isRegular(bytes[at]) { return .array(items) }
                    at += 1
                }
            }
        case 43, 45, 46, 48...57: return number()
        case 116, 102, 110:
            for (text, v) in [("true", ContentValue.bool(true)), ("false", .bool(false)), ("null", .null)] {
                let w = Array(text.utf8)
                if at + w.count <= bytes.count, bytes[at] == w[0], Array(bytes[at..<(at + w.count)]) == w, at + w.count == bytes.count || !ContentLexer.isRegular(bytes[at + w.count]) {
                    at += w.count; return v
                }
            }
            return nil
        default: return nil
        }
    }

    private mutating func dictionary(depth: Int) -> ContentValue {
        var out: [String: ContentValue] = [:]
        while true {
            skipSpace()
            guard at < bytes.count else { isDamaged = true; return .dictionary(out) }
            if bytes[at] == 62 { at += at + 1 < bytes.count && bytes[at + 1] == 62 ? 2 : 1; return .dictionary(out) }
            guard bytes[at] == 47 else { isDamaged = true; if value(depth: depth + 1) == nil { at += 1 }; continue }
            at += 1
            let key = "/" + nameText()
            skipSpace()
            if at < bytes.count, bytes[at] != 62, let v = value(depth: depth + 1) { out[key] = v } else { isDamaged = true }
        }
    }

    private mutating func nameText() -> String {
        let from = at
        while at < bytes.count, ContentLexer.isRegular(bytes[at]) { at += 1 }
        return PDFName.unescaped(bytes[from..<at])
    }

    private func hexDigit(_ b: UInt8) -> UInt8? {
        switch b { case 48...57: b - 48; case 65...70: b - 55; case 97...102: b - 87; default: nil }
    }

    private mutating func number() -> ContentValue {
        var sign = 1.0, whole = 0.0, scale = 0.0
        while at < bytes.count, bytes[at] == 43 || bytes[at] == 45 { if bytes[at] == 45 { sign = -1 }; at += 1 }
        while at < bytes.count {
            let b = bytes[at]
            if b >= 48, b <= 57 {
                if scale == 0 { whole = whole * 10 + Double(b - 48) } else if scale < 1e15 { whole = whole * 10 + Double(b - 48); scale *= 10 }
            } else if b == 46, scale == 0 { scale = 1 } else if b == 45 || b == 46 {
                // "12-34" and "1.2.3" are read as 12 and 1.2 by every viewer.
                isDamaged = true
                while at < bytes.count, ContentLexer.isRegular(bytes[at]) { at += 1 }
                break
            } else { break }
            at += 1
        }
        return .number(sign * whole / (scale == 0 ? 1 : scale))
    }

    private mutating func literal() -> [UInt8] {
        at += 1
        var out: [UInt8] = [], depth = 1
        while at < bytes.count {
            let b = bytes[at]; at += 1
            switch b {
            case 40: depth += 1; out.append(b)
            case 41: depth -= 1; if depth == 0 { return out }; out.append(b)
            case 13: out.append(10); if at < bytes.count, bytes[at] == 10 { at += 1 }
            case 92:
                guard at < bytes.count else { break }
                let e = bytes[at]; at += 1
                switch e {
                case 110: out.append(10)
                case 114: out.append(13)
                case 116: out.append(9)
                case 98: out.append(8)
                case 102: out.append(12)
                case 13: if at < bytes.count, bytes[at] == 10 { at += 1 }
                case 10: break
                case 48...55:
                    var v = Int(e - 48), n = 1
                    while n < 3, at < bytes.count, bytes[at] >= 48, bytes[at] <= 55 { v = v * 8 + Int(bytes[at] - 48); at += 1; n += 1 }
                    out.append(UInt8(v & 255))
                default: out.append(e)
                }
            default: out.append(b)
            }
        }
        isDamaged = true
        return out
    }

    private mutating func hexString() -> [UInt8] {
        at += 1
        var out: [UInt8] = [], high: UInt8?
        while at < bytes.count, bytes[at] != 62 {
            if let d = hexDigit(bytes[at]) { if let h = high { out.append(h << 4 | d); high = nil } else { high = d } }
            at += 1
        }
        if at >= bytes.count { isDamaged = true } else { at += 1 }
        if let high { out.append(high << 4) }
        return out
    }

    private mutating func inlineImage(from start: Int) -> ContentOperator? {
        var dict: [String: ContentValue] = [:]
        while true {
            skipSpace()
            guard at < bytes.count else { isDamaged = true; return nil }
            if bytes[at] == 47 {
                at += 1
                let key = "/" + nameText()
                skipSpace()
                if let v = value(depth: 0) { dict[key] = v } else { isDamaged = true }
            } else if bytes[at] == 73, at + 1 < bytes.count, bytes[at + 1] == 68 {
                at += 2
                break
            } else { isDamaged = true; at += 1 }
        }
        if at < bytes.count, ContentLexer.isSpace(bytes[at]) { at += bytes[at] == 13 && at + 1 < bytes.count && bytes[at + 1] == 10 ? 2 : 1 }
        let dataStart = at
        var end = bytes.count, after = bytes.count
        var from = dataStart
        if let length = ContentLexer.rawLength(dict), dataStart + length <= bytes.count { from = dataStart + length }
        var i = from
        while i + 1 < bytes.count {
            if bytes[i] == 69, bytes[i + 1] == 73, i == from || ContentLexer.isSpace(bytes[i - 1]) || from > dataStart, i + 2 == bytes.count || !ContentLexer.isRegular(bytes[i + 2]), looksLikeContent(i + 2) {
                end = i; after = i + 2
                break
            }
            i += 1
        }
        if after == bytes.count, end == bytes.count { isDamaged = true }
        if from == dataStart, end > dataStart, end <= bytes.count, end > 0, end < bytes.count || after == bytes.count, ContentLexer.isSpace(bytes[end - 1]) { end -= 1 }
        at = after
        return ContentOperator(name: "BI", operands: [], range: start..<after, inlineImage: .init(dictionary: dict, data: dataStart..<max(dataStart, from > dataStart ? from : end)))
    }
    /// Compressed picture data can contain "EI" by chance; what follows a real one is readable text.
    private func looksLikeContent(_ i: Int) -> Bool {
        for b in bytes[min(i, bytes.count)..<min(i + 12, bytes.count)] where b > 126 || (b < 32 && !ContentLexer.isSpace(b)) { return false }
        return true
    }
    /// Size of an unfiltered inline image, if it can be worked out.
    static func rawLength(_ d: [String: ContentValue]) -> Int? {
        if let f = d["/F"] ?? d["/Filter"], f != .null, f != .array([]) { return nil }
        guard let w = (d["/W"] ?? d["/Width"])?.number?.whole, let h = (d["/H"] ?? d["/Height"])?.number?.whole, w > 0, h > 0, w < 1_000_000, h < 1_000_000, w * h < 1_000_000_000 else { return nil }
        if case .bool(true)? = d["/IM"] ?? d["/ImageMask"] { return (w + 7) / 8 * h }
        guard let bits = ((d["/BPC"] ?? d["/BitsPerComponent"])?.number ?? 8).whole, (1...16).contains(bits) else { return nil }
        let n: Int
        switch d["/CS"] ?? d["/ColorSpace"] {
        case .name("/G"), .name("/DeviceGray"), .name("/CalGray"): n = 1
        case .name("/RGB"), .name("/DeviceRGB"), .name("/CalRGB"): n = 3
        case .name("/CMYK"), .name("/DeviceCMYK"): n = 4
        case let .array(a)? where a.first == .name("/I") || a.first == .name("/Indexed"): n = 1
        default: return nil
        }
        return (w * n * bits + 7) / 8 * h
    }
}
