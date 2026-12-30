import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reads and edits the title, author, subject and keywords in a file's XMP, the second place where a PDF keeps them.
enum XMPPacket {
    private static let dublinCore = "http://purl.org/dc/elements/1.1/", adobe = "http://ns.adobe.com/pdf/1.3/", basic = "http://ns.adobe.com/xap/1.0/"

    static func text(_ data: Data) -> String? {
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8)
    }

    /// The prefix a namespace has in this packet, or the usual one.
    private static func prefix(_ s: String, _ namespace: String, _ usual: String) -> String {
        first(s, "xmlns:([A-Za-z0-9_.-]+)\\s*=\\s*[\"']" + NSRegularExpression.escapedPattern(for: namespace) + "[\"']") ?? usual
    }
    private static func first(_ s: String, _ pattern: String) -> String? {
        guard let r = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let m = r.firstMatch(in: s, options: [], range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1, let range = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[range])
    }

    /// Values by the keys title, author, subject and keywords. Missing ones are left out.
    static func read(_ s: String) -> [String: String] {
        let dc = prefix(s, dublinCore, "dc"), pdf = prefix(s, adobe, "pdf")
        var out: [String: String] = [:]
        func value(_ key: String, _ tag: String) {
            let name = NSRegularExpression.escapedPattern(for: tag)
            var found = first(s, "\\s\(name)\\s*=\\s*\"([^\"]*)\"") ?? first(s, "\\s\(name)\\s*=\\s*'([^']*)'")
            if found == nil, let body = first(s, "<\(name)(?:\\s[^>]*)?>(.*?)</\(name)>") {
                let items = all(body, "<rdf:li(?:\\s[^>]*)?>(.*?)</rdf:li>")
                found = items.isEmpty ? (body.contains("<") ? nil : body) : key == "author" ? items.joined(separator: "; ") : items[0]
            }
            if let v = found.map(plain)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { out[key] = v }
        }
        value("title", dc + ":title"); value("author", dc + ":creator"); value("subject", dc + ":description"); value("keywords", pdf + ":Keywords")
        return out
    }
    private static func all(_ s: String, _ pattern: String) -> [String] {
        guard let r = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        return r.matches(in: s, options: [], range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
    }

    /// A packet with the four values set. Everything else in `old`, such as rights or a PDF/A label, stays.
    static func updated(_ old: String?, title: String, author: String, subject: String, keywords: String, now: Date = Date()) -> String {
        if let old, let edited = edit(old, title, author, subject, keywords, now), isValid(edited) { return edited }
        var body = description(title, author, subject, keywords, now)
        // The old packet can't be edited, but a PDF/A label in it still has to survive.
        if let old, let part = first(old, "pdfaid:part(?:>|\\s*=\\s*[\"'])\\s*(\\d)") {
            let level = first(old, "pdfaid:conformance(?:>|\\s*=\\s*[\"'])\\s*([A-Za-z])")
            body += "<rdf:Description rdf:about=\"\" xmlns:pdfaid=\"http://www.aiim.org/pdfa/ns/id/\"><pdfaid:part>\(part)</pdfaid:part>" + (level.map { "<pdfaid:conformance>\($0)</pdfaid:conformance>" } ?? "") + "</rdf:Description>\n"
        }
        return "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n<x:xmpmeta xmlns:x=\"adobe:ns:meta/\">\n<rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">\n"
            + body + "</rdf:RDF>\n</x:xmpmeta>\n<?xpacket end=\"w\"?>"
    }

    private static func edit(_ old: String, _ title: String, _ author: String, _ subject: String, _ keywords: String, _ now: Date) -> String? {
        let dc = prefix(old, dublinCore, "dc"), pdf = prefix(old, adobe, "pdf"), xmp = prefix(old, basic, "xmp")
        var s = old
        for tag in [dc + ":title", dc + ":creator", dc + ":description", dc + ":subject", pdf + ":Keywords", xmp + ":ModifyDate", xmp + ":MetadataDate"] {
            let name = NSRegularExpression.escapedPattern(for: tag)
            for pattern in ["<\(name)(?:\\s[^>]*)?/>\\s*", "<\(name)(?:\\s[^>]*)?>.*?</\(name)>\\s*", "\\s\(name)\\s*=\\s*(?:\"[^\"]*\"|'[^']*')"] {
                guard let r = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
                s = r.stringByReplacingMatches(in: s, options: [], range: NSRange(s.startIndex..., in: s), withTemplate: "")
            }
        }
        guard let end = s.range(of: "</rdf:RDF>", options: .backwards) else { return nil }
        s.replaceSubrange(end, with: description(title, author, subject, keywords, now) + "</rdf:RDF>")
        return s
    }

    private static func description(_ title: String, _ author: String, _ subject: String, _ keywords: String, _ now: Date) -> String {
        let format = ISO8601DateFormatter()
        let stamp = format.string(from: now)
        var s = "<rdf:Description rdf:about=\"\" xmlns:dc=\"\(dublinCore)\" xmlns:pdf=\"\(adobe)\" xmlns:xmp=\"\(basic)\">\n"
        if !title.isEmpty { s += "<dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">\(escaped(title))</rdf:li></rdf:Alt></dc:title>\n" }
        if !author.isEmpty { s += "<dc:creator><rdf:Seq><rdf:li>\(escaped(author))</rdf:li></rdf:Seq></dc:creator>\n" }
        if !subject.isEmpty { s += "<dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">\(escaped(subject))</rdf:li></rdf:Alt></dc:description>\n" }
        if !keywords.isEmpty {
            let words = keywords.split { ",;".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !words.isEmpty { s += "<dc:subject><rdf:Bag>" + words.map { "<rdf:li>\(escaped($0))</rdf:li>" }.joined() + "</rdf:Bag></dc:subject>\n" }
            s += "<pdf:Keywords>\(escaped(keywords))</pdf:Keywords>\n"
        }
        return s + "<xmp:ModifyDate>\(stamp)</xmp:ModifyDate>\n<xmp:MetadataDate>\(stamp)</xmp:MetadataDate>\n</rdf:Description>\n"
    }

    static func escaped(_ s: String) -> String {
        let safe = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0.value == 9 || $0.value == 10 }))
        return safe.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func plain(_ s: String) -> String {
        var out = s
        for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")] { out = out.replacingOccurrences(of: a, with: b) }
        return out
    }
    static func isValid(_ s: String) -> Bool { XMLParser(data: Data(s.utf8)).parse() }
}
