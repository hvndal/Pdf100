import Foundation

/// One operand of a page's drawing instructions.
enum ExportOperand {
    case number(Double)
    case name(String)
    case string([UInt8])
    case array([ExportOperand])
    case dictionary([String: ExportOperand])
    case bool(Bool)
    case null

    var number: Double? { if case let .number(v) = self { return v }; return nil }
    var name: String? { if case let .name(v) = self { return v }; return nil }
    var string: [UInt8]? { if case let .string(v) = self { return v }; return nil }
    var array: [ExportOperand]? { if case let .array(v) = self { return v }; return nil }
    var dictionary: [String: ExportOperand]? { if case let .dictionary(v) = self { return v }; return nil }
    subscript(key: String) -> ExportOperand? { dictionary?[key] }
}

/// One operator with its operands, and the bytes it takes up in the stream.
struct ExportOp {
    var name: String
    var operands: [ExportOperand]
    var start: Int
    var end: Int
    /// Picture data of an inline image.
    var inlineData: Range<Int>?
}

/// Splits a content stream into operators. Damaged parts are skipped rather than ending the page.
struct ExportLexer {
    private let b: [UInt8]
    private var i = 0

    static func ops(_ data: Data) -> [ExportOp] {
        var lexer = ExportLexer(b: [UInt8](data))
        return lexer.run()
    }
    private init(b: [UInt8]) { self.b = b }

    private static let kinds: [UInt8] = {
        var t = [UInt8](repeating: 0, count: 256) // 0 regular, 1 white, 2 delimiter
        for c in [0, 9, 10, 12, 13, 32] { t[c] = 1 }
        for c in "()<>[]{}/%".utf8 { t[Int(c)] = 2 }
        return t
    }()
    private func isWhite(_ c: UInt8) -> Bool { Self.kinds[Int(c)] == 1 }
    private func isRegular(_ c: UInt8) -> Bool { Self.kinds[Int(c)] == 0 }

    private mutating func skipSpace() {
        while i < b.count {
            if isWhite(b[i]) { i += 1 } else if b[i] == 0x25 { while i < b.count, b[i] != 10, b[i] != 13 { i += 1 } } else { return }
        }
    }

    private mutating func run() -> [ExportOp] {
        var out: [ExportOp] = []
        var stack: [ExportOperand] = []
        var start = -1
        while true {
            skipSpace()
            guard i < b.count else { return out }
            if start < 0 { start = i }
            let c = b[i]
            if isRegular(c), !(c >= 0x30 && c <= 0x39), c != 0x2B, c != 0x2D, c != 0x2E {
                let from = i
                while i < b.count, isRegular(b[i]) { i += 1 }
                let word = String(decoding: b[from..<i], as: UTF8.self)
                switch word {
                case "true": stack.append(.bool(true)); continue
                case "false": stack.append(.bool(false)); continue
                case "null": stack.append(.null); continue
                default: break
                }
                var op = ExportOp(name: word, operands: stack, start: start, end: i, inlineData: nil)
                if word == "BI" { inlineImage(&op) }
                out.append(op)
                stack = []; start = -1
                continue
            }
            if let v = operand(depth: 0) { stack.append(v) }
            // Broken streams can pile up operands without ever using them.
            if stack.count > 5000 { stack = []; start = -1 }
        }
    }

    private mutating func operand(depth: Int) -> ExportOperand? {
        skipSpace()
        guard i < b.count else { return nil }
        let c = b[i]
        switch c {
        case 0x2F: return .name(name())
        case 0x28: return .string(literal())
        case 0x3C:
            if i + 1 < b.count, b[i + 1] == 0x3C {
                i += 2
                var d: [String: ExportOperand] = [:]
                while true {
                    skipSpace()
                    guard i < b.count else { return .dictionary(d) }
                    if b[i] == 0x3E { i += (i + 1 < b.count && b[i + 1] == 0x3E) ? 2 : 1; return .dictionary(d) }
                    guard b[i] == 0x2F else { if depth > 40 || operand(depth: depth + 1) == nil { i += i < b.count ? 1 : 0 }; continue }
                    let key = name()
                    if let v = operand(depth: depth + 1) { d[key] = v }
                }
            }
            return .string(hex())
        case 0x5B:
            i += 1
            var a: [ExportOperand] = []
            while true {
                skipSpace()
                guard i < b.count else { return .array(a) }
                if b[i] == 0x5D { i += 1; return .array(a) }
                let before = i
                if depth < 40, let v = operand(depth: depth + 1) { a.append(v) }
                if i == before { i += 1 }
            }
        case 0x29, 0x3E, 0x5D, 0x7B, 0x7D: i += 1; return nil
        default: break
        }
        let from = i
        while i < b.count, isRegular(b[i]) { i += 1 }
        if from == i { i += 1; return nil }
        if let v = Self.number(b[from..<i]) { return .number(v) }
        switch String(decoding: b[from..<i], as: UTF8.self) { case "true": return .bool(true); case "false": return .bool(false); default: return .null }
    }

    static func number(_ s: ArraySlice<UInt8>) -> Double? {
        var sign = 1.0, value = 0.0, scale = 0.0, digits = false
        for c in s {
            switch c {
            case 0x2D: if digits { return sign * value }; sign = -1 // "12-34" is read as 12, like other readers do
            case 0x2B: break
            case 0x2E: if scale > 0 { return digits ? sign * value : nil }; scale = 1
            case 0x30...0x39:
                digits = true
                if scale > 0 { scale /= 10; value += Double(c - 0x30) * scale } else { value = value * 10 + Double(c - 0x30) }
            default: return digits ? sign * value : nil
            }
        }
        return digits || scale > 0 ? sign * value : nil
    }

    private mutating func name() -> String {
        i += 1
        var out: [UInt8] = []
        while i < b.count, isRegular(b[i]) {
            if b[i] == 0x23, i + 2 < b.count, let h = Self.hexDigit(b[i + 1]), let l = Self.hexDigit(b[i + 2]) { out.append(h << 4 | l); i += 3 } else { out.append(b[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
    static func hexDigit(_ c: UInt8) -> UInt8? {
        switch c { case 0x30...0x39: c - 0x30; case 0x41...0x46: c - 0x37; case 0x61...0x66: c - 0x57; default: nil }
    }
    private mutating func hex() -> [UInt8] {
        i += 1
        var out: [UInt8] = [], high: UInt8?
        while i < b.count, b[i] != 0x3E {
            if let d = Self.hexDigit(b[i]) { if let h = high { out.append(h << 4 | d); high = nil } else { high = d } }
            i += 1
        }
        if i < b.count { i += 1 }
        if let h = high { out.append(h << 4) }
        return out
    }
    private mutating func literal() -> [UInt8] {
        i += 1
        var out: [UInt8] = [], depth = 1
        while i < b.count {
            let c = b[i]; i += 1
            switch c {
            case 0x28: depth += 1; out.append(c)
            case 0x29: depth -= 1; if depth == 0 { return out }; out.append(c)
            case 0x0D: out.append(10); if i < b.count, b[i] == 10 { i += 1 }
            case 0x5C:
                guard i < b.count else { return out }
                let e = b[i]; i += 1
                switch e {
                case 0x6E: out.append(10)
                case 0x72: out.append(13)
                case 0x74: out.append(9)
                case 0x62: out.append(8)
                case 0x66: out.append(12)
                case 0x0D: if i < b.count, b[i] == 10 { i += 1 }
                case 0x0A: break
                case 0x30...0x37:
                    var v = Int(e - 0x30), n = 1
                    while n < 3, i < b.count, (0x30...0x37).contains(b[i]) { v = v * 8 + Int(b[i] - 0x30); i += 1; n += 1 }
                    out.append(UInt8(v & 255))
                default: out.append(e)
                }
            default: out.append(c)
            }
        }
        return out
    }

    /// Reads "BI ... ID data EI". The end of the data is found by looking for EI followed by something sensible.
    private mutating func inlineImage(_ op: inout ExportOp) {
        var d: [String: ExportOperand] = [:]
        while true {
            skipSpace()
            guard i < b.count else { break }
            if b[i] == 0x2F {
                let key = name()
                if let v = operand(depth: 0) { d[key] = v }
            } else if b[i] == 0x49, i + 1 < b.count, b[i + 1] == 0x44 { i += 2; break } else { i += 1 }
        }
        op.name = "BI"
        op.operands = [.dictionary(d)]
        if i < b.count, isWhite(b[i]) { i += b[i] == 13 && i + 1 < b.count && b[i + 1] == 10 ? 2 : 1 }
        let from = i
        // Unfiltered data has a known length, which is safer than searching.
        func value(_ long: String, _ short: String) -> ExportOperand? { d[long] ?? d[short] }
        if value("Filter", "F") == nil, let w = value("Width", "W")?.number, let h = value("Height", "H")?.number {
            let mask: Bool = { if case .bool(true)? = value("ImageMask", "IM") { return true }; return false }()
            let bits = mask ? 1 : value("BitsPerComponent", "BPC")?.number ?? 8
            let space = value("ColorSpace", "CS")?.name ?? ""
            let parts: Double? = mask ? 1 : ["G": 1, "DeviceGray": 1, "RGB": 3, "DeviceRGB": 3, "CMYK": 4, "DeviceCMYK": 4][space]
            if let parts, w >= 1, h >= 1, bits >= 1, w * h * parts * bits < 1e9 {
                let length = Int((w * parts * bits / 8).rounded(.up)) * Int(h)
                if from + length < b.count {
                    var j = from + length
                    while j < b.count, isWhite(b[j]) { j += 1 }
                    if j + 1 < b.count, b[j] == 0x45, b[j + 1] == 0x49 { op.inlineData = from..<(from + length); i = j + 2; op.end = i; return }
                }
            }
        }
        var j = from
        while j + 1 < b.count {
            if b[j] == 0x45, b[j + 1] == 0x49, j == from || isWhite(b[j - 1]), j + 2 >= b.count || isWhite(b[j + 2]) {
                let after = b[min(j + 2, b.count)..<min(j + 12, b.count)]
                if after.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || ($0 >= 32 && $0 < 127) }) { break }
            }
            j += 1
        }
        let end = min(j, b.count)
        op.inlineData = from..<max(from, end > from && isWhite(b[end - 1]) ? end - 1 : end)
        i = min(b.count, j + 2)
        op.end = i
    }
}

/// Writes content bytes in PDF syntax.
enum ExportSyntax {
    static func hex(_ s: [UInt8]) -> String { "<" + s.map { String(format: "%02X", $0) }.joined() + ">" }
    static func name(_ s: String) -> String {
        "/" + s.utf8.map { c in
            (c > 32 && c < 127 && !"()<>[]{}/%#".utf8.contains(c)) ? String(UnicodeScalar(c)) : String(format: "#%02X", c)
        }.joined()
    }
}
