import Foundation

/// Mails saved by Outlook as .msg: a compound file with one stream for each property.
enum OutlookMail {
    static func read(_ data: Data, name: String) throws -> EmailMessage {
        let file: CompoundFile
        do { file = try CompoundFile(data) } catch { throw FormatError.damaged(name) }
        guard file.root.child("__properties_version1.0") != nil else {
            throw file.stream("EncryptedPackage") != nil ? FormatError.locked(name) : FormatError(.unsupported, "\(name.isEmpty ? "The file" : name) isn't an Outlook mail.")
        }
        return try message(file, file.root, name: name, depth: 0)
    }

    /// The properties of one mail, person or attachment.
    private struct Properties {
        let file: CompoundFile, storage: CompoundFile.Entry
        var page = 1252, fixed: [Int: Data] = [:]
        init(_ file: CompoundFile, _ storage: CompoundFile.Entry, header: Int, page: Int?) {
            self.file = file; self.storage = storage
            if let d = file.stream("__properties_version1.0", in: storage) {
                let v = ByteView(d)
                var at = header
                while at + 16 <= d.count, let tag = try? v.u32(at), let value = try? v.bytes(at + 8, 8) { fixed[tag >> 16] = value; at += 16 }
            }
            if let page { self.page = page } else if let p = number(0x3FFD) ?? number(0x3FDE), p > 0 { self.page = p }
        }
        func number(_ id: Int) -> Int? { fixed[id].flatMap { try? ByteView($0).u32(0) } }
        func date(_ id: Int) -> Date? {
            guard let d = fixed[id], let v = try? ByteView(d).u64(0), v > 0 else { return nil }
            // Counted in 100 ns from 1601.
            let seconds = Double(v) / 1e7 - 11_644_473_600
            return seconds > -3e9 && seconds < 2.5e11 ? Date(timeIntervalSince1970: seconds) : nil
        }
        func stream(_ id: Int, _ type: String) -> Data? { file.stream("__substg1.0_" + hex(id) + type, in: storage) }
        func text(_ id: Int) -> String? {
            if let d = stream(id, "001F") { return clean(TextDecoding.utf16(d, bigEndian: false)) }
            return stream(id, "001E").map { clean(decode($0, page)) }
        }
        func decode(_ d: Data, _ page: Int) -> String { TextDecoding.string(d, codePage: page) }
        private func clean(_ s: String) -> String { s.hasSuffix("\0") ? String(s.prefix { $0 != "\0" }) : s }
        private func hex(_ v: Int) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, 4 - s.count)) + s }
    }

    private static func message(_ file: CompoundFile, _ storage: CompoundFile.Entry, name: String, depth: Int) throws -> EmailMessage {
        let p = Properties(file, storage, header: depth == 0 ? 32 : 24, page: nil)
        let kind = (p.text(0x001A) ?? "").uppercased()
        let children = storage.children.sorted { $0.name < $1.name }
        let holders = children.filter { $0.isStorage && $0.name.lowercased().hasPrefix("__attach_version1.0_#") }.prefix(5000).map { Properties(file, $0, header: 8, page: p.page) }
        if kind.contains(".SMIME") {
            // The whole mail is inside the only attachment.
            if let inner = holders.first?.stream(0x3701, "0102") {
                var left = 5000
                let part: MailPart
                if kind.contains("MULTIPARTSIGNED") { part = MailPart(inner, depth: 0, left: &left) } else { var m = MailPart(type: "application/pkcs7-mime", body: inner); m.fileName = "smime.p7m"; part = m }
                var page = MailPage(name: name)
                try page.add(part, depth: 0)
                page.header = header(p, file, children)
                return page.message(subject: p.text(0x0037) ?? "", date: p.date(0x0039) ?? p.date(0x0E06), name: name)
            }
        }
        var page = MailPage(name: name), related: [MailPart] = [], others: [(String, Data)] = []
        for a in holders {
            let long = a.text(0x3707) ?? a.text(0x3704) ?? a.text(0x3001) ?? "", mime = (a.text(0x370E) ?? "").lowercased(), id = a.text(0x3712) ?? ""
            if let inner = a.storage.child("__substg1.0_3701000D"), inner.isStorage {
                // A mail inside the mail becomes a file that other programs can open too.
                if inner.child("__properties_version1.0") != nil, depth < 8, let m = try? message(file, inner, name: "", depth: depth + 1) {
                    let base = m.subject.isEmpty ? long.isEmpty ? "Mail" : long : m.subject
                    others.append((base.lowercased().hasSuffix(".msg") ? String(base.dropLast(4)) + ".eml" : base + ".eml", eml(m)))
                } else if let picture = (inner.child("CONTENTS")).flatMap({ try? file.data($0) }) { others.append((long.isEmpty ? "Object" : long, picture)) }
                continue
            }
            guard let d = a.stream(0x3701, "0102") else { continue }
            if !id.isEmpty || a.text(0x3713) != nil {
                var m = MailPart(type: mime.isEmpty ? "image/" + (Picture.type(d) ?? "png") : mime, body: d)
                m.fileName = long; m.contentID = id.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                m.headers = [("content-location", a.text(0x3713) ?? "")]
                related.append(m)
            } else { others.append((long.isEmpty ? "Attachment" + (Picture.type(d).map { "." + $0 } ?? ".dat") : long, d)) }
        }
        let internet = p.number(0x3FDE).flatMap { $0 > 0 ? $0 : nil }
        let rich = p.stream(0x1009, "0102").flatMap { unpack($0) }
        let plain = p.text(0x1000) ?? ""
        var shown = false
        if let d = p.stream(0x1013, "0102") {
            // The page itself knows best which letters it uses.
            let head = String(decoding: d.prefix(2000), as: UTF8.self)
            let named = head.range(of: "charset=[\"']?[A-Za-z0-9_-]+", options: [.regularExpression, .caseInsensitive]).map { head[$0].dropFirst(8).drop { "\"'".contains($0) } }
            let s = internet.map { p.decode(d, $0) } ?? named.map { TextDecoding.string(d, charset: String($0)) } ?? TextDecoding.string(d)
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { page.addHTML(s, base: "", related: related); shown = true }
        } else if let s = p.text(0x1013), !s.isEmpty { page.addHTML(s, base: "", related: related); shown = true }
        if !shown, let rich {
            if let html = html(inside: rich) { page.addHTML(html, base: "", related: related); shown = true } else if plain.isEmpty || !rich.starts(with: Array("{\\rtf".utf8)) || rich.prefix(400).firstRange(of: Array("\\fromtext".utf8)) == nil, let b = try? RTFReader.read(Data(rich), name: name) { page.add(b); shown = true }
        }
        if !shown, !plain.isEmpty { page.addText(MailPart(type: "text/plain", body: Data(plain.utf8))) }
        page.keep(related)
        for o in others { page.add(o.0, o.1) }
        page.header = header(p, file, children)
        return page.message(subject: p.text(0x0037) ?? "", date: p.date(0x0039) ?? p.date(0x0E06) ?? p.date(0x3007), name: name)
    }

    private static func header(_ p: Properties, _ file: CompoundFile, _ children: [CompoundFile.Entry]) -> [(label: String, value: String)] {
        func person(_ name: String, _ address: String) -> String {
            let n = name.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")), a = address.contains("@") ? address.trimmingCharacters(in: CharacterSet(charactersIn: " '<>")) : ""
            return n.isEmpty ? a : a.isEmpty || n.lowercased() == a.lowercased() ? n : "\(n) <\(a)>"
        }
        // The lines the mail travelled with know the addresses that Outlook hides.
        var left = 0
        let lines = p.text(0x007D).map { MailPart(Data($0.utf8), left: &left) }
        var from = person(p.text(0x0C1A) ?? p.text(0x0042) ?? "", p.text(0x5D01) ?? p.text(0x0C1F) ?? "")
        if !from.contains("@"), let l = lines?["from"], l.contains("@"), !l.lowercased().contains("/o=") { from = MailText.words(l) }
        var lists: [Int: [String]] = [:]
        for c in children where c.isStorage && c.name.lowercased().hasPrefix("__recip_version1.0_#") {
            let r = Properties(file, c, header: 8, page: p.page)
            let who = person(r.text(0x3001) ?? "", r.text(0x39FE) ?? r.text(0x3003) ?? "")
            if !who.isEmpty { lists[r.number(0x0C15) ?? 1, default: []].append(who) }
        }
        func list(_ kind: Int, _ id: Int, _ key: String) -> String {
            if let l = lists[kind] { return l.joined(separator: ", ") }
            if let s = p.text(id), !s.isEmpty { return s.replacingOccurrences(of: ";", with: ",") }
            return MailText.words(lines?[key] ?? "")
        }
        return [("From", from), ("To", list(1, 0x0E04, "to")), ("Cc", list(2, 0x0E03, "cc")), ("Bcc", list(3, 0x0E02, "bcc"))]
    }

    // MARK: Compressed text

    /// Outlook's own packing for formatted text.
    static func unpack(_ d: Data) -> [UInt8]? {
        let v = ByteView(d)
        guard let raw = try? v.u32(4), let kind = try? v.u32(8), d.count > 16, raw <= 256 << 20 else { return nil }
        let b = [UInt8](d.dropFirst(16))
        if kind == 0x414C_454D { return Array(b.prefix(raw)) }
        guard kind == 0x7546_5A4C else { return nil }
        let start = Array("{\\rtf1\\ansi\\mac\\deff0\\deftab720{\\fonttbl;}{\\f0\\fnil \\froman \\fswiss \\fmodern \\fscript \\fdecor MS Sans SerifSymbolArialTimes New RomanCourier{\\colortbl\\red0\\green0\\blue0\r\n\\par \\pard\\plain\\f0\\fs20\\b\\i\\u\\tab\\tx".utf8)
        var book = start + [UInt8](repeating: 0x20, count: 4096 - start.count), write = start.count, out: [UInt8] = [], i = 0
        out.reserveCapacity(min(raw, b.count * 9))
        func put(_ c: UInt8) { out.append(c); book[write] = c; write = (write + 1) & 4095 }
        while i < b.count, out.count < raw {
            let flags = b[i]
            i += 1
            for bit in 0..<8 {
                guard i < b.count, out.count < raw else { break }
                if flags >> UInt8(bit) & 1 == 0 { put(b[i]); i += 1; continue }
                guard i + 1 < b.count else { return out }
                let at = Int(b[i]) << 4 | Int(b[i + 1]) >> 4, length = Int(b[i + 1] & 15) + 2
                i += 2
                if at == write { return out }
                for k in 0..<length { put(book[(at + k) & 4095]) }
            }
        }
        return out
    }

    /// Outlook hides the original HTML of a mail inside of its formatted text. Nil if there is none.
    static func html(inside rtf: [UInt8]) -> String? {
        guard rtf.prefix(1000).firstRange(of: Array("\\fromhtml".utf8)) != nil else { return nil }
        struct State { var tag = false, skip = false, hidden = false, page = 0, uc = 1 }
        var scan = RTFScanner(rtf), out = "", stack: [State] = [], s = State(), pages: [Int: Int] = [:], pending = Data(), base = 1252, isStart = false, isStar = false, half: UInt16?, isFonts = false, fontsDepth = 0, font = 0, left = 0
        func flush() {
            guard !pending.isEmpty else { return }
            let t = TextDecoding.string(pending, codePage: s.page == 0 ? base : s.page)
            out += s.tag ? t : HTML.escape(t); pending = Data()
        }
        func put(_ t: String) { flush(); if !s.skip, !s.hidden { out += s.tag ? t : HTML.escape(t) } }
        while let t = scan.next() {
            switch t {
            case .open: flush(); if stack.count < 10_000 { stack.append(s) }; isStart = true; left = 0; continue
            case .close:
                flush()
                if isFonts, stack.count <= fontsDepth { isFonts = false }
                if let old = stack.popLast() { s = old }
                left = 0
            case .binary: break
            case .byte(let b):
                if left > 0 { left -= 1; continue }
                if !s.skip, !s.hidden { pending.append(b) }
            case .text(let b):
                var b = b
                if left > 0 { let n = min(left, b.count); b = b.dropFirst(n); left -= n }
                if !s.skip, !s.hidden { pending.append(contentsOf: b) }
            case .word(let w, let n):
                switch w {
                case "*": if isStart { isStar = true; continue }
                case "htmltag": flush(); s.tag = true; s.skip = false
                case "htmlrtf": flush(); s.hidden = n != 0
                case "mhtmltag", "pict", "stylesheet", "colortbl", "info", "listtable", "listoverridetable", "generator", "themedata", "bkmkstart", "bkmkend", "objattph": flush(); if !s.tag || w == "mhtmltag" { s.skip = true }
                case "fonttbl": flush(); s.skip = true; isFonts = true; fontsDepth = stack.count
                case "ansicpg": base = n ?? base
                case "f": flush(); font = n ?? 0; if !isFonts { s.page = pages[font] ?? 0 }
                case "fcharset": if isFonts, let p = RTFScanner.charset(n ?? 0) { pages[font] = p }
                case "plain": flush(); s.page = 0
                case "uc": s.uc = max(0, min(n ?? 1, 16))
                case "u":
                    guard let n, !s.skip, !s.hidden else { break }
                    flush()
                    // Letters outside of the first 65536 come as two halves.
                    let v = UInt16(truncatingIfNeeded: n)
                    if v & 0xFC00 == 0xD800 { half = v } else if v & 0xFC00 == 0xDC00, let h = half { put(String(decoding: [h, v], as: UTF16.self)); half = nil } else { put(String(decoding: [v], as: UTF16.self)) }
                    left = s.uc
                case "par", "line": put("\n")
                case "tab": put("\t")
                case "lquote": put("\u{2018}")
                case "rquote": put("\u{2019}")
                case "ldblquote": put("\u{201C}")
                case "rdblquote": put("\u{201D}")
                case "bullet": put("\u{2022}")
                case "endash": put("\u{2013}")
                case "emdash": put("\u{2014}")
                case "~": s.tag ? put("&nbsp;") : put("\u{A0}")
                case "_": put("-")
                case "\\", "{", "}": put(w)
                default: if isStar { flush(); s.skip = true }
                }
            }
            isStart = false; isStar = false
        }
        flush()
        return out
    }

    /// Writes a mail in the format that every mail program reads.
    static func eml(_ m: EmailMessage) -> Data {
        func word(_ s: String) -> String { "=?utf-8?B?" + Data(s.utf8).base64EncodedString() + "?=" }
        func words(_ s: String) -> String {
            var out: [String] = [], foreign: [Substring] = []
            for w in s.split(separator: " ") { if w.utf8.allSatisfy({ $0 < 128 }) { if !foreign.isEmpty { out.append(word(foreign.joined(separator: " "))); foreign = [] }; out.append(String(w)) } else { foreign.append(w) } }
            if !foreign.isEmpty { out.append(word(foreign.joined(separator: " "))) }
            return out.joined(separator: " ")
        }
        // The lines at the top are written as real header lines.
        var html = m.body.html
        if let a = html.range(of: "<div class=\"mail-h\">"), let b = html.range(of: "</div></div>\n", range: a.upperBound..<html.endIndex) { html.removeSubrange(a.lowerBound..<b.upperBound) }
        // Pictures go into the page itself.
        for (path, d) in m.body.resources { html = html.replacingOccurrences(of: "src=\"\(HTML.escape(path))\"", with: "src=\"data:\(Picture.type(d).map(Picture.mime) ?? "image/png");base64,\(d.base64EncodedString())\"") }
        var out = "Subject: \(word(m.subject))\r\nMIME-Version: 1.0\r\n" + m.header.filter { !$0.value.isEmpty }.map { "\($0.label): \(words($0.value))\r\n" }.joined()
        if let date = m.date {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "EEE, d MMM yyyy HH:mm:ss '+0000'"
            out += "Date: \(f.string(from: date))\r\n"
        }
        func lines(_ d: Data) -> String { let s = Array(d.base64EncodedString().utf8); return stride(from: 0, to: s.count, by: 76).map { String(decoding: s[$0..<min($0 + 76, s.count)], as: UTF8.self) }.joined(separator: "\r\n") }
        let mark = "=_part_of_mail_" + String(html.utf8.count)
        out += "Content-Type: multipart/mixed; boundary=\"\(mark)\"\r\n\r\n--\(mark)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(lines(Data(html.utf8)))\r\n"
        for a in m.attachments { out += "--\(mark)\r\nContent-Type: application/octet-stream; name=\"\(word(a.name))\"\r\nContent-Disposition: attachment; filename=\"\(word(a.name))\"\r\nContent-Transfer-Encoding: base64\r\n\r\n\(lines(a.data))\r\n" }
        return Data((out + "--\(mark)--\r\n").utf8)
    }
}
