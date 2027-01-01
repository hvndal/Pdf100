import Foundation

public enum TextDecoding {
    /// Text of unknown origin: byte order mark, then UTF-8, then the code page that fits best. Never fails.
    public static func string(_ data: Data) -> String { unicode(data) ?? mended(data) ?? known(data, codePage: TextGuess.codePage(data).code) ?? CodePage.western.decode(data) }
    /// What to tell the person about text whose letters had to be guessed.
    public static func note(_ data: Data) -> String? {
        if unicode(data) != nil { return nil }
        if mended(data) != nil { return "Some letters in the file are damaged and can't be read." }
        return TextGuess.codePage(data).isSure ? nil : "The file doesn't say which alphabet it was saved in. If letters look wrong, save it as UTF-8 and try again."
    }

    private static func unicode(_ data: Data) -> String? {
        if data.hasPrefix([0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.hasPrefix([0xFF, 0xFE]) { return utf16(data.dropFirst(2), bigEndian: false) }
        if data.hasPrefix([0xFE, 0xFF]) { return utf16(data.dropFirst(2), bigEndian: true) }
        if data.count >= 4, data.count % 2 == 0 {
            // UTF-16 without a mark: Latin text leaves every other byte zero.
            let sample = data.prefix(400)
            var even = 0, odd = 0
            for (i, b) in sample.enumerated() where b == 0 { if i % 2 == 0 { even += 1 } else { odd += 1 } }
            if odd > sample.count / 3, even == 0 { return utf16(data, bigEndian: false) }
            if even > sample.count / 3, odd == 0 { return utf16(data, bigEndian: true) }
        }
        return String(data: data, encoding: .utf8)
    }
    /// UTF-8 with broken places. One broken letter doesn't turn all others into Western ones.
    private static func mended(_ data: Data) -> String? {
        let s = String(decoding: data, as: UTF8.self)
        var broken = 0, whole = 0
        for u in s.unicodeScalars { if u == "\u{FFFD}" { broken += 1 } else if u.value > 127 { whole += 1 } }
        return whole > broken ? s : nil
    }

    static func utf16(_ data: Data, bigEndian: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(data.count / 2)
        var i = data.startIndex
        while i + 1 < data.endIndex {
            let a = UInt16(data[i]), b = UInt16(data[i + 1])
            units.append(bigEndian ? a << 8 | b : b << 8 | a)
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Text in a named character set, as used by email and old documents.
    static func string(_ data: Data, charset: String) -> String {
        let name = charset.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")).lowercased()
        switch name {
        case "utf-8", "utf8": return claimed(data)
        case "", "us-ascii", "ascii", "unknown-8bit": return string(data)
        case "utf-16": return data.hasPrefix([0xFF, 0xFE]) || data.hasPrefix([0xFE, 0xFF]) ? string(data) : utf16(data, bigEndian: true)
        case "utf-16le": return utf16(data, bigEndian: false)
        case "utf-16be": return utf16(data, bigEndian: true)
        case "windows-1252", "cp1252", "iso-8859-1", "latin1", "iso_8859-1": return CodePage.western.decode(data)
        default: break
        }
        #if canImport(Darwin)
        let id = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if id != kCFStringEncodingInvalidId, let s = text(data, String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(id))) { return s }
        #endif
        let known: [String: Int] = [
            "windows-1250": 1250, "windows-1251": 1251, "windows-1253": 1253, "windows-1254": 1254, "iso-8859-2": 28592, "iso-8859-9": 1254, "iso-8859-5": 28595,
            "iso-8859-15": 28605, "koi8-r": 20866, "shift_jis": 932, "shift-jis": 932, "euc-jp": 20932, "iso-2022-jp": 50221, "gb2312": 936, "gbk": 936, "gb18030": 936, "big5": 950, "euc-kr": 949, "ks_c_5601-1987": 949,
        ]
        return known[name].map { string(data, codePage: $0) } ?? string(data)
    }

    /// Text in a Windows code page, as used by RTF and Outlook.
    static func string(_ data: Data, codePage: Int) -> String { known(data, codePage: codePage) ?? string(data) }
    /// Nil if the system doesn't know the code page.
    static func known(_ data: Data, codePage: Int) -> String? {
        switch codePage {
        case 0, 1252, 28591, 20127, 1: return CodePage.western.decode(data)
        case 65001: return claimed(data)
        case 1200: return utf16(data, bigEndian: false)
        case 437, 850: return CodePage.dos.decode(data)
        case 866: return CodePage.russianDOS.decode(data)
        case 10000: if let s = String(data: data, encoding: .macOSRoman) { return s }
        default: break
        }
        #if canImport(Darwin)
        let id = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
        if id != kCFStringEncodingInvalidId, let s = text(data, String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(id))) { return s }
        #endif
        // The numbers of Core Foundation, which also work where its functions are missing.
        let numbers = [874: 0x41D, 932: 0x420, 936: 0x421, 949: 0x422, 950: 0x423, 1250: 0x501, 1251: 0x502, 1253: 0x503, 1254: 0x504, 1255: 0x505, 1256: 0x506, 1257: 0x507, 28592: 0x202, 20866: 0xA02, 20932: 0x920, 51932: 0x920, 50220: 0x820, 50221: 0x820, 50222: 0x820]
        return numbers[codePage].flatMap { text(data, String.Encoding(rawValue: 0x8000_0000 | UInt($0))) }
    }

    /// Text that says it is UTF-8.
    private static func claimed(_ data: Data) -> String {
        guard let s = String(data: data, encoding: .utf8) ?? mended(data) else { return string(data) }
        return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }
    /// Decodes everything, or line by line and letter by letter where something is broken. Nil if the system doesn't know the encoding.
    private static func text(_ data: Data, _ encoding: String.Encoding) -> String? {
        if let s = String(data: data, encoding: encoding) { return s }
        guard String(data: Data([65]), encoding: encoding) != nil else { return nil }
        var out = ""
        for line in data.split(separator: 10, omittingEmptySubsequences: false) {
            if !out.isEmpty || line.startIndex > data.startIndex { out += "\n" }
            if let s = String(data: Data(line), encoding: encoding) { out += s; continue }
            let b = [UInt8](line)
            var i = 0
            while i < b.count {
                if let s = String(data: Data([b[i]]), encoding: encoding) { out += s; i += 1 } else if i + 1 < b.count, let s = String(data: Data(b[i...(i + 1)]), encoding: encoding) { out += s; i += 2 } else { out += "\u{FFFD}"; i += 1 }
            }
        }
        return out
    }
}

/// Single byte code pages where every byte has a meaning, so decoding can't fail.
struct CodePage {
    private let high: [Unicode.Scalar]
    private init(_ table: String) { high = Array(table.unicodeScalars) }
    func decode(_ data: Data) -> String {
        var s = String.UnicodeScalarView()
        for b in data { s.append(b < 128 ? Unicode.Scalar(b) : high[Int(b) - 128]) }
        return String(s)
    }
    static let western = CodePage("€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8D}Ž\u{8F}\u{90}‘’“”•–—˜™š›œ\u{9D}žŸ" + (0xA0...0xFF).map { String(Unicode.Scalar(UInt8($0))) }.joined())
    static let dos = CodePage("ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{A0}")
    static let russianDOS = CodePage("АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмноп░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀рстуфхцчшщъыьэюяЁёЄєЇїЎў°∙·√№¤■\u{A0}")
}
