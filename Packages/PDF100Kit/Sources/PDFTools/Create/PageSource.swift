import FormatKit
import Foundation

/// Turns saved web pages into self-contained bundles and makes any HTML ready for paper.
enum PageSource {
    // MARK: Reading files

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// HTML bytes as text, using the encoding the page names.
    static func decode(_ data: Data) -> String { named(data) ?? TextDecoding.string(data) }
    /// Nil if the page names no encoding, or the wrong one.
    private static func named(_ data: Data) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) || data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return nil }
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        if let name = first(#"charset\s*=\s*["']?\s*([A-Za-z0-9_\-:.]+)"#, in: head)?.lowercased(), let encoding = encoding(named: name), let text = String(data: data, encoding: encoding) { return text }
        return nil
    }
    static func encoding(named name: String) -> String.Encoding? {
        switch name {
        // Pages that claim Latin 1 mean the Windows variant. Every browser reads them so.
        case "utf-8", "utf8": return .utf8
        case "iso-8859-1", "latin1", "us-ascii", "windows-1252", "cp1252": return .windowsCP1252
        case "windows-1250": return .windowsCP1250
        case "windows-1251", "cp1251": return .windowsCP1251
        case "windows-1253": return .windowsCP1253
        case "windows-1254", "iso-8859-9": return .windowsCP1254
        case "iso-8859-2": return .isoLatin2
        case "shift_jis", "shift-jis", "sjis", "x-sjis": return .shiftJIS
        case "euc-jp": return .japaneseEUC
        case "iso-2022-jp": return .iso2022JP
        default:
            #if canImport(Darwin)
            let found = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard found != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(found))
            #else
            return nil
            #endif
        }
    }

    /// A page saved from a browser, with the pictures and styles saved next to it.
    static func savedPage(_ url: URL) throws -> HTMLBundle {
        let data = try Data(contentsOf: url)
        if data.starts(with: Data("bplist".utf8)) || url.pathExtension.lowercased() == "webarchive" { return try webArchive(data) }
        let html = decode(data)
        let folder = url.deletingLastPathComponent()
        var resources: [String: Data] = [:]
        var budget = 300_000_000
        func collect(_ references: [String], under path: String) {
            for reference in references where budget > 0 {
                guard let local = localPath(reference), let key = inside(path.isEmpty ? local : path + "/" + local), key != url.lastPathComponent, resources[key] == nil else { continue }
                let file = folder.appendingPathComponent(key)
                guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size < budget, let bytes = try? Data(contentsOf: file) else { continue }
                budget -= size
                resources[key] = bytes
                if file.pathExtension.lowercased() == "css" { collect(styleReferences(decode(bytes)), under: (key as NSString).deletingLastPathComponent) }
            }
        }
        collect(references(html) + styleReferences(html), under: "")
        return HTMLBundle(html: html, resources: resources, title: title(of: html), notes: named(data) == nil ? [TextDecoding.note(data)].compactMap { $0 } : [])
    }

    /// The path without "." and "..", or nil if it leads out of the folder it starts in.
    static func inside(_ path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part != ".." { parts.append(part) } else if parts.popLast() == nil { return nil }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    /// The path of a reference that points to a file beside the page, or nil for anything else.
    private static func localPath(_ reference: String) -> String? {
        let text = unescape(reference).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("#"), !text.hasPrefix("/"), first(#"^([A-Za-z][A-Za-z0-9+.\-]*:)"#, in: text) == nil else { return nil }
        let path = String(text.prefix { $0 != "?" && $0 != "#" })
        let plain = path.removingPercentEncoding ?? path
        return plain.hasPrefix("./") ? String(plain.dropFirst(2)) : plain
    }
    private static func unescape(_ s: String) -> String { s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'") }

    static func title(of html: String) -> String {
        guard let raw = first(#"<title\b[^>]*>([^<]*)</title"#, in: String(html.prefix(200_000))) else { return "" }
        return unescape(raw).replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Web archives

    /// Safari's web archives hold a page and everything it loaded, by web address. This stores the parts as files and points the page at them.
    static func webArchive(_ data: Data) throws -> HTMLBundle {
        guard let archive = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let main = archive["WebMainResource"] as? [String: Any], let body = main["WebResourceData"] as? Data else {
            throw FormatError(.damaged, "The web archive has no page in it.")
        }
        struct Part { var data: Data; var type: String; var url: String; var encoding: String }
        func part(_ d: [String: Any]) -> Part? {
            guard let data = d["WebResourceData"] as? Data else { return nil }
            return Part(data: data, type: (d["WebResourceMIMEType"] as? String ?? "").lowercased(), url: d["WebResourceURL"] as? String ?? "", encoding: (d["WebResourceTextEncodingName"] as? String ?? "").lowercased())
        }
        var parts: [Part] = []
        func gather(_ archive: [String: Any], depth: Int) {
            for item in archive["WebSubresources"] as? [[String: Any]] ?? [] { if let p = part(item) { parts.append(p) } }
            guard depth < 8 else { return }
            for frame in archive["WebSubframeArchives"] as? [[String: Any]] ?? [] {
                if let m = frame["WebMainResource"] as? [String: Any], let p = part(m) { parts.append(p) }
                gather(frame, depth: depth + 1)
            }
        }
        gather(archive, depth: 0)
        func key(_ url: String) -> String { String(url.prefix { $0 != "#" }) }
        var names: [String: String] = [:]
        for (n, p) in parts.enumerated() where names[key(p.url)] == nil { names[key(p.url)] = "\(n).\(fileExtension(p.type, p.url))" }
        func text(_ data: Data, _ encoding: String) -> String {
            if let e = self.encoding(named: encoding), let s = String(data: data, encoding: e) { return s }
            return decode(data)
        }
        func rewrite(_ source: String, base: String, folder: String) -> String {
            let baseURL = URL(string: base)
            func local(_ reference: String) -> String? {
                let raw = unescape(reference).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let full = URL(string: raw, relativeTo: baseURL)?.absoluteString else { return nil }
                return names[key(full)].map { folder + $0 }
            }
            var out = replace(#"(\s(?:src|href|poster|data|background|xlink:href)\s*=\s*)(?:"([^"]*)"|'([^']*)')"#, in: source) { groups in
                let value = groups[2].isEmpty ? groups[3] : groups[2]
                return local(value).map { "\(groups[1])\"\($0)\"" }
            }
            out = replace(#"\ssrcset\s*=\s*(?:"([^"]*)"|'([^']*)')"#, in: out) { groups in
                let list = (groups[1].isEmpty ? groups[2] : groups[1]).components(separatedBy: ", ").compactMap { item -> String? in
                    let pieces = item.split(separator: " ", maxSplits: 1).map(String.init)
                    guard let address = pieces.first, let found = local(address) else { return nil }
                    return ([found] + pieces.dropFirst()).joined(separator: " ")
                }
                return list.isEmpty ? " " : " srcset=\"\(list.joined(separator: ", "))\""
            }
            return replace(#"url\(\s*(?:"([^"]*)"|'([^']*)'|([^)"']*))\s*\)"#, in: out) { groups in
                local(groups[1] + groups[2] + groups[3]).map { "url(\($0))" }
            }
        }
        var resources: [String: Data] = [:]
        for p in parts {
            guard let name = names[key(p.url)], resources["parts/" + name] == nil else { continue }
            if p.type == "text/css" { resources["parts/" + name] = Data(("@charset \"utf-8\";\n" + rewrite(text(p.data, p.encoding), base: p.url, folder: "")).utf8) }
            else if p.type.contains("html") { resources["parts/" + name] = Data([0xEF, 0xBB, 0xBF]) + Data(clean(rewrite(text(p.data, p.encoding), base: p.url, folder: "")).utf8) }
            else { resources["parts/" + name] = p.data }
        }
        let source = text(body, main["WebResourceTextEncodingName"] as? String ?? "")
        let html = rewrite(source, base: main["WebResourceURL"] as? String ?? "", folder: "parts/")
        return HTMLBundle(html: html, resources: resources, title: title(of: source))
    }
    private static func fileExtension(_ type: String, _ url: String) -> String {
        switch type {
        case "text/css": return "css"
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        case "image/avif": return "avif"
        case "font/woff2", "application/font-woff2": return "woff2"
        default:
            if type.contains("html") { return "html" }
            let ext = (URL(string: url)?.pathExtension ?? "").filter { $0.isLetter || $0.isNumber }
            return ext.isEmpty || ext.count > 6 ? "bin" : ext
        }
    }

    // MARK: Getting ready for paper

    /// Takes out scripts, redirects and anything that would make the page reach for the internet by itself.
    static func clean(_ html: String) -> String {
        var out = html
        if out.prefix(2000).range(of: "http://www.w3.org/1999/xhtml") != nil || out.hasPrefix("<?xml") {
            // Read as HTML, an empty <title/> or <script/> would swallow the rest of the page.
            out = replace(#"<(title|script|style|a|p|div|span|iframe|textarea|td|th|li|em|strong|b|i)((?:\s[^<>]*?)?)\s*/>"#, in: out) { "<\($0[1])\($0[2])></\($0[1])>" }
        }
        out = replace(#"<script\b[^>]*>.*?</script\s*>"#, in: out) { _ in "" }
        out = replace(#"<base\b[^>]*>"#, in: out) { _ in "" }
        out = replace(#"<meta\b[^>]*(?:http-equiv\s*=\s*["']?\s*(?:refresh|content-security-policy)|name\s*=\s*["']?\s*viewport|charset\s*=)[^>]*>"#, in: out) { _ in "" }
        return replace(#"<link\b[^>]*\brel\s*=\s*["']?[^"'>]*(?:preload|prefetch|preconnect|icon|manifest|alternate|prerender)[^>]*>"#, in: out) { _ in "" }
    }

    /// True if the page shows pictures or styles that live on the internet.
    static func needsInternet(_ html: String) -> Bool {
        first(#"(<(?:img|image|source|video|audio|embed|iframe|input|link|object)\b[^>]*?\s(?:src|srcset|poster|data|href|xlink:href)\s*=\s*["']?\s*(?:https?:)?//)"#, in: html) != nil
            || first(#"((?:url\(|@import)\s*["']?\s*(?:https?:)?//)"#, in: html) != nil
    }
    static func hasLinks(_ html: String) -> Bool { first(#"(<a\b[^>]*?\shref\s*=\s*["']?\s*(?:https?:|mailto:))"#, in: html) != nil }

    /// True if the page shows pictures that aren't in the bundle, for example because they were separate files.
    static func missesPictures(_ bundle: HTMLBundle) -> Bool {
        all(#"<img\b[^>]*?\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, in: bundle.html).contains { reference in
            guard let path = localPath(reference) else { return false }
            return bundle.resources[path] == nil && bundle.resources[unescape(reference)] == nil
        }
    }

    /// Turns what someone typed into a web address. Web pages are always loaded over a secure connection.
    static func address(_ typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = first(#"^([a-z][a-z0-9+.\-]*)://"#, in: text)?.lowercased() {
            guard scheme == "http" || scheme == "https" else { return nil }
            text = String(text.dropFirst(scheme.count + 3))
        } else if first(#"^((?:mailto|tel|file|javascript|data|about|sms):)"#, in: text) != nil { return nil }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: "https://" + text), let host = url.host, url.user == nil else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, parts.dropLast().allSatisfy({ !$0.isEmpty }), parts.last.map({ $0.count > 1 || Int($0) != nil }) == true else { return nil }
        return url
    }

    static let flowStyle = """
    html::-webkit-scrollbar,body::-webkit-scrollbar{display:none}
    html{-webkit-text-size-adjust:100%;-webkit-print-color-adjust:exact;print-color-adjust:exact}
    body{margin:0;font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:11pt;line-height:1.45}
    """
    static let paperStyle = """
    html,body{height:auto!important;overflow:visible!important}
    img,video,canvas{max-width:100%!important}
    img{height:auto}
    pre{white-space:pre-wrap!important;overflow-wrap:anywhere}
    p,li,h1,h2,h3,h4,h5,h6,dd,dt{overflow-wrap:break-word}
    h1,h2,h3,h4,h5,h6{break-after:avoid;page-break-after:avoid}
    tr,img,figure{break-inside:avoid;page-break-inside:avoid}
    thead{display:table-header-group}
    tfoot{display:table-row-group}
    p,li{orphans:2;widows:2}
    """

    /// The complete page that goes to the web view. `flow` is off for pages of a fixed size, such as slides.
    static func document(_ html: String, flow: Bool) -> String {
        let start = "<meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1, shrink-to-fit=no\">"
            + "<style>\(flow ? flowStyle : "html{-webkit-text-size-adjust:100%;-webkit-print-color-adjust:exact;print-color-adjust:exact}body{margin:0}")</style>"
        var out = clean(html)
        if let r = out.range(of: #"<head(\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) {
            out.insert(contentsOf: start, at: r.upperBound)
        } else if let r = out.range(of: #"<html\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            out.insert(contentsOf: "<head>\(start)</head>", at: r.upperBound)
        } else {
            out = "<!DOCTYPE html><html><head>\(start)</head><body>\(out)</body></html>"
        }
        guard flow else { return out }
        let style = "<style>\(paperStyle)</style>"
        if let r = out.range(of: "</head>", options: .caseInsensitive) { out.insert(contentsOf: style, at: r.lowerBound) }
        else if let r = out.range(of: #"<body\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) { out.insert(contentsOf: style, at: r.upperBound) }
        return out
    }

    /// Writes the page and its files to a new folder and returns the page.
    static func write(_ html: String, _ resources: [String: Data], to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (path, data) in resources {
            for variant in Set([path, path.removingPercentEncoding ?? path]) {
                // A path such as ../../x must not leave the folder.
                guard let local = inside(variant) else { continue }
                let file = folder.appendingPathComponent(local)
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let isPage = ["html", "htm", "xhtml"].contains(file.pathExtension.lowercased())
                try? (isPage ? Data([0xEF, 0xBB, 0xBF]) + Data(clean(decode(data)).utf8) : data).write(to: file)
            }
        }
        var name = "page.html"
        while resources[name] != nil { name = "p-" + name }
        let page = folder.appendingPathComponent(name)
        // The byte order mark settles the encoding whatever the page says about itself.
        try (Data([0xEF, 0xBB, 0xBF]) + Data(html.utf8)).write(to: page)
        return page
    }

    // MARK: Plain text and drawings

    /// Plain text as a page. Form feeds start a new page. Very long texts come back in several parts.
    static func text(_ text: String, title: String, font: String, points: Double = 10.5, partLength: Int = 1_000_000) -> [HTMLBundle] {
        let family = font == "serif" ? "'Times New Roman',Times,serif" : font == "mono" ? "Menlo,Courier,monospace" : "-apple-system,Helvetica,Arial,sans-serif"
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var parts: [String] = []
        var rest = Substring(clean)
        while !rest.isEmpty {
            guard let limit = rest.index(rest.startIndex, offsetBy: partLength, limitedBy: rest.endIndex), limit < rest.endIndex else { parts.append(String(rest)); break }
            let cut = rest[limit...].firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
            parts.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        return parts.map { part in
            let sheets = part.components(separatedBy: "\u{0C}").map { "<div class=\"t\" dir=\"auto\">\(escape(printable($0)))</div>" }.joined(separator: "<div class=\"n\"></div>")
            // Every line has a direction of its own, so English and Hebrew can share a file.
            let style = ".t{white-space:pre-wrap;unicode-bidi:plaintext;text-align:start;overflow-wrap:anywhere;tab-size:4;-webkit-tab-size:4;font-family:\(family);font-size:\(points)pt;line-height:1.45}.n{break-after:page;page-break-after:always}"
            return HTMLBundle(html: "<!DOCTYPE html><html><head><title>\(escape(title))</title><style>\(style)</style></head><body>\(sheets)</body></html>", title: title)
        }
    }
    /// Control characters have no picture and would show as boxes.
    private static func printable(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }))
    }

    /// The size a drawing asks for, in pixels, or nil if it isn't an SVG. Larger ones keep their shape and shrink to `drawingLimit`, because
    /// maps and plans use any numbers they like and a page can't be drawn at every size.
    static func drawingSize(_ svg: String) -> (width: Double, height: Double)? {
        guard let asked = askedSize(svg) else { return nil }
        guard asked.width > 0, asked.height > 0, asked.width.isFinite, asked.height.isFinite else { return (794, 1123) }
        let scale = min(1, drawingLimit / max(asked.width, asked.height))
        return scale < 1 ? (max(1, asked.width * scale), max(1, asked.height * scale)) : asked
    }
    static let drawingLimit = 14_400.0
    private static func askedSize(_ svg: String) -> (width: Double, height: Double)? {
        guard let tag = first(#"(<(?:[A-Za-z]+:)?svg\b[^>]*>)"#, in: svg) else { return nil }
        func attribute(_ name: String) -> String? { first("\\s\(name)\\s*=\\s*[\"']\\s*([^\"']*)[\"']", in: tag) }
        func length(_ text: String?) -> Double? {
            guard let text, let number = first(#"^([0-9.]+(?:[eE][-+]?[0-9]+)?)"#, in: text).flatMap(Double.init), number > 0, number.isFinite else { return nil }
            let unit = text.trimmingCharacters(in: .whitespaces).drop { $0.isNumber || ".eE+-".contains($0) }.lowercased()
            switch unit {
            case "", "px": return number
            case "pt": return number * 4 / 3
            case "pc": return number * 16
            case "in": return number * 96
            case "cm": return number * 96 / 2.54
            case "mm": return number * 96 / 25.4
            default: return nil
            }
        }
        let numbers = (attribute("viewBox") ?? "").split { $0 == " " || $0 == "," || $0.isNewline || $0 == "\t" }.compactMap { Double($0) }
        let view: (Double, Double)? = numbers.count == 4 && numbers[2] > 0 && numbers[3] > 0 ? (numbers[2], numbers[3]) : nil
        switch (length(attribute("width")), length(attribute("height")), view) {
        case let (w?, h?, _): return (w, h)
        case let (w?, nil, v?): return (w, w * v.1 / v.0)
        case let (nil, h?, v?): return (h * v.0 / v.1, h)
        case let (nil, nil, v?): return (v.0, v.1)
        default: return (794, 1123)
        }
    }

    // MARK: Regular expressions

    static func first(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
    /// Replaces each match with what `body` returns for its groups. Nil leaves the match alone. Groups that took no part are empty.
    static func replace(_ pattern: String, in text: String, _ body: ([String]) -> String?) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return text }
        let source = text as NSString
        let out = NSMutableString(capacity: source.length)
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : source.substring(with: m.range(at: $0)) }
            guard let new = body(groups) else { continue }
            out.append(source.substring(with: NSRange(location: last, length: m.range.location - last)))
            out.append(new)
            last = m.range.location + m.range.length
        }
        guard last > 0 else { return text }
        out.append(source.substring(from: last))
        return out as String
    }
    private static func all(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text) }.first.map { String(text[$0]) }
        }
    }
    private static func references(_ html: String) -> [String] {
        all(#"\s(?:src|poster|data|background)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, in: html) + all(#"<link\b[^>]*?\shref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, in: html)
    }
    private static func styleReferences(_ css: String) -> [String] {
        all(#"url\(\s*(?:"([^"]*)"|'([^']*)'|([^)"']*))\s*\)"#, in: css) + all(#"@import\s+(?:"([^"]*)"|'([^']*)')"#, in: css)
    }
}
