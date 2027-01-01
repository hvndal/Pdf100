import Foundation

/// Helpers for writing HTML that prints. Sizes are in CSS points, which are the points of the page.
enum HTML {
    static func escape(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 < 32 || $0 == 38 || $0 == 60 || $0 == 62 || $0 == 34 }) else { return s }
        var out = ""
        out.reserveCapacity(s.utf8.count + 16)
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\t": out.unicodeScalars.append(u)
            default: if u.value >= 32 { out.unicodeScalars.append(u) }
            }
        }
        return out
    }
    /// A number with at most two decimals and no trailing zeros.
    static func n(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let r = (min(max(v, -1e7), 1e7) * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }
    static func pt(_ v: Double) -> String { n(v) + "pt" }
    /// Percent encodes what isn't allowed in a relative address.
    static func path(_ p: String) -> String {
        p.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~/!$()*,+@=")) ?? p
    }
    /// Only addresses that make sense in a PDF. Scripts and local files are left out.
    static func link(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        guard ["http://", "https://", "mailto:", "tel:", "ftp://", "#"].contains(where: lower.hasPrefix) else { return nil }
        return t
    }
    static func document(title: String, language: String = "", direction: String = "", css: String = "", body: String) -> String {
        let lang = (language.isEmpty ? "" : " lang=\"\(escape(language))\"") + direction
        return "<!DOCTYPE html>\n<html\(lang)><head><meta charset=\"utf-8\"><title>\(escape(title))</title>\n<style>\n\(base)\(css)\n</style></head>\n<body>\n\(body)\n</body></html>\n"
    }
    /// The attribute for text that is mostly Hebrew or Arabic, where lists, quotes and tables start on the right. Empty for other text.
    static func direction(_ text: String) -> String {
        var right = 0, left = 0
        for u in text.unicodeScalars.prefix(50_000) where u.value > 64 {
            switch u.value {
            case 0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC: right += 1
            default: if u.properties.isAlphabetic { left += 1 }
            }
        }
        return right > left ? " dir=\"rtl\"" : ""
    }
    private static let base = """
    html{-webkit-text-size-adjust:100%}
    body{margin:0;color:#000;background:#fff;-webkit-print-color-adjust:exact;print-color-adjust:exact;overflow-wrap:break-word}
    img,svg{max-width:100%}

    """
    /// Styles shared by the text formats that bring no look of their own.
    static let reading = """
    body{font:11pt/1.5 -apple-system,"Helvetica Neue",Helvetica,Arial,sans-serif;color:#1b1a1c}
    h1,h2,h3,h4,h5,h6{line-height:1.25;margin:1.4em 0 .5em;break-after:avoid;page-break-after:avoid}
    h1{font-size:22pt}h2{font-size:17pt}h3{font-size:14pt}h4{font-size:12pt}h5,h6{font-size:11pt}
    body>:first-child{margin-top:0}
    p{margin:0 0 .8em;orphans:2;widows:2}
    p,h1,h2,h3,h4,h5,h6,li,th,td{unicode-bidi:plaintext;text-align:start}
    ul,ol{margin:0 0 .8em;padding:0;padding-inline-start:2em}li{margin:.2em 0}li>p{margin:0 0 .4em}
    a{color:#0a58ca}
    code,pre{font-family:ui-monospace,Menlo,Consolas,"Liberation Mono",monospace;font-size:.9em}
    code{background:#f3f3f5;border-radius:3pt;padding:.1em .3em}
    pre{background:#f6f6f8;border-radius:5pt;padding:9pt 11pt;white-space:pre-wrap;overflow-wrap:anywhere;margin:0 0 1em}
    pre code{background:none;padding:0;font-size:1em}
    blockquote{margin:0 0 .8em;padding:0;padding-inline-start:12pt;border-inline-start:3pt solid #d5d5da;color:#55555b}
    hr{border:0;border-top:1px solid #d5d5da;margin:1.4em 0}
    table{border-collapse:collapse;margin:0 0 1em}th,td{border:1px solid #cfcfd4;padding:4pt 7pt;vertical-align:top}th{background:#f3f3f5}
    tr{break-inside:avoid;page-break-inside:avoid}thead{display:table-header-group}

    """

    /// A CSS font list for a font name from a document. Falls back to a font of the same kind.
    static func font(_ name: String) -> String {
        let clean = String(name.unicodeScalars.filter { $0.value >= 32 && !"\"'<>;{}\\&,".unicodeScalars.contains($0) }.prefix(80).map { Character($0) })
        let l = clean.lowercased()
        if clean.isEmpty { return "sans-serif" }
        let close: [(String, String)] = [("calibri", "Carlito,\"Helvetica Neue\",Arial"), ("cambria", "Caladea,Georgia"), ("consolas", "Menlo"), ("courier", "\"Courier New\",Courier"), ("segoe", "\"Helvetica Neue\",Arial"),
                                         ("aptos", "\"Helvetica Neue\",Arial"), ("times", "\"Times New Roman\",Times"), ("arial", "Arial,Helvetica"), ("helvetica", "Helvetica,Arial"), ("liberation serif", "\"Times New Roman\""),
                                         ("liberation sans", "Arial"), ("liberation mono", "\"Courier New\"")]
        let near = close.first { l.hasPrefix($0.0) }.map { "," + $0.1 } ?? ""
        let mono = ["mono", "courier", "consol", "code", "menlo", "typewriter", "terminal", "fixed"].contains { l.contains($0) }
        let serif = !l.contains("sans") && ["times", "serif", "georgia", "garamond", "cambria", "book", "palatino", "baskerville", "didot", "century", "roman", "minion", "caslon", "song", "mincho", "ming", "constantia", "bodoni", "charter"].contains { l.contains($0) }
        return "\"\(clean)\"\(near),\(mono ? "monospace" : serif ? "serif" : "sans-serif")"
    }
}

/// An inline style that keeps its order and drops empty values.
struct CSS {
    private(set) var items: [(key: String, value: String)] = []
    subscript(_ key: String) -> String? {
        get { items.first { $0.key == key }?.value }
        set {
            items.removeAll { $0.key == key }
            if let newValue, !newValue.isEmpty { items.append((key, newValue)) }
        }
    }
    var isEmpty: Bool { items.isEmpty }
    var text: String { items.map { "\($0.key):\($0.value)" }.joined(separator: ";") }
    /// The whole attribute with a leading space, or nothing.
    var attribute: String { items.isEmpty ? "" : " style=\"\(HTML.escape(text))\"" }
    /// What has to be said inside an element that already has `outer`.
    func minus(_ outer: CSS) -> CSS {
        var out = self
        out.items.removeAll { outer[$0.key] == $0.value }
        return out
    }
}

/// Pictures a web view can show. Windows metafiles are redrawn as SVG.
enum Picture {
    static func type(_ d: Data) -> String? {
        if d.hasPrefix([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if d.hasPrefix([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if d.hasPrefix([0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if d.hasPrefix([0x42, 0x4D]) { return "bmp" }
        if d.hasPrefix([0x49, 0x49, 0x2A, 0]) || d.hasPrefix([0x4D, 0x4D, 0, 0x2A]) { return "tiff" }
        if d.hasPrefix([0x52, 0x49, 0x46, 0x46]), d.count > 12, d.dropFirst(8).hasPrefix([0x57, 0x45, 0x42, 0x50]) { return "webp" }
        if d.count > 12, d.dropFirst(4).hasPrefix([0x66, 0x74, 0x79, 0x70]) { return "heic" }
        let head = String(decoding: d.prefix(400), as: UTF8.self)
        if head.contains("<svg") { return "svg" }
        return nil
    }
    static func mime(_ type: String) -> String { type == "jpg" ? "image/jpeg" : type == "svg" ? "image/svg+xml" : "image/\(type)" }

    /// Pixel size of a PNG, JPEG or GIF.
    static func size(_ d: Data) -> (width: Int, height: Int)? {
        let v = ByteView(d)
        func be(_ at: Int) throws -> Int { try v.u8(at) << 8 | v.u8(at + 1) }
        switch type(d) {
        case "png":
            guard let w = try? be(16) << 16 | be(18), let h = try? be(20) << 16 | be(22) else { return nil }
            return (w, h)
        case "gif":
            guard let w = try? v.u16(6), let h = try? v.u16(8) else { return nil }
            return (w, h)
        case "jpg":
            var i = 2
            while i + 9 < d.count {
                guard let mark = try? v.u8(i), mark == 0xFF, let kind = try? v.u8(i + 1), let length = try? be(i + 2) else { return nil }
                if kind == 0xFF { i += 1; continue }
                if (0xC0...0xCF).contains(kind), kind != 0xC4, kind != 0xC8, kind != 0xCC {
                    guard let h = try? be(i + 5), let w = try? be(i + 7) else { return nil }
                    return (w, h)
                }
                i += 2 + length
            }
            return nil
        default: return nil
        }
    }

    /// The picture itself, or the best one hidden in a metafile. Nil if there is nothing to show.
    static func usable(_ d: Data) -> (data: Data, type: String)? {
        if let t = type(d) { return (d, t) }
        // EMZ and WMZ are gzipped metafiles.
        if d.hasPrefix([0x1F, 0x8B, 8, 0]), d.count > 18, let inner = try? Deflate.inflate(d.subdata(in: (d.startIndex + 10)..<(d.endIndex - 8)), limit: 64 << 20) { return usable(inner) }
        guard d.count > 88 else { return nil }
        let isEMF = d.hasPrefix([1, 0, 0, 0]), isWMF = d.hasPrefix([0xD7, 0xCD, 0xC6, 0x9A])
        if let drawing = Metafile.svg(d) { return (drawing, "svg") }
        guard isEMF || isWMF else { return nil }
        for (mark, t) in [([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] as [UInt8], "png"), ([0xFF, 0xD8, 0xFF], "jpg")] {
            if let r = d.range(of: Data(mark)) { return (d.subdata(in: r.lowerBound..<d.endIndex), t) }
        }
        return isEMF ? bitmap(inEMF: ByteView(d)).map { ($0, "bmp") } : nil
    }
    /// The largest bitmap drawn by an enhanced metafile, wrapped as a BMP file.
    private static func bitmap(inEMF v: ByteView) -> Data? {
        var at = 0, best: Data?
        for _ in 0..<100_000 {
            guard let kind = try? v.u32(at), let size = try? v.u32(at + 4), size >= 8, kind != 14 else { break }
            // STRETCHDIBITS, BITBLT and STRETCHBLT keep the header and pixel offsets in different places.
            let fields = kind == 81 ? 48 : kind == 76 || kind == 77 ? 84 : 0
            if fields > 0, let headerAt = try? v.u32(at + fields), let headerSize = try? v.u32(at + fields + 4), let bitsAt = try? v.u32(at + fields + 8), let bitsSize = try? v.u32(at + fields + 12),
               headerSize >= 40, bitsSize > 0, let header = try? v.bytes(at + headerAt, headerSize), let bits = try? v.bytes(at + bitsAt, bitsSize), bits.count > (best?.count ?? 0) {
                var file = Data([0x42, 0x4D])
                file.append32(14 + headerSize + bitsSize); file.append32(0); file.append32(14 + headerSize)
                file.append(header); file.append(bits)
                best = file
            }
            at += size
        }
        return best
    }
}

/// Rough widths, for deciding whether something fits. Close to Calibri and Helvetica.
enum TextWidth {
    static func of(_ s: String, size: Double, bold: Bool = false) -> Double {
        var w = 0.0
        for u in s.unicodeScalars {
            switch u.value {
            case 0x20, 0x21, 0x2C, 0x2E, 0x3A, 0x3B, 0x69, 0x6A, 0x6C, 0x49, 0x27, 0x7C: w += 0.27
            case 0x28, 0x29, 0x2D, 0x2F, 0x66, 0x72, 0x74, 0x5B, 0x5D: w += 0.35
            case 0x57, 0x4D, 0x6D, 0x77, 0x40, 0x25: w += 0.85
            case 0x41...0x5A: w += 0.64
            case 0x1100...0x11FF, 0x2E80...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFF60, 0x1F300...0x3FFFF: w += 1
            case 0x300...0x36F, 0x200B...0x200F: break
            default: w += 0.53
            }
        }
        return w * size * (bold ? 1.06 : 1)
    }
}
