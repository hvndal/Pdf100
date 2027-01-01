import Foundation

/// A mail ready to print. The body starts with who wrote to whom and when.
public struct EmailMessage {
    public var body: HTMLBundle
    public var subject: String
    public var date: Date?
    public var attachments: [(name: String, data: Data)]
    /// Who it is from and to, for writing it again.
    var header: [(label: String, value: String)] = []
    public init(body: HTMLBundle, subject: String, date: Date?, attachments: [(name: String, data: Data)]) { self.body = body; self.subject = subject; self.date = date; self.attachments = attachments }
}

/// Mails saved as .eml or by Outlook as .msg. Scripts and everything that would load from the internet are left out.
public enum EmailReader {
    public static func read(_ data: Data, name: String) throws -> EmailMessage { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> EmailMessage {
        if data.hasPrefix(CompoundFile.magic) { return try OutlookMail.read(data, name: name) }
        var left = 5000
        let mail = MailPart(data, left: &left)
        let known: Set<String> = ["from", "to", "subject", "date", "received", "message-id", "mime-version", "content-type", "return-path", "delivered-to", "sender", "x-mailer"]
        guard mail.headers.contains(where: { known.contains($0.name) }) else { throw FormatError.damaged(name) }
        return try read(mail, name: name)
    }

    static func read(_ mail: MailPart, name: String) throws -> EmailMessage {
        var page = MailPage(name: name)
        try page.add(mail, depth: 0)
        let subject = MailText.words(mail["subject"])
        page.header = [("From", MailText.words(mail["from"])), ("To", MailText.words(mail["to"])), ("Cc", MailText.words(mail["cc"])), ("Bcc", MailText.words(mail["bcc"]))]
        return page.message(subject: subject, date: MailText.date(mail["date"]), name: name)
    }
}

/// Puts the text, pictures and files of a mail together.
struct MailPage {
    var header: [(label: String, value: String)] = []
    private(set) var body = "", files = Resources(), attachments: [(name: String, data: Data)] = []
    private var css = "", sections = 0, leftOut = false
    let name: String
    init(name: String) { self.name = name }

    mutating func add(_ part: MailPart, depth: Int) throws {
        let isFile = part.disposition == "attachment"
        switch part.type {
        case "multipart/encrypted": throw locked()
        case "application/pkcs7-mime", "application/x-pkcs7-mime":
            // A signed mail holds the mail itself. An encrypted one can't be opened without the key.
            if part.parameters["smime-type"]?.lowercased() != "signed-data", !part.fileName.lowercased().hasSuffix(".p7c") || depth == 0 { if MailPage.signedContent(part.body) == nil { throw locked() } }
            guard let inner = MailPage.signedContent(part.body) else { attach(part); return }
            var left = 1000
            try add(MailPart(inner, depth: 1, left: &left), depth: depth + 1)
        case "multipart/alternative":
            // The last version is the richest one that the sender made.
            let best = part.parts.last { MailPage.holds($0, "text/html") } ?? part.parts.last { MailPage.holds($0, "text/") && $0.type != "text/calendar" } ?? part.parts.last
            if let best { try add(best, depth: depth + 1) }
            for p in part.parts where p.disposition == "attachment" || p.type == "text/calendar" { attach(p) }
        case "multipart/related":
            let start = part.parameters["start"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            guard let main = part.parts.first(where: { start != nil && $0.contentID == start }) ?? part.parts.first(where: { MailPage.holds($0, "text/html") }) ?? part.parts.first else { return }
            let others = part.parts.filter { $0.contentID != main.contentID || $0.type != main.type || $0.body != main.body }
            try addRelated(main, others, depth)
        case _ where part.type.hasPrefix("multipart/"):
            // Programs differ in where they put pictures, so any part may refer to any other.
            for (n, p) in part.parts.enumerated() {
                if part.type == "multipart/signed", n > 0 { if !p.type.contains("signature") { attach(p) }; continue }
                if !isAttached(p), MailPage.holds(p, "text/html"), part.parts.contains(where: { !$0.contentID.isEmpty }) { try addRelated(p, [], depth, siblings: part.parts.filter { !$0.contentID.isEmpty && $0.type.hasPrefix("image/") }); continue }
                if !p.contentID.isEmpty, p.type.hasPrefix("image/"), usedIDs.contains(p.contentID) { continue }
                try add(p, depth: depth + 1)
            }
        case "text/html" where !isFile: addHTML(part.text, base: part["content-location"], related: [])
        case "text/plain", "text/enriched", "text/richtext":
            if isFile || !part.fileName.isEmpty && part.disposition != "inline" && depth > 0 { attach(part) } else { addText(part) }
        case _ where part.type.hasPrefix("image/") && !isFile:
            if let src = files.add("part-\(files.files.count)-\(attachments.count)-\(sections)", { part.body }) { body += "<p><img src=\"\(src)\" alt=\"\(HTML.escape(part.fileName))\"></p>\n" } else { attach(part) }
        default: attach(part)
        }
    }
    private func locked() -> FormatError { FormatError(.protected, "\(name.isEmpty ? "The mail" : name) is encrypted. Only the mail app of the person it was sent to can open it.") }
    private func isAttached(_ p: MailPart) -> Bool { p.disposition == "attachment" }
    private static func holds(_ p: MailPart, _ type: String) -> Bool { p.disposition != "attachment" && (p.type.hasPrefix(type) || p.type.hasPrefix("multipart/") && p.parts.contains { holds($0, type) }) }

    private var usedIDs: Set<String> = [], related: [MailPart] = []
    private mutating func addRelated(_ main: MailPart, _ others: [MailPart], _ depth: Int, siblings: [MailPart] = []) throws {
        let outer = related
        related += others + siblings
        try add(main, depth: depth + 1)
        related = outer
        // Pictures that the text doesn't show aren't lost.
        for p in others where !(usedIDs.contains(p.contentID) && !p.contentID.isEmpty) && !usedIDs.contains(p["content-location"]) {
            if p.type == "text/css" || p.type.hasPrefix("text/html") && p.disposition.isEmpty { continue }
            attach(p)
        }
    }

    mutating func addHTML(_ html: String, base: String, related extra: [MailPart]) {
        sections += 1
        let scope = "mail-\(sections)", all = related + extra
        var stored = files, used = usedIDs, remote = false
        func picture(_ address: String) -> String? {
            let a = address.trimmingCharacters(in: .whitespacesAndNewlines), low = a.lowercased()
            if low.hasPrefix("data:image/") { return stored.add(a) { HTMLPath.data("data:" + a.dropFirst(5)) } }
            let id = low.hasPrefix("cid:") ? String(a.dropFirst(4)) : "", plain = id.removingPercentEncoding ?? id
            let found = all.first { p in id.isEmpty ? !p["content-location"].isEmpty && (p["content-location"] == a || p["content-location"] == base + a || a.count > 3 && (p["content-location"] as NSString).lastPathComponent == a) : p.contentID == id || p.contentID == plain }
            if let p = found, let path = stored.add("cid:\(p.contentID)|\(p["content-location"])", { p.body }) { used.insert(p.contentID); used.insert(p["content-location"]); return path }
            if low.hasPrefix("http:") || low.hasPrefix("https:") || low.hasPrefix("//") { remote = true }
            return nil
        }
        var cleaner = HTMLCleaner()
        cleaner.idPrefix = scope + "-"
        cleaner.link = { a in a.hasPrefix("#") ? "#" + scope + "-" + a.dropFirst() : HTML.link(a) }
        withoutActuallyEscaping(picture) { load in
            cleaner.picture = load
            body += "<div class=\"\(scope)\""
            let inner = cleaner.clean(html)
            for a in cleaner.bodyAttributes { switch a.name.lowercased() {
            case "style", "dir": body += " \(a.name.lowercased())=\"\(HTML.escape(a.value))\""
            case "bgcolor": css += ".\(scope){background-color:\(a.value.filter { $0.isLetter || $0.isNumber || $0 == "#" })}\n"
            default: break
            } }
            body += ">\(inner)</div>\n"
            for s in cleaner.styles where css.utf8.count < 4 << 20 { css += StyleSheet.scoped(s, scope: "." + scope, url: load) }
            cleaner.picture = { _ in nil }
        }
        files = stored; usedIDs = used
        if remote || !cleaner.styleLinks.isEmpty { leftOut = true }
    }

    private var richFiles: [String: Data] = [:]
    /// Text that another reader has turned into a page already.
    mutating func add(_ page: HTMLBundle) {
        guard let a = page.html.range(of: "<body>"), let b = page.html.range(of: "</body>", options: .backwards), a.upperBound <= b.lowerBound else { return }
        sections += 1
        if let x = page.html.range(of: "<style>"), let y = page.html.range(of: "</style>") { css += StyleSheet.scoped(String(page.html[x.upperBound..<y.lowerBound]), scope: ".mail-\(sections)", url: { _ in nil }) }
        body += "<div class=\"mail-\(sections)\">" + page.html[a.upperBound..<b.lowerBound].replacingOccurrences(of: "src=\"media/", with: "src=\"rich/") + "</div>\n"
        for (path, d) in page.resources { richFiles[path.replacingOccurrences(of: "media/", with: "rich/")] = d }
    }
    /// Pictures that came with an Outlook mail and aren't in its text.
    mutating func keep(_ parts: [MailPart]) { for p in parts where !usedIDs.contains(p.contentID) || p.contentID.isEmpty { if !(p["content-location"].isEmpty) && usedIDs.contains(p["content-location"]) { continue }; attach(p) } }

    mutating func addText(_ part: MailPart) {
        var text = part.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if part.type != "text/plain" { text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression) }
        // Files in the text itself, from before mails had parts.
        while let r = text.range(of: "(^|\n)begin [0-7]{3,4} [^\n]+\n(?:[^\n]*\n)*?end(\n|$)", options: .regularExpression), attachments.count < 200 {
            guard let f = MailText.uudecode(Array(text[r].utf8)[...]) else { break }
            attachments.append((unique(f.name), f.data)); text.replaceSubrange(r, with: "\n")
        }
        let flowed = part.parameters["format"]?.lowercased() == "flowed"
        body += MailPage.html(text, isFlowed: flowed, joinsWords: part.parameters["delsp"]?.lowercased() == "yes")
    }
    /// Plain text with its quotes set off and its addresses as links.
    static func html(_ text: String, isFlowed: Bool, joinsWords: Bool = false) -> String {
        var out = "<div class=\"mail-t\"\(HTML.direction(text))>", level = 0, open = "", isOpen = false
        func write(_ s: String) { out += linked(s) + "\n" }
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var rest = l, depth = 0
            while rest.first == ">" { depth += 1; rest = rest.dropFirst(); if !isFlowed, rest.first == " ", rest.dropFirst().first == ">" { rest = rest.dropFirst() } }
            if rest.first == " ", depth > 0 || isFlowed { rest = rest.dropFirst() }
            depth = min(depth, 12)
            if depth != level {
                if isOpen { write(open); open = ""; isOpen = false }
                while level < depth { out += "<blockquote>"; level += 1 }
                while level > depth { out += "</blockquote>"; level -= 1 }
            }
            guard isFlowed else { write(String(rest)); continue }
            open += rest; isOpen = true
            if rest.hasSuffix(" "), rest != "-- " { if joinsWords { open.removeLast() } } else { write(open); open = ""; isOpen = false }
        }
        if isOpen { write(open) }
        while level > 0 { out += "</blockquote>"; level -= 1 }
        while out.hasSuffix("\n\n") { out.removeLast() }
        return out + "</div>\n"
    }
    private static func linked(_ s: String) -> String {
        guard s.contains("://") || s.contains("www.") || s.contains("@") else { return HTML.escape(s) }
        return s.split(separator: " ", omittingEmptySubsequences: false).map { word in
            var w = String(word), before = "", after = ""
            while let f = w.first, "<([\"'".contains(f) { before.append(f); w.removeFirst() }
            while let l = w.last, ">)]\"'.,;:!?".contains(l) { after = String(l) + after; w.removeLast() }
            let low = w.lowercased(), url: String?
            if low.hasPrefix("http://") || low.hasPrefix("https://") || low.hasPrefix("mailto:") { url = w } else if low.hasPrefix("www."), w.count > 8 { url = "https://" + w } else if w.split(separator: "@").count == 2, w.split(separator: "@").last?.contains(".") == true, !w.contains("/") { url = "mailto:" + w } else { url = nil }
            guard let url else { return HTML.escape(String(word)) }
            return HTML.escape(before) + "<a href=\"\(HTML.escape(url))\">\(HTML.escape(w))</a>" + HTML.escape(after)
        }.joined(separator: " ")
    }

    mutating func attach(_ part: MailPart) {
        var file = part.fileName, data = part.body
        if part.type == "message/rfc822" || part.type == "message/global" {
            if file.isEmpty {
                var left = 1
                let inner = MailPart(data, depth: 23, left: &left)
                file = MailText.words(inner["subject"])
                file = (file.isEmpty ? "Mail" : file) + ".eml"
            }
        } else if part.type.hasPrefix("multipart/") { return } else if file.isEmpty {
            let ends = ["text/calendar": "ics", "text/vcard": "vcf", "text/x-vcard": "vcf", "text/html": "html", "text/plain": "txt", "text/csv": "csv", "application/pdf": "pdf", "image/jpeg": "jpg", "image/svg+xml": "svg", "image/tiff": "tiff", "message/delivery-status": "txt", "text/rfc822-headers": "txt", "application/ms-tnef": "dat"]
            let end = ends[part.type] ?? (part.type.hasPrefix("image/") ? String(part.type.dropFirst(6).filter { $0.isLetter || $0.isNumber }.prefix(5)) : "dat")
            file = (part.type == "text/calendar" ? "Invitation" : part.type.hasPrefix("image/") ? "Picture" : "Attachment") + "." + end
        }
        if data.isEmpty, part.fileName.isEmpty { return }
        if part.type == "text/calendar", attachments.contains(where: { $0.data == data }) { return }
        if data.count > 1 << 30 { data = Data() }
        add(file, data)
    }
    mutating func add(_ file: String, _ data: Data) { if attachments.count < 5000 { attachments.append((unique(file), data)) } }
    /// A name that is safe to save and not taken yet.
    private func unique(_ name: String) -> String {
        var clean = String((name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last ?? "").unicodeScalars.filter { $0.value >= 32 && $0.value != 127 && !":*?\"<>|\u{202E}".unicodeScalars.contains($0) }).trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "Attachment" }
        if clean.count > 120 { let e = (clean as NSString).pathExtension; clean = String(clean.prefix(110)) + (e.isEmpty || e.count > 8 ? "" : "." + e) }
        let end = (clean as NSString).pathExtension, stem = (clean as NSString).deletingPathExtension
        var out = clean, n = 2
        while attachments.contains(where: { $0.name.lowercased() == out.lowercased() }) { out = "\(stem) \(n)" + (end.isEmpty ? "" : "." + end); n += 1 }
        return out
    }

    /// The mail inside of a signature.
    private static func signedContent(_ d: Data) -> Data? {
        // SignedData is 1.2.840.113549.1.7.2 and what it holds follows as octets, whole or in pieces.
        let b = [UInt8](d.prefix(64 << 20)), signed: [UInt8] = [6, 9, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 7, 2], plain: [UInt8] = [6, 9, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 7, 1]
        func find(_ p: [UInt8], _ from: Int, _ to: Int) -> Int? { var i = from; while i + p.count <= min(to, b.count) { if b[i] == 6, b[i..<(i + p.count)].elementsEqual(p) { return i + p.count }; i += 1 }; return nil }
        guard let s = find(signed, 0, 40), var i = find(plain, s, s + 200) else { return nil }
        /// Tag, start of the content and its length, or nil for one that ends with a mark.
        func head(_ at: Int) -> (tag: UInt8, start: Int, length: Int?)? {
            guard at + 1 < b.count else { return nil }
            let n = Int(b[at + 1])
            if n < 128 { return (b[at], at + 2, n) }
            if n == 128 { return (b[at], at + 2, nil) }
            guard n - 128 <= 4, at + 2 + n - 128 <= b.count else { return nil }
            return (b[at], at + 2 + n - 128, b[(at + 2)..<(at + 2 + n - 128)].reduce(0) { $0 << 8 | Int($1) })
        }
        guard let box = head(i), box.tag == 0xA0, let first = head(box.start) else { return nil }
        i = box.start
        if first.tag == 4, let n = first.length { return Data(b[first.start..<min(first.start + n, b.count)]) }
        guard first.tag == 0x24 else { return nil }
        var out = Data()
        i = first.start
        let end = first.length.map { min(first.start + $0, b.count) } ?? b.count
        while i < end, let h = head(i), h.tag == 4, let n = h.length { out.append(contentsOf: b[h.start..<min(h.start + n, b.count)]); i = h.start + n }
        return out.isEmpty ? nil : out
    }

    func message(subject: String, date: Date?, name: String) -> EmailMessage {
        var rows = header.filter { !$0.value.isEmpty }
        if let date {
            let f = DateFormatter()
            f.dateStyle = .long; f.timeStyle = .short
            rows.append(("Date", f.string(from: date)))
        }
        rows.append(("Subject", subject.isEmpty ? "No subject" : subject))
        if !attachments.isEmpty { rows.append((attachments.count == 1 ? "Attachment" : "Attachments", attachments.map(\.name).joined(separator: ", "))) }
        let top = "<div class=\"mail-h\">" + rows.map { "<div><b>\($0.label):</b> \(HTML.escape($0.value))</div>" }.joined() + "</div>\n"
        let look = """
        body{font:10.5pt/1.45 -apple-system,"Helvetica Neue",Helvetica,Arial,sans-serif;color:#1b1a1c}
        .mail-h{border-bottom:1px solid #999;padding:0 0 8pt;margin:0 0 12pt;line-height:1.4}.mail-h div{margin:0 0 2pt}
        .mail-t,.mail-t blockquote{white-space:pre-wrap;overflow-wrap:anywhere;unicode-bidi:plaintext;text-align:start}.mail-t blockquote{margin:0;padding-inline-start:8pt;border-inline-start:2pt solid #b9c3d6;color:#4b5a78}
        img{height:auto;max-height:92vh;object-fit:contain}

        """
        // Tells whoever prints this that something from the internet is missing. Nothing in a comment is ever loaded.
        let mark = leftOut ? "<!-- Left out: <img src=\"//\"> -->\n" : ""
        let title = subject.isEmpty ? (name as NSString).deletingPathExtension : subject
        var out = EmailMessage(body: HTMLBundle(html: HTML.document(title: title, css: look + css, body: top + body + mark), resources: files.files.merging(richFiles) { a, _ in a }, title: title), subject: subject, date: date, attachments: attachments)
        out.header = header
        return out
    }
}
