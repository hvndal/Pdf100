import Foundation

/// One part of a mail as it travels: header lines and a body that can hold more parts.
struct MailPart {
    var headers: [(name: String, value: String)] = []
    var type = "text/plain", parameters: [String: String] = [:]
    var disposition = "", fileName = "", contentID = ""
    var body = Data(), parts: [MailPart] = []

    subscript(_ name: String) -> String { headers.first { $0.name == name }?.value ?? "" }
    var charset: String { parameters["charset"] ?? "" }
    var text: String { TextDecoding.string(body, charset: charset) }

    private init() {}
    /// Reads a mail. `left` counts how many parts may still follow, over all levels.
    init(_ data: Data, isDigest: Bool = false, depth: Int = 0, left: inout Int) {
        let b = [UInt8](data)
        var at = 0, lines: [[UInt8]] = []
        // Mail boxes put a line with "From " and no colon before each mail.
        if depth == 0, b.starts(with: Array("From ".utf8)) || b.starts(with: Array(">From ".utf8)) { at = (b.firstIndex(of: 10) ?? b.count - 1) + 1 }
        while at < b.count, lines.count < 5000 {
            var end = at
            while end < b.count, b[end] != 10, b[end] != 13 { end += 1 }
            var next = min(end + 1, b.count)
            if end + 1 < b.count, b[end] == 13, b[end + 1] == 10 { next = end + 2 }
            if end == at { at = next; break }
            let line = b[at..<end]
            if line.first == 32 || line.first == 9 { if !lines.isEmpty { lines[lines.count - 1].append(contentsOf: line) } } else if line.contains(58) { lines.append(Array(line)) } else if lines.isEmpty { break } else {
                // Not a header line, so the body starts here even without an empty line.
                break
            }
            at = next
        }
        for l in lines {
            guard let colon = l.firstIndex(of: 58) else { continue }
            let value = TextDecoding.string(Data(l[(colon + 1)...])).trimmingCharacters(in: .whitespaces)
            headers.append((String(decoding: l[..<colon], as: UTF8.self).trimmingCharacters(in: .whitespaces).lowercased(), value))
        }
        let content = MailText.parameters(self["content-type"])
        type = content.value.contains("/") ? content.value.lowercased() : isDigest ? "message/rfc822" : "text/plain"
        parameters = content.parameters
        let place = MailText.parameters(self["content-disposition"])
        disposition = place.value.lowercased()
        fileName = MailText.words(place.parameters["filename"] ?? content.parameters["name"] ?? "")
        contentID = self["content-id"].trimmingCharacters(in: CharacterSet(charactersIn: " <>\t"))
        let raw = b[min(at, b.count)...]
        if type.hasPrefix("multipart/"), let mark = parameters["boundary"], !mark.isEmpty, depth < 24 {
            for piece in MailPart.split(raw, mark) where left > 0 {
                left -= 1
                parts.append(MailPart(Data(piece), isDigest: type == "multipart/digest", depth: depth + 1, left: &left))
            }
            if !parts.isEmpty { return }
            type = "text/plain"
        }
        switch self["content-transfer-encoding"].lowercased().trimmingCharacters(in: .whitespaces) {
        case "base64": body = MailText.base64(raw)
        case "quoted-printable": body = MailText.quoted(raw, isWord: false)
        case "x-uuencode", "uuencode", "x-uue": body = MailText.uudecode(raw)?.data ?? Data(raw)
        default: body = Data(raw)
        }
    }
    init(type: String, body: Data, charset: String = "utf-8") { self.type = type; self.body = body; parameters = ["charset": charset] }

    private static func split(_ b: ArraySlice<UInt8>, _ boundary: String) -> [ArraySlice<UInt8>] {
        let mark = Array(("--" + boundary).utf8)
        var out: [ArraySlice<UInt8>] = [], start: Int?, line = b.startIndex
        while line < b.endIndex {
            let end = b[line...].firstIndex(of: 10) ?? b.endIndex
            if b[line..<end].starts(with: mark) {
                let rest = b[(line + mark.count)..<end].filter { $0 != 13 && $0 != 32 && $0 != 9 }
                if rest.isEmpty || rest.starts(with: [45, 45]) {
                    if let s = start {
                        // The line break before the mark belongs to the mark.
                        var stop = line
                        if stop > s, b[stop - 1] == 10 { stop -= 1 }
                        if stop > s, b[stop - 1] == 13 { stop -= 1 }
                        out.append(b[s..<max(s, stop)])
                    }
                    start = rest.isEmpty ? min(end + 1, b.endIndex) : nil
                    if !rest.isEmpty { return out }
                }
            }
            line = end + 1
        }
        if let s = start, s < b.endIndex { out.append(b[s...]) }
        return out
    }
}

/// The encodings that mails use.
enum MailText {
    static func base64(_ b: ArraySlice<UInt8>) -> Data {
        var out = Data(), value = 0, bits = 0
        out.reserveCapacity(b.count * 3 / 4)
        for c in b {
            let v: Int
            switch c {
            case 65...90: v = Int(c) - 65
            case 97...122: v = Int(c) - 71
            case 48...57: v = Int(c) + 4
            case 43, 45: v = 62
            case 47, 95: v = 63
            case 61: bits = 0; value = 0; continue
            default: continue
            }
            value = (value << 6 | v) & 0xFFFFFF; bits += 6
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: value >> bits)) }
        }
        return out
    }
    static func quoted(_ b: ArraySlice<UInt8>, isWord: Bool) -> Data {
        func hex(_ c: UInt8) -> UInt8? { switch c { case 48...57: return c - 48; case 65...70: return c - 55; case 97...102: return c - 87; default: return nil } }
        var out = Data(), i = b.startIndex
        out.reserveCapacity(b.count)
        while i < b.endIndex {
            if b[i] == 61 {
                if i + 2 < b.endIndex, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
                // An equals sign at the end of a line joins it with the next.
                var k = i + 1
                while k < b.endIndex, b[k] == 32 || b[k] == 9 || b[k] == 13 { k += 1 }
                if !isWord, k == b.endIndex || b[k] == 10 { i = min(k + 1, b.endIndex); continue }
            }
            out.append(isWord && b[i] == 95 ? 32 : b[i]); i += 1
        }
        return out
    }
    /// Files inside the text of very old mails, between "begin 644 name" and "end".
    static func uudecode(_ b: ArraySlice<UInt8>) -> (name: String, data: Data)? {
        var name: String?, out = Data()
        for l in b.split(separator: 10) {
            let l = l.last == 13 ? l.dropLast() : l
            if name == nil {
                let words = String(decoding: l, as: UTF8.self).split(separator: " ", maxSplits: 2)
                if words.count == 3, words[0] == "begin", words[1].count >= 3, words[1].allSatisfy({ ("0"..."7").contains($0) }) { name = String(words[2]) }
                continue
            }
            if l.elementsEqual(Array("end".utf8)) { break }
            guard let first = l.first, first >= 32, first < 97 else { continue }
            let count = Int(first - 32) & 63, codes = l.dropFirst().map { Int($0 &- 32) & 63 }
            var line: [UInt8] = [], i = 0
            while i < codes.count, line.count < count {
                func c(_ k: Int) -> Int { i + k < codes.count ? codes[i + k] : 0 }
                let v = c(0) << 18 | c(1) << 12 | c(2) << 6 | c(3)
                line += [UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]; i += 4
            }
            out.append(contentsOf: line.prefix(count))
        }
        return name.map { ($0, out) }
    }

    /// `=?utf-8?B?...?=` holds letters that a plain header can't.
    static func words(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        var out = "", rest = s[...], pending = Data(), set = "", afterWord = false
        func flush() { if !pending.isEmpty { out += TextDecoding.string(pending, charset: set); pending = Data() } }
        while let start = rest.range(of: "=?") {
            let before = rest[..<start.lowerBound], after = rest[start.upperBound...], parts = after.split(separator: "?", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, parts[1].count == 1, parts[3].hasPrefix("=") || parts[3].hasPrefix(" =") else { flush(); afterWord = false; out += rest[..<start.upperBound]; rest = after; continue }
            // Space between two words only separates them.
            if !(afterWord && before.allSatisfy(\.isWhitespace)) { flush(); out += before }
            let charset = String(parts[0].prefix { $0 != "*" }), raw = Array(parts[2].utf8)[...]
            // A letter can be cut in half between two words, so they are read together.
            if charset.lowercased() != set.lowercased() { flush(); set = charset }
            pending.append(parts[1].lowercased() == "b" ? base64(raw) : quoted(raw, isWord: true))
            rest = parts[3].drop { $0 == " " }.dropFirst(); afterWord = true
        }
        flush()
        return out + rest
    }

    /// `value; name="text"`, with long and foreign values split over several names.
    static func parameters(_ s: String) -> (value: String, parameters: [String: String]) {
        var parts: [String] = [], now = "", quoted = false, escaped = false
        for c in s {
            if escaped { now.append(c); escaped = false } else if c == "\\", quoted { escaped = true } else if c == "\"" { quoted.toggle() } else if c == ";", !quoted { parts.append(now); now = "" } else { now.append(c) }
        }
        parts.append(now)
        var plain: [String: String] = [:], pieces: [String: [(Int, Bool, String)]] = [:]
        for p in parts.dropFirst() {
            guard let e = p.firstIndex(of: "=") else { continue }
            let key = p[..<e].trimmingCharacters(in: .whitespaces).lowercased(), value = p[p.index(after: e)...].trimmingCharacters(in: .whitespaces)
            guard let star = key.firstIndex(of: "*") else { if plain[key] == nil { plain[key] = value }; continue }
            let number = key[key.index(after: star)...]
            pieces[String(key[..<star]), default: []].append((Int(number.prefix { $0.isNumber }) ?? 0, key.hasSuffix("*"), value))
        }
        for (key, list) in pieces {
            var charset = "utf-8", data = Data()
            for (n, piece) in list.sorted(by: { $0.0 < $1.0 }).enumerated() {
                var v = piece.2
                if n == 0, piece.1 {
                    let x = v.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                    if x.count == 3 { charset = String(x[0]); v = String(x[2]) }
                }
                data.append(piece.1 ? percent(v) : Data(v.utf8))
            }
            plain[key] = TextDecoding.string(data, charset: charset)
        }
        return (parts[0].trimmingCharacters(in: .whitespaces), plain)
    }
    private static func percent(_ s: String) -> Data { quoted(Array(s.replacingOccurrences(of: "%", with: "=").utf8)[...], isWord: false) }

    /// "Tue, 3 Mar 2026 09:05:00 +0100 (CET)"
    static func date(_ s: String) -> Date? {
        var text = "", depth = 0
        for c in s { if c == "(" { depth += 1 } else if c == ")" { depth -= 1 } else if depth <= 0 { text.append(c) } }
        var w = text.replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
        if let f = w.first, f.first?.isLetter == true { w.removeFirst() }
        // Some old programs write "Mar 3" and put the year last.
        guard w.count >= 4 else { return nil }
        if w[0].first?.isLetter == true { w.swapAt(0, 1) }
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let day = Int(w[0]), let month = months.firstIndex(of: String(w[1].lowercased().prefix(3))) else { return nil }
        let clockAt = w[2].contains(":") ? 2 : 3, yearAt = clockAt == 2 ? w.count - 1 : 2
        guard var year = Int(w[yearAt]) else { return nil }
        if year < 50 { year += 2000 } else if year < 1000 { year += 1900 }
        let clock = w[clockAt].split(separator: ":").map { Int($0) ?? 0 }
        guard (1...31).contains(day), (1900...9999).contains(year), clock.count >= 2, (0...23).contains(clock[0]), (0...59).contains(clock[1]) else { return nil }
        var zone = 0
        if let z = w.dropFirst(clockAt + 1).first(where: { Int($0) != year || $0.hasPrefix("+") }) {
            if let v = Int(z), z.hasPrefix("+") || z.hasPrefix("-"), abs(v) <= 1500 { zone = (abs(v) / 100 * 60 + abs(v) % 100) * 60 * (v < 0 ? -1 : 1) } else { zone = (["EST": -5, "EDT": -4, "CST": -6, "CDT": -5, "MST": -7, "MDT": -6, "PST": -8, "PDT": -7][z.uppercased()] ?? 0) * 3600 }
        }
        var c = DateComponents()
        c.year = year; c.month = month + 1; c.day = day; c.hour = clock[0]; c.minute = clock[1]; c.second = min(clock.count > 2 ? clock[2] : 0, 59)
        c.timeZone = TimeZone(secondsFromGMT: zone)
        return Calendar(identifier: .gregorian).date(from: c)
    }
}
