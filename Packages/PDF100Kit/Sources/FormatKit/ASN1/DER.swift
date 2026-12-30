import Foundation

/// Writes ASN.1 values in DER, the encoding certificates and signatures use.
public enum DER {
    public static func value(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        let n = content.count
        if n < 128 { out.append(UInt8(n)) } else {
            var size: [UInt8] = [], v = n
            while v > 0 { size.insert(UInt8(v & 255), at: 0); v >>= 8 }
            out.append(128 | UInt8(size.count)); out.append(contentsOf: size)
        }
        out.append(content)
        return out
    }
    public static func sequence(_ items: [Data]) -> Data { value(0x30, items.reduce(Data(), +)) }
    /// A SET OF, whose members DER sorts by their bytes.
    public static func set(_ items: [Data]) -> Data { value(0x31, items.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)) }
    public static func integer(_ v: Int) -> Data {
        var bytes: [UInt8] = [], n = v
        repeat { bytes.insert(UInt8(truncatingIfNeeded: n), at: 0); n >>= 8 } while n != 0 && n != -1
        if v >= 0, bytes[0] & 128 != 0 { bytes.insert(0, at: 0) } else if v < 0, bytes[0] & 128 == 0 { bytes.insert(255, at: 0) }
        return value(2, Data(bytes))
    }
    /// A positive integer from its big endian bytes.
    public static func integer(unsigned bytes: Data) -> Data {
        var b = Array(bytes.drop { $0 == 0 })
        if b.isEmpty { b = [0] }
        if b[0] & 128 != 0 { b.insert(0, at: 0) }
        return value(2, Data(b))
    }
    public static func oid(_ s: String) -> Data {
        let p = s.split(separator: ".").compactMap { UInt64($0) }
        guard p.count >= 2 else { return value(6, Data()) }
        var out: [UInt8] = []
        for v in [p[0] * 40 + p[1]] + p.dropFirst(2) {
            var part = [UInt8(v & 127)], n = v >> 7
            while n > 0 { part.insert(UInt8(n & 127) | 128, at: 0); n >>= 7 }
            out += part
        }
        return value(6, Data(out))
    }
    public static let null = Data([5, 0])
    public static func octets(_ d: Data) -> Data { value(4, d) }
    public static func bits(_ d: Data) -> Data { value(3, Data([0]) + d) }
    public static func utf8(_ s: String) -> Data { value(12, Data(s.utf8)) }
    public static func boolean(_ v: Bool) -> Data { value(1, Data([v ? 255 : 0])) }
    /// A context specific tag around finished values.
    public static func context(_ n: UInt8, _ content: Data) -> Data { value(0xA0 | n, content) }
    /// UTCTime until 2049 and GeneralizedTime after, as certificates require.
    public static func time(_ d: Date) -> Data {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? c.timeZone
        let p = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let year = p.year ?? 1970, rest = [p.month, p.day, p.hour, p.minute, p.second].map { two($0 ?? 0) }.joined() + "Z"
        return (1950..<2050).contains(year) ? value(23, Data((two(year % 100) + rest).utf8)) : value(24, Data((String(year) + rest).utf8))
    }
    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }
}

/// One ASN.1 value read from DER, or from the looser BER that older programs write.
public struct DERNode: Sendable {
    public let tag: UInt8
    public let content: Data
    /// The value with its tag and length, exactly as stored.
    public let raw: Data
    public let children: [DERNode]
    public var isConstructed: Bool { tag & 0x20 != 0 }

    public init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard let (node, _) = DERNode.read(bytes, 0, bytes.count, 0) else { return nil }
        self = node
    }
    private init(tag: UInt8, content: Data, raw: Data, children: [DERNode]) { self.tag = tag; self.content = content; self.raw = raw; self.children = children }

    private static func read(_ b: [UInt8], _ start: Int, _ end: Int, _ depth: Int) -> (DERNode, Int)? {
        guard depth < 40, start + 2 <= end else { return nil }
        let tag = b[start]
        guard tag & 31 != 31 else { return nil }
        var at = start + 2, length = Int(b[start + 1])
        if length == 128 {
            // Unknown length: values follow until two zero bytes.
            guard tag & 0x20 != 0 else { return nil }
            var kids: [DERNode] = [], p = at
            while p + 2 <= end, !(b[p] == 0 && b[p + 1] == 0) { guard let (k, next) = read(b, p, end, depth + 1) else { return nil }; kids.append(k); p = next }
            guard p + 2 <= end else { return nil }
            return (DERNode(tag: tag, content: Data(b[at..<p]), raw: Data(b[start..<(p + 2)]), children: kids), p + 2)
        }
        if length > 128 {
            let n = length - 128
            guard n <= 5, at + n <= end else { return nil }
            length = b[at..<(at + n)].reduce(0) { $0 << 8 | Int($1) }
            at += n
        }
        guard length <= end - at else { return nil }
        var kids: [DERNode] = []
        if tag & 0x20 != 0 {
            var p = at
            while p < at + length { guard let (k, next) = read(b, p, at + length, depth + 1) else { return nil }; kids.append(k); p = next }
        }
        return (DERNode(tag: tag, content: Data(b[at..<(at + length)]), raw: Data(b[start..<(at + length)]), children: kids), at + length)
    }

    public subscript(_ i: Int) -> DERNode? { i >= 0 && i < children.count ? children[i] : nil }
    public var oid: String? {
        guard tag == 6, !content.isEmpty else { return nil }
        var parts: [UInt64] = [], v: UInt64 = 0
        for b in content { v = v << 7 | UInt64(b & 127); if b & 128 == 0 { parts.append(v); v = 0 } }
        guard let first = parts.first else { return nil }
        let head = min(first / 40, 2)
        return ([head, first - head * 40] + parts.dropFirst()).map(String.init).joined(separator: ".")
    }
    /// The bytes of an octet string, joined if it was written in pieces.
    public var octets: Data? {
        if tag == 4 || tag == 0x80 { return content }
        if tag == 0x24 || tag == 0xA0 { let parts = children.map(\.octets); return parts.contains { $0 == nil } ? nil : parts.compactMap { $0 }.reduce(Data(), +) }
        return nil
    }
    public var bits: Data? { tag == 3 && !content.isEmpty ? content.dropFirst().withUnsafeBytes { Data($0) } : nil }
    public var integer: Int? {
        guard tag == 2, !content.isEmpty, content.count <= 8 else { return nil }
        var v = content.first! & 128 != 0 ? -1 : 0
        for b in content { v = v << 8 | Int(b) }
        return v
    }
    public var string: String? {
        switch tag {
        case 12, 19, 22, 18, 26: return String(decoding: content, as: UTF8.self)
        case 20: return String(content.map { Character(Unicode.Scalar($0)) })
        case 30: let b = [UInt8](content); return String(decoding: stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]) }, as: UTF16.self)
        default: return nil
        }
    }
    public var date: Date? {
        guard tag == 23 || tag == 24 else { return nil }
        let s = String(decoding: content, as: UTF8.self), digits = s.prefix { $0.isNumber }
        var full = String(digits)
        if tag == 23 { guard let y = Int(full.prefix(2)) else { return nil }; full = (y < 50 ? "20" : "19") + full }
        guard full.count >= 12 else { return nil }
        full += "00".prefix(max(0, 14 - full.count))
        func n(_ a: Int, _ c: Int) -> Int { Int(full.dropFirst(a).prefix(c)) ?? 0 }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c.date(from: DateComponents(year: n(0, 4), month: n(4, 2), day: n(6, 2), hour: n(8, 2), minute: n(10, 2), second: n(12, 2)))
    }
}
