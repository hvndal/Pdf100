import Foundation
import QPDFKit

extension PDFObject {
    /// Sets an entry of a dictionary or stream.
    func put(_ key: String, _ value: PDFObject) { self[key] = value }
    func drop(_ key: String) { self[key] = nil }
}

/// Visits every object of a file once, starting at the root.
enum ExportWalk {
    static func all(from roots: [PDFObject], _ visit: (PDFObject) throws -> Void) throws {
        var seen: Set<Int> = []
        var queue = roots
        var steps = 0
        while let o = queue.popLast() {
            if o.isIndirect, !seen.insert(o.objectID).inserted { continue }
            guard o.isDictionary || o.isStream || o.isArray else { continue }
            steps += 1
            if steps % 2048 == 0 { try Task.checkCancellation() }
            try visit(o)
            if o.isArray { queue += (o.array ?? []).filter { $0.isDictionary || $0.isStream || $0.isArray } } else {
                for k in o.keys { if let v = o[k], v.isDictionary || v.isStream || v.isArray { queue.append(v) } }
            }
        }
    }
}

/// The description of a file that archive standards ask for, as XMP.
struct ExportMetadata {
    var title = "", author = "", subject = "", keywords = "", creator = "", producer = "PDF 100", language = ""
    var created: Date, modified: Date
    /// Extra properties, already written as XML.
    var claims: [(namespace: String, prefix: String, body: String)] = []
    var trapped: String?

    init(_ document: QPDFDocument, title: String, now: Date = Date()) {
        func info(_ k: String) -> String { document.info(k)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        self.title = info("Title").isEmpty ? title : info("Title")
        author = info("Author"); subject = info("Subject"); keywords = info("Keywords"); creator = info("Creator")
        created = Self.date(info("CreationDate")) ?? now
        modified = now
    }

    static func date(_ s: String) -> Date? {
        let d = s.hasPrefix("D:") ? s.dropFirst(2) : s[...]
        let digits = d.prefix { $0.isASCII && $0.isNumber }
        guard digits.count >= 4, let year = Int(digits.prefix(4)) else { return nil }
        func part(_ at: Int, _ other: Int) -> Int { digits.count >= at + 2 ? Int(digits.dropFirst(at).prefix(2)) ?? other : other }
        var c = DateComponents()
        c.year = year; c.month = part(4, 1); c.day = part(6, 1); c.hour = part(8, 0); c.minute = part(10, 0); c.second = part(12, 0)
        let zone = d.dropFirst(digits.count)
        var seconds = 0
        if let sign = zone.first, sign == "+" || sign == "-" {
            let n = zone.dropFirst().split(separator: "'").compactMap { Int($0) }
            seconds = ((n.first ?? 0) * 3600 + (n.count > 1 ? n[1] * 60 : 0)) * (sign == "-" ? -1 : 1)
        }
        c.timeZone = TimeZone(secondsFromGMT: seconds)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar.date(from: c)
    }
    private static func parts(_ d: Date) -> [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return [c.year ?? 2000, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0]
    }
    static func pdfDate(_ d: Date) -> String { let p = parts(d); return String(format: "D:%04d%02d%02d%02d%02d%02d+00'00'", p[0], p[1], p[2], p[3], p[4], p[5]) }
    static func xmpDate(_ d: Date) -> String { let p = parts(d); return String(format: "%04d-%02d-%02dT%02d:%02d:%02d+00:00", p[0], p[1], p[2], p[3], p[4], p[5]) }

    static func escape(_ s: String) -> String {
        s.unicodeScalars.filter { $0.value >= 32 || $0.value == 10 || $0.value == 9 }.map { u in
            switch u { case "&": "&amp;"; case "<": "&lt;"; case ">": "&gt;"; default: String(u) }
        }.joined()
    }

    var xmp: Data {
        var x = "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n<x:xmpmeta xmlns:x=\"adobe:ns:meta/\">\n<rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">\n"
        x += "<rdf:Description rdf:about=\"\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:xmp=\"http://ns.adobe.com/xap/1.0/\" xmlns:pdf=\"http://ns.adobe.com/pdf/1.3/\">\n"
        x += "<dc:format>application/pdf</dc:format>\n"
        func e(_ s: String) -> String { Self.escape(s) }
        if !title.isEmpty { x += "<dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">\(e(title))</rdf:li></rdf:Alt></dc:title>\n" }
        if !author.isEmpty { x += "<dc:creator><rdf:Seq><rdf:li>\(e(author))</rdf:li></rdf:Seq></dc:creator>\n" }
        if !subject.isEmpty { x += "<dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">\(e(subject))</rdf:li></rdf:Alt></dc:description>\n" }
        if !language.isEmpty { x += "<dc:language><rdf:Bag><rdf:li>\(e(language))</rdf:li></rdf:Bag></dc:language>\n" }
        if !keywords.isEmpty { x += "<pdf:Keywords>\(e(keywords))</pdf:Keywords>\n" }
        x += "<pdf:Producer>\(e(producer))</pdf:Producer>\n"
        if let trapped { x += "<pdf:Trapped>\(trapped)</pdf:Trapped>\n" }
        if !creator.isEmpty { x += "<xmp:CreatorTool>\(e(creator))</xmp:CreatorTool>\n" }
        x += "<xmp:CreateDate>\(Self.xmpDate(created))</xmp:CreateDate>\n<xmp:ModifyDate>\(Self.xmpDate(modified))</xmp:ModifyDate>\n<xmp:MetadataDate>\(Self.xmpDate(modified))</xmp:MetadataDate>\n</rdf:Description>\n"
        for c in claims { x += "<rdf:Description rdf:about=\"\" xmlns:\(c.prefix)=\"\(c.namespace)\">\n\(c.body)\n</rdf:Description>\n" }
        x += "</rdf:RDF>\n</x:xmpmeta>\n"
        // Room that lets other programs edit the description in place.
        for _ in 0..<20 { x += String(repeating: " ", count: 99) + "\n" }
        return Data((x + "<?xpacket end=\"w\"?>").utf8)
    }

    /// Writes the same values into the two places a PDF keeps them.
    func apply(to document: QPDFDocument) {
        for (k, v) in [("Title", title), ("Author", author), ("Subject", subject), ("Keywords", keywords), ("Creator", creator), ("Producer", producer)] { document.setInfo(k, v.isEmpty ? nil : v) }
        document.setInfo("CreationDate", Self.pdfDate(created))
        document.setInfo("ModDate", Self.pdfDate(modified))
        if let info = document.trailer["/Info"] {
            // Other entries would need a twin in the XMP part.
            for k in info.keys where !["/Title", "/Author", "/Subject", "/Keywords", "/Creator", "/Producer", "/CreationDate", "/ModDate"].contains(k) { info.drop(k) }
            if let trapped { info.put("/Trapped", document.newName(trapped)) }
        }
        let m = document.makeIndirect(document.newStream(xmp))
        m.put("/Type", document.newName("/Metadata"))
        m.put("/Subtype", document.newName("/XML"))
        document.root.put("/Metadata", m)
    }
}
