import Foundation

/// Names inside a PDF are bytes, not text. Chinese and older European writers use bytes that aren't valid UTF-8,
/// and a name that changed on the way in would no longer find its font or picture.
public enum PDFName {
    /// Stands for the bytes 0x80 to 0xFF of such a name. Part of the area Unicode leaves to private use.
    private static let base: UInt32 = 0xF700

    /// The name as text, without losing anything. `bytes` are free of # escapes.
    public static func text<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        if bytes.allSatisfy({ $0 < 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        if let s = String(validating: bytes), !hasRawBytes(s) { return s }
        var out = String.UnicodeScalarView()
        for b in bytes { if let u = Unicode.Scalar(b < 0x80 ? UInt32(b) : base + UInt32(b)) { out.append(u) } }
        return String(out)
    }
    /// The bytes a name from `text` stands for.
    public static func bytes(_ name: String) -> [UInt8] {
        guard hasRawBytes(name) else { return Array(name.utf8) }
        return name.unicodeScalars.flatMap { isRaw($0) ? [UInt8($0.value - base)] : Array(String($0).utf8) }
    }
    /// A name as written in a file or page content, where #20 stands for a space.
    public static func unescaped<C: Collection>(_ written: C) -> String where C.Element == UInt8 {
        let b = Array(written)
        guard b.contains(35) else { return text(b) }
        func digit(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: c - 48; case 65...70: c - 55; case 97...102: c - 87; default: nil }
        }
        var out: [UInt8] = [], i = 0
        while i < b.count {
            if b[i] == 35, i + 2 < b.count, let h = digit(b[i + 1]), let l = digit(b[i + 2]) { out.append(h << 4 | l); i += 3 } else { out.append(b[i]); i += 1 }
        }
        return text(out)
    }
    /// For people: bytes without a known meaning are read as Western European letters, the most common case.
    public static func readable(_ name: String) -> String {
        guard hasRawBytes(name) else { return name }
        return String(data: Data(bytes(name)), encoding: .windowsCP1252) ?? String(String.UnicodeScalarView(name.unicodeScalars.filter { !isRaw($0) }))
    }

    private static func isRaw(_ u: Unicode.Scalar) -> Bool { u.value >= base + 0x80 && u.value <= base + 0xFF }
    private static func hasRawBytes(_ s: String) -> Bool { !s.utf8.allSatisfy { $0 < 0x80 } && s.unicodeScalars.contains(where: isRaw) }

    /// Hands a name to the engine.
    static func withBytes<R>(_ name: String, _ body: (UnsafePointer<CChar>) -> R) -> R {
        guard hasRawBytes(name) else { return name.withCString(body) }
        return (bytes(name).map { CChar(bitPattern: $0) } + [0]).withUnsafeBufferPointer { body($0.baseAddress!) }
    }
    static func text(_ c: UnsafePointer<CChar>) -> String {
        text(UnsafeRawBufferPointer(start: c, count: strlen(c)))
    }
}

private extension String {
    init?<C: Collection>(validating bytes: C) where C.Element == UInt8 {
        // `String(validating:as:)` needs iOS 18.
        guard let s = String(bytes: bytes, encoding: .utf8) else { return nil }
        self = s
    }
}
