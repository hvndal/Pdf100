import Foundation

/// A small XML reader. It never looks at DTDs or outside entities, so a file can't make it fetch or expand anything,
/// and it behaves the same on every platform.
struct XMLScanner {
    enum Event { case open(empty: Bool), close, text, end }
    private let bytes: [UInt8]
    private var at = 0
    /// Name of the current open or close tag, split at the colon.
    private(set) var prefix = ""
    private(set) var name = ""
    private(set) var attributes: [(name: String, value: String)] = []
    private(set) var text = ""

    init(_ data: Data) {
        var data = data
        if data.hasPrefix([0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        if data.hasPrefix([0xFF, 0xFE]) || data.hasPrefix([0xFE, 0xFF]) || data.prefix(4).contains(0) {
            bytes = Array(TextDecoding.string(data).utf8)
            return
        }
        let head = String(decoding: data.prefix(200), as: UTF8.self)
        if head.hasPrefix("<?xml"), let declaration = head.range(of: "?>").map({ head[..<$0.lowerBound] }), let e = declaration.range(of: "encoding=") {
            let quote = declaration[e.upperBound...].first ?? "\""
            let value = declaration[e.upperBound...].dropFirst().prefix { $0 != quote }.lowercased()
            if value != "utf-8", value != "utf8", !value.hasPrefix("utf-16") {
                bytes = Array(TextDecoding.string(data, charset: value).utf8)
                return
            }
        }
        bytes = Array(data)
    }

    subscript(_ attribute: String) -> String? { attributes.first { $0.name == attribute }?.value }

    mutating func next() throws -> Event {
        while at < bytes.count {
            if bytes[at] != UInt8(ascii: "<") {
                let start = at
                while at < bytes.count, bytes[at] != UInt8(ascii: "<") { at += 1 }
                text = XMLScanner.unescape(bytes[start..<at])
                return .text
            }
            guard at + 1 < bytes.count else { throw FormatError.truncated }
            switch bytes[at + 1] {
            case UInt8(ascii: "?"): try skip(past: "?>")
            case UInt8(ascii: "!"):
                if starts(with: "<!--") { try skip(past: "-->") } else if starts(with: "<![CDATA[") {
                    let start = at + 9
                    try skip(past: "]]>")
                    text = String(decoding: bytes[start..<max(start, at - 3)], as: UTF8.self)
                    return .text
                } else { try skipDoctype() }
            case UInt8(ascii: "/"):
                at += 2
                readName()
                while at < bytes.count, bytes[at] != UInt8(ascii: ">") { at += 1 }
                guard at < bytes.count else { throw FormatError.truncated }
                at += 1
                return .close
            default:
                at += 1
                readName()
                return .open(empty: try readAttributes())
            }
        }
        return .end
    }

    private func starts(with s: StaticString) -> Bool {
        let n = s.utf8CodeUnitCount
        guard at + n <= bytes.count else { return false }
        for i in 0..<n where bytes[at + i] != s.utf8Start[i] { return false }
        return true
    }
    private mutating func skip(past s: StaticString) throws {
        at += 2
        while at < bytes.count { if starts(with: s) { at += s.utf8CodeUnitCount; return }; at += 1 }
        throw FormatError.truncated
    }
    private mutating func skipDoctype() throws {
        var depth = 0
        while at < bytes.count {
            let b = bytes[at]
            at += 1
            if b == UInt8(ascii: "[") { depth += 1 } else if b == UInt8(ascii: "]") { depth -= 1 } else if b == UInt8(ascii: ">"), depth <= 0 { return }
        }
        throw FormatError.truncated
    }
    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 10 || b == 13 || b == 9 }
    private mutating func readName() {
        let start = at
        var colon = -1
        while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") {
            if bytes[at] == UInt8(ascii: ":"), colon < 0 { colon = at }
            at += 1
        }
        prefix = colon < 0 ? "" : String(decoding: bytes[start..<colon], as: UTF8.self)
        name = String(decoding: bytes[(colon < 0 ? start : colon + 1)..<at], as: UTF8.self)
    }
    /// Returns true for a tag that closes itself.
    private mutating func readAttributes() throws -> Bool {
        attributes.removeAll(keepingCapacity: true)
        while true {
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { throw FormatError.truncated }
            if bytes[at] == UInt8(ascii: ">") { at += 1; return false }
            if bytes[at] == UInt8(ascii: "/") {
                at += 1
                if at < bytes.count, bytes[at] == UInt8(ascii: ">") { at += 1; return true }
                continue
            }
            let start = at
            while at < bytes.count, bytes[at] != UInt8(ascii: "="), bytes[at] != UInt8(ascii: ">"), !Self.isSpace(bytes[at]) { at += 1 }
            let key = String(decoding: bytes[start..<at], as: UTF8.self)
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { throw FormatError.truncated }
            guard bytes[at] == UInt8(ascii: "=") else { continue }
            at += 1
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { throw FormatError.truncated }
            let quote = bytes[at]
            guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else { continue }
            at += 1
            let from = at
            while at < bytes.count, bytes[at] != quote { at += 1 }
            guard at < bytes.count else { throw FormatError.truncated }
            attributes.append((key, Self.unescape(bytes[from..<at])))
            at += 1
        }
    }

    static func unescape(_ s: ArraySlice<UInt8>) -> String {
        guard s.contains(UInt8(ascii: "&")) else { return String(decoding: s, as: UTF8.self) }
        var out: [UInt8] = []
        out.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            guard s[i] == UInt8(ascii: "&"), let end = s[i..<min(i + 12, s.endIndex)].firstIndex(of: UInt8(ascii: ";")) else { out.append(s[i]); i += 1; continue }
            let name = String(decoding: s[(i + 1)..<end], as: UTF8.self)
            if let c = Entities.character(name) { out.append(contentsOf: Array(c.utf8)) } else { out.append(contentsOf: s[i...end]) }
            i = end + 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}

final class XNode {
    let prefix: String
    /// Without the prefix. Empty for text.
    let name: String
    let attributes: [(name: String, value: String)]
    fileprivate(set) var children: [XNode] = []
    let text: String

    init(prefix: String, name: String, attributes: [(name: String, value: String)]) { self.prefix = prefix; self.name = name; self.attributes = attributes; text = "" }
    init(_ name: String, _ children: [XNode] = [], _ attributes: [(name: String, value: String)] = []) { prefix = ""; self.name = name; self.attributes = attributes; text = ""; self.children = children }
    init(text: String) { prefix = ""; name = ""; attributes = []; self.text = text }

    static func parse(_ data: Data) throws -> XNode {
        guard data.count <= 96 << 20 else { throw FormatError(.tooLarge, "This document is too large to convert on this iPhone.") }
        var scanner = XMLScanner(data)
        var stack: [XNode] = []
        var root: XNode?
        while true {
            switch try scanner.next() {
            case .open(let empty):
                let node = XNode(prefix: scanner.prefix, name: scanner.name, attributes: scanner.attributes)
                if let parent = stack.last { parent.children.append(node) } else if root == nil { root = node } else { continue }
                if !empty {
                    guard stack.count < 400 else { throw FormatError(.damaged, "The file is nested too deeply to read.") }
                    stack.append(node)
                }
            case .close:
                guard let i = stack.lastIndex(where: { $0.name == scanner.name && $0.prefix == scanner.prefix }) else { continue }
                stack.removeSubrange(i...)
            case .text: stack.last?.children.append(XNode(text: scanner.text))
            case .end:
                guard let root, stack.isEmpty else { throw FormatError.truncated }
                return root
            }
        }
    }

    /// Matches the full name first, then the name without its prefix.
    subscript(_ key: String) -> String? {
        for a in attributes where a.name == key { return a.value }
        let local = key.split(separator: ":").last.map(String.init) ?? key
        let needsPrefix = key.contains(":")
        for a in attributes {
            guard let colon = a.name.firstIndex(of: ":") else { if !needsPrefix { continue }; continue }
            if a.name[a.name.index(after: colon)...] == local { return a.value }
        }
        return nil
    }
    /// Nothing in a document is this large. Without a limit, sizes from a damaged file overflow later on.
    func double(_ key: String) -> Double? { self[key].flatMap { Double($0) }.flatMap { abs($0) < 1e15 ? $0 : nil } }
    func int(_ key: String) -> Int? {
        guard let s = self[key] else { return nil }
        if let i = Int(s) { return abs(i) < 1 << 40 ? i : nil }
        return Double(s).flatMap { $0.isFinite && abs($0) < 1e12 ? Int($0) : nil }
    }
    func first(_ name: String) -> XNode? { children.first { $0.name == name } }
    func at(_ path: String...) -> XNode? {
        var n = self
        for p in path { guard let c = n.first(p) else { return nil }; n = c }
        return n
    }
    func all(_ name: String) -> [XNode] { children.filter { $0.name == name } }
    var elements: [XNode] { children.filter { !$0.name.isEmpty } }
    func find(_ name: String) -> XNode? {
        for c in children { if c.name == name { return c }; if let f = c.find(name) { return f } }
        return nil
    }
    func findAll(_ name: String) -> [XNode] {
        var out: [XNode] = []
        func walk(_ n: XNode) { for c in n.children { if c.name == name { out.append(c) }; walk(c) } }
        walk(self)
        return out
    }
    var string: String { name.isEmpty ? text : children.map(\.string).joined() }
    /// An OOXML on/off element: present means on unless its value says otherwise.
    var isOn: Bool { !["0", "false", "off", "none"].contains(self["val"] ?? "1") }
}

enum Entities {
    /// The words of a piece of HTML.
    static func plain(_ html: String) -> String {
        var out = "", inTag = false
        for u in html.unicodeScalars { if u == "<" { inTag = true } else if u == ">" { inTag = false } else if !inTag { out.unicodeScalars.append(u) } }
        return decode(out)
    }
    /// Replaces every entity by its character.
    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = s[...]
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]
            let after = rest.index(after: a)
            if let e = rest[after...].prefix(34).firstIndex(of: ";"), let c = character(String(rest[after..<e])) { out += c; rest = rest[rest.index(after: e)...] } else { out += "&"; rest = rest[after...] }
        }
        return out + rest
    }
    static func character(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let value else { return nil }
            // Old pages use 128 to 159 to mean Windows-1252.
            if (0x80..<0xA0).contains(value) { return CodePage.western.decode(Data([UInt8(value)])) }
            return value == 0 ? "\u{FFFD}" : Unicode.Scalar(value).map { String(Character($0)) } ?? "\u{FFFD}"
        }
        return named[name]
    }
    static let named: [String: String] = {
        var t = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
                 "sbquo": "‚", "bdquo": "„", "bull": "•", "trade": "™", "euro": "€", "dagger": "†", "Dagger": "‡", "permil": "‰", "lsaquo": "‹", "rsaquo": "›", "oelig": "œ", "OElig": "Œ",
                 "scaron": "š", "Scaron": "Š", "Yuml": "Ÿ", "fnof": "ƒ", "circ": "ˆ", "tilde": "˜", "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}", "zwj": "\u{200D}",
                 "lrm": "\u{200E}", "rlm": "\u{200F}", "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "harr": "↔", "lArr": "⇐", "rArr": "⇒", "hArr": "⇔", "infin": "∞", "ne": "≠", "le": "≤", "ge": "≥",
                 "minus": "−", "radic": "√", "sum": "∑", "prod": "∏", "int": "∫", "part": "∂", "asymp": "≈", "equiv": "≡", "loz": "◊", "spades": "♠", "clubs": "♣", "hearts": "♥", "diams": "♦",
                 "prime": "′", "Prime": "″", "forall": "∀", "exist": "∃", "empty": "∅", "isin": "∈", "cap": "∩", "cup": "∪", "sub": "⊂", "sup": "⊃", "there4": "∴", "check": "✓", "star": "☆", "phone": "☎"]
        let latin = "iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml"
        for (i, n) in latin.split(separator: " ").enumerated() { t[String(n)] = Unicode.Scalar(UInt32(0xA1 + i)).map { String(Character($0)) } }
        let greek = "Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi Omicron Pi Rho - Sigma Tau Upsilon Phi Chi Psi Omega"
        for (i, n) in greek.split(separator: " ").enumerated() where n != "-" {
            t[String(n)] = Unicode.Scalar(UInt32(0x391 + i)).map { String(Character($0)) }
            t[n.lowercased()] = Unicode.Scalar(UInt32(0x3B1 + i)).map { String(Character($0)) }
        }
        t["sigmaf"] = "ς"
        return t
    }()
}
