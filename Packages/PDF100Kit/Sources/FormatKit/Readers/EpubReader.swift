import Foundation

/// EPUB 2 and 3 books as one page, chapter after chapter.
public enum EpubReader {
    /// Together the chapters of a book stay below this. The longest novels have about 5 MB.
    static let textLimit = 96 << 20

    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        let zip: ZipReader
        do { zip = try ZipReader(data) } catch let e as FormatError where e.reason == .damaged { throw FormatError.damaged(name) }
        return try EpubBook(zip, name).bundle()
    }
}

private final class EpubBook {
    private struct Item { var path, type: String; var properties: Set<String> }
    private let zip: ZipReader, name: String
    private var items: [String: Item] = [:], spine: [(item: Item, isFixed: Bool)] = []
    private var title = "", language = "", identifier = "", direction = ""
    /// How each encrypted file was changed. Only fonts can be read again.
    private var hidden: [String: String] = [:]
    private var files = Resources(), fonts: [String: String] = [:], fontFiles: [String: Data] = [:]
    private var sheets: [String: (scope: String, names: Set<String>)] = [:], css = ""

    init(_ zip: ZipReader, _ name: String) throws {
        self.zip = zip; self.name = name
        let container = zip.optional("META-INF/container.xml").flatMap { try? XNode.parse($0) }
        let listed = container?.findAll("rootfile").first { ($0["media-type"] ?? "").contains("oebps") || $0["full-path"]?.lowercased().hasSuffix(".opf") == true }?["full-path"]
        guard let path = listed.map({ OfficePackage.resolve($0, from: "") }) ?? zip.paths.first(where: { $0.lowercased().hasSuffix(".opf") }) else { throw FormatError.damaged(name) }
        if let x = zip.optional("META-INF/encryption.xml").flatMap({ try? XNode.parse($0) }) {
            for e in x.findAll("EncryptedData") {
                guard let uri = e.find("CipherReference")?["URI"] else { continue }
                hidden[OfficePackage.resolve(uri.removingPercentEncoding ?? uri, from: "")] = e.find("EncryptionMethod")?["Algorithm"] ?? "unknown"
            }
        }
        let folder = OfficePackage.folder(path)
        if hidden[path] != nil { throw FormatError(.protected, "\(name.isEmpty ? "The book" : name) has copy protection, so only its own reading app can open it.") }
        guard let book = zip.optional(path).flatMap({ try? XNode.parse($0) }) else { throw FormatError.damaged(name) }
        let meta = book.first("metadata")
        title = (meta?.find("title")?.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        language = (meta?.find("language")?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = meta?.findAll("identifier") ?? []
        identifier = (ids.first { $0["id"] != nil && $0["id"] == book["unique-identifier"] } ?? ids.first)?.string ?? ""
        var isFixed = false
        for m in meta?.findAll("meta") ?? [] {
            if m["property"] == "rendition:layout" { isFixed = m.string.contains("pre-paginated") }
            if m["name"] == "fixed-layout", m["content"] == "true" { isFixed = true }
        }
        for i in book.first("manifest")?.all("item") ?? [] {
            guard let id = i["id"], let href = i["href"] else { continue }
            let clean = String(href.prefix { $0 != "#" })
            items[id] = Item(path: OfficePackage.resolve(clean.removingPercentEncoding ?? clean, from: folder), type: (i["media-type"] ?? "").lowercased(), properties: Set((i["properties"] ?? "").split(separator: " ").map(String.init)))
        }
        let order = book.first("spine")
        direction = order?["page-progression-direction"] ?? ""
        for r in (order?.all("itemref") ?? []).prefix(20_000) {
            guard let id = r["idref"], let item = items[id] else { continue }
            let own = r["properties"] ?? ""
            spine.append((item, own.contains("layout-reflowable") ? false : own.contains("layout-pre-paginated") || isFixed))
        }
        if spine.isEmpty { spine = items.values.filter { $0.type.contains("html") }.sorted { $0.path < $1.path }.map { ($0, isFixed) } }
        guard !spine.isEmpty else { throw FormatError.damaged(name) }
        if spine.contains(where: { hidden[$0.item.path] != nil }) || zip.paths.contains("META-INF/rights.xml") && spine.allSatisfy({ zip.optional($0.item.path) == nil }) {
            throw FormatError(.protected, "\(name.isEmpty ? "The book" : name) has copy protection, so only its own reading app can open it.")
        }
    }

    func bundle() throws -> HTMLBundle {
        var body = "", size: (width: Double, height: Double)?, chapters: [String: Int] = [:], shown = 0, missing: Set<String> = []
        for (n, s) in spine.enumerated() where chapters[s.item.path] == nil { chapters[s.item.path] = n }
        // Pages of a fixed size only work if the whole book has them.
        let isFixed = spine.allSatisfy(\.isFixed)
        for (n, entry) in spine.enumerated() where chapters[entry.item.path] == n {
            let path = entry.item.path, folder = OfficePackage.folder(path)
            guard let data = zip.optional(path) else { missing.insert(path); continue }
            if entry.item.type.hasPrefix("image/") || Picture.type(data) != nil && !entry.item.type.contains("html") {
                guard let src = files.add(path, { data }) else { missing.insert(path); continue }
                let page = Picture.size(data).map { (Double($0.width), Double($0.height)) } ?? size ?? (600, 800)
                if isFixed { body += sheet(n, page, &size, "class=\"bk-p\"", "<img src=\"\(src)\" style=\"width:100%;height:100%;object-fit:contain\">") } else { body += "<div id=\"c\(n)\" class=\"bk-c\"><img src=\"\(src)\"></div>\n" }
                shown += 1; continue
            }
            var cleaner = HTMLCleaner()
            cleaner.isXML = true
            cleaner.idPrefix = "c\(n)-"
            let text = source(data)
            // The head has to be known before the names in the body can be judged.
            var probe = HTMLCleaner()
            _ = probe.clean(String(text[..<(text.range(of: "</head", options: .caseInsensitive)?.lowerBound ?? text.startIndex)]))
            let look = self.look(probe.styleLinks.map { OfficePackage.resolve(HTMLPath.clean($0), from: folder) }, probe.styles, folder)
            cleaner.styledNames = look.names
            cleaner.picture = { [unowned self] in self.file($0, folder) }
            cleaner.link = { address in
                if address.contains(":"), let l = HTML.link(address) { return l }
                guard !address.contains(":") else { return nil }
                let parts = address.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let to = parts[0].isEmpty ? n : chapters[OfficePackage.resolve(parts[0].removingPercentEncoding ?? parts[0], from: folder)]
                return to.map { "#c\($0)" + (parts.count > 1 && !parts[1].isEmpty ? "-" + parts[1] : "") }
            }
            var inner = cleaner.clean(text)
            // Covers are often a drawing that only holds the picture. As a picture it keeps to the page.
            if !isFixed { inner = inner.replacingOccurrences(of: "<svg[^>]*>\\s*(?:<g>\\s*)?<image xlink:href=(\"[^\"]*\")[^>]*></image>\\s*(?:</g>\\s*)?</svg>", with: "<img src=$1 style=\"width:100%\">", options: .regularExpression) }
            if title.isEmpty { title = cleaner.title }
            var classes = "\(isFixed ? "bk-p" : "bk-c") \(look.scope)", others = ""
            for a in cleaner.bodyAttributes {
                if a.name == "class" { classes += " " + a.value } else if a.name == "data-i" || a.name == "dir" || a.name == "style" && !isFixed { others += " \(a.name)=\"\(HTML.escape(a.value))\"" }
            }
            if !cleaner.language.isEmpty, cleaner.language != language { others += " lang=\"\(HTML.escape(cleaner.language))\"" }
            if isFixed {
                body += sheet(n, EpubBook.viewport(cleaner.viewport) ?? EpubBook.viewBox(text) ?? size ?? (600, 800), &size, "class=\"\(HTML.escape(classes))\"\(others)", inner, style: cleaner.bodyAttributes.first { $0.name == "style" }?.value ?? "")
            } else {
                let id = cleaner.bodyAttributes.first { $0.name == "id" }.map { "<a id=\"\(HTML.escape($0.value))\"></a>" } ?? ""
                body += "<div id=\"c\(n)\" class=\"\(HTML.escape(classes))\"\(others)>\(id)\(inner)</div>\n"
            }
            shown += 1
            guard body.utf8.count < EpubReader.textLimit else { throw FormatError(.tooLarge, "\(name.isEmpty ? "The book" : name) is too long to lay out.") }
        }
        guard shown > 0 else { throw FormatError.damaged(name) }
        let shape = isFixed ? "html,body{margin:0;padding:0}.bk-o{overflow:hidden;position:relative;break-after:page;page-break-after:always;break-inside:avoid}.bk-p{position:relative;overflow:hidden;transform-origin:0 0;margin:0}\n" : """
        body{font-family:Georgia,"Times New Roman",serif;line-height:1.45}
        .bk-c{break-before:page;page-break-before:always}.bk-c:first-child{break-before:auto;page-break-before:auto}
        h1,h2,h3,h4,h5,h6{break-after:avoid;page-break-after:avoid;line-height:1.25}p{orphans:2;widows:2}
        img,svg{max-width:100%;break-inside:avoid;page-break-inside:avoid}img{height:auto;max-height:92vh;object-fit:contain}a{color:inherit}pre{white-space:pre-wrap}

        """
        let lost = missing.isEmpty ? [] : [missing.count == 1 ? "1 chapter couldn't be read and is missing." : "\(missing.count) chapters couldn't be read and are missing."]
        let all = files.files.merging(fontFiles) { a, _ in a }
        // Japanese books also turn their pages to the right, so the letters decide.
        let html = HTML.document(title: title.isEmpty ? (name as NSString).deletingPathExtension : title, language: language, direction: direction == "rtl" ? HTML.direction(Entities.plain(String(body.prefix(200_000)))) : "", css: shape + css, body: body)
        return HTMLBundle(html: html, resources: all, title: title.isEmpty ? (name as NSString).deletingPathExtension : title, pageSize: isFixed ? size.map { ($0.width * 0.75, $0.height * 0.75) } : nil, notes: lost + zip.damageNotes(except: missing))
    }

    /// One page of a book with fixed pages. All of them get the size of the first, as a PDF of slides has one size.
    private func sheet(_ n: Int, _ page: (Double, Double), _ size: inout (width: Double, height: Double)?, _ attributes: String, _ inner: String, style: String = "") -> String {
        let all = size ?? (page.0, page.1)
        size = all
        let scale = min(all.width / page.0, all.height / page.1), left = (all.width - page.0 * scale) / 2, top = (all.height - page.1 * scale) / 2
        let move = abs(scale - 1) < 0.001 && left < 0.5 && top < 0.5 ? "" : "transform:translate(\(HTML.n(left))px,\(HTML.n(top))px) scale(\(String(format: "%.4f", scale)));"
        return "<div id=\"c\(n)\" class=\"bk-o\" style=\"width:\(HTML.n(all.width))px;height:\(HTML.n(all.height))px\"><div \(attributes) style=\"\(HTML.escape(style.isEmpty ? "" : style + ";"))width:\(HTML.n(page.0))px;height:\(HTML.n(page.1))px;\(move)\">\(inner)</div></div>\n"
    }
    private static func viewport(_ s: String) -> (Double, Double)? {
        var w = 0.0, h = 0.0
        for part in s.split(whereSeparator: { ",;".contains($0) }) {
            let p = part.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard p.count == 2, let v = Double(p[1].replacingOccurrences(of: "px", with: "")) else { continue }
            if p[0] == "width" { w = v } else if p[0] == "height" { h = v }
        }
        return usable(w, h)
    }
    private static func viewBox(_ text: String) -> (Double, Double)? {
        guard let r = text.range(of: "viewBox=[\"'][^\"']*", options: .regularExpression) else { return nil }
        let v = text[r].dropFirst(9).split(whereSeparator: { " ,".contains($0) }).compactMap { Double($0) }
        return v.count == 4 ? usable(v[2], v[3]) : nil
    }
    private static func usable(_ w: Double, _ h: Double) -> (Double, Double)? { w >= 20 && h >= 20 && w <= 20_000 && h <= 20_000 && w / h < 20 && h / w < 20 ? (w, h) : nil }

    private func source(_ data: Data) -> String {
        if data.prefix(4).contains(0) || data.hasPrefix([0xEF, 0xBB, 0xBF]) || data.hasPrefix([0xFF, 0xFE]) || data.hasPrefix([0xFE, 0xFF]) { return TextDecoding.string(data) }
        let head = String(decoding: data.prefix(200), as: UTF8.self)
        guard let r = head.range(of: "encoding=[\"'][^\"']+", options: .regularExpression) else { return TextDecoding.string(data) }
        return TextDecoding.string(data, charset: String(head[r].dropFirst(10)))
    }

    // MARK: Files and styles

    private func file(_ address: String, _ folder: String) -> String? {
        if address.hasPrefix("data:") { return files.add(address) { HTMLPath.data(address) } }
        guard !address.contains("://"), !address.hasPrefix("//") else { return nil }
        let path = OfficePackage.resolve(HTMLPath.clean(address), from: folder)
        guard hidden[path] == nil else { return nil }
        return files.add(path) { self.zip.optional(path) }
    }

    /// The styles of a chapter. Chapters with the same style sheets share them.
    private func look(_ links: [String], _ own: [String], _ folder: String) -> (scope: String, names: Set<String>) {
        let key = links.joined(separator: "\n") + "\u{0}" + own.joined(separator: "\n") + (own.isEmpty ? "" : "\u{0}" + folder)
        if let known = sheets[key] { return known }
        let scope = "bk-s\(sheets.count)"
        var names: Set<String> = [], text = ""
        func add(_ sheet: String, _ from: String, _ depth: Int) {
            names.formUnion(StyleSheet.names(sheet))
            // Imports come first and look from their own folder.
            var imports = ""
            let main = StyleSheet.scoped(sheet, scope: "." + scope, url: { self.asset($0, from) }) { address in
                let path = OfficePackage.resolve(HTMLPath.clean(address), from: from)
                if depth < 6, let d = self.zip.optional(path) {
                    let before = text
                    text = ""
                    add(TextDecoding.string(d), OfficePackage.folder(path), depth + 1)
                    imports += text; text = before
                }
                return nil
            }
            text += imports + main
        }
        for l in links.prefix(50) { if let d = zip.optional(l) { add(TextDecoding.string(d), OfficePackage.folder(l), 0) } }
        for s in own { add(s, folder, 0) }
        if css.utf8.count + text.utf8.count < 24 << 20 { css += text }
        sheets[key] = (scope, names)
        return (scope, names)
    }

    /// A picture or a font that a style sheet refers to.
    private func asset(_ address: String, _ folder: String) -> String? {
        if address.hasPrefix("data:"), let d = HTMLPath.data(address), let type = EpubBook.fontType(d) { return font(address, d, type) }
        guard !address.contains("://"), !address.hasPrefix("//") else { return nil }
        let path = OfficePackage.resolve(HTMLPath.clean(address), from: folder)
        if let known = fonts[path] { return known.isEmpty ? nil : known }
        if let way = hidden[path] {
            fonts[path] = ""
            guard var d = zip.optional(path) else { return nil }
            let key: [UInt8], length: Int
            if way.contains("idpf.org") { key = SHA1.hash(identifier.filter { !" \t\r\n".contains($0) && $0 != "\r\n" }); length = 1040 } else if way.contains("ns.adobe.com") {
                let hex = Array(identifier.lowercased().replacingOccurrences(of: "urn:uuid:", with: "").filter(\.isHexDigit))
                guard hex.count == 32 else { return nil }
                key = stride(from: 0, to: 32, by: 2).compactMap { UInt8(String(hex[$0...($0 + 1)]), radix: 16) }; length = 1024
            } else { return nil }
            guard !key.isEmpty else { return nil }
            var b = Array(d)
            for i in 0..<min(length, b.count) { b[i] ^= key[i % key.count] }
            d = Data(b)
            return EpubBook.fontType(d).map { font(path, d, $0) }
        }
        if let d = zip.optional(path), let type = EpubBook.fontType(d) { return font(path, d, type) }
        return file(address, folder)
    }
    private func font(_ key: String, _ d: Data, _ type: String) -> String {
        if let known = fonts[key], !known.isEmpty { return known }
        let path = "fonts/\(fontFiles.count + 1).\(type)"
        fontFiles[path] = d; fonts[key] = path
        return path
    }
    private static func fontType(_ d: Data) -> String? {
        if d.hasPrefix([0, 1, 0, 0]) || d.hasPrefix([0x74, 0x72, 0x75, 0x65]) { return "ttf" }
        if d.hasPrefix([0x4F, 0x54, 0x54, 0x4F]) { return "otf" }
        if d.hasPrefix([0x77, 0x4F, 0x46, 0x46]) { return "woff" }
        if d.hasPrefix([0x77, 0x4F, 0x46, 0x32]) { return "woff2" }
        return nil
    }
}

/// Addresses inside of pages.
enum HTMLPath {
    /// The path without percent signs, question and anchor.
    static func clean(_ s: String) -> String { let p = String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "#" && $0 != "?" }); return p.removingPercentEncoding ?? p }
    static func data(_ s: String) -> Data? {
        guard s.hasPrefix("data:"), let comma = s.firstIndex(of: ",") else { return nil }
        let rest = String(s[s.index(after: comma)...])
        if s[..<comma].lowercased().hasSuffix("base64") { return Data(base64Encoded: rest.removingPercentEncoding ?? rest, options: .ignoreUnknownCharacters) }
        return (rest.removingPercentEncoding ?? rest).data(using: .utf8)
    }
}

/// Books hide their fonts with a key made from the book's number. This is no protection of any kind.
enum SHA1 {
    static func hash(_ text: String) -> [UInt8] {
        var b = Array(text.utf8)
        let bits = UInt64(b.count) * 8
        b.append(0x80)
        while b.count % 64 != 56 { b.append(0) }
        for i in (0..<8).reversed() { b.append(UInt8(truncatingIfNeeded: bits >> UInt64(8 * i))) }
        var h: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476, 0xC3D2_E1F0]
        func turn(_ x: UInt32, _ n: UInt32) -> UInt32 { x << n | x >> (32 - n) }
        for start in stride(from: 0, to: b.count, by: 64) {
            var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(b[start + i * 4 + $1]) } }
            for i in 16..<80 { w.append(turn(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)) }
            var v = h
            for i in 0..<80 {
                let f: UInt32, k: UInt32
                switch i {
                case 0..<20: f = v[1] & v[2] | ~v[1] & v[3]; k = 0x5A82_7999
                case 20..<40: f = v[1] ^ v[2] ^ v[3]; k = 0x6ED9_EBA1
                case 40..<60: f = v[1] & v[2] | v[1] & v[3] | v[2] & v[3]; k = 0x8F1B_BCDC
                default: f = v[1] ^ v[2] ^ v[3]; k = 0xCA62_C1D6
                }
                v = [turn(v[0], 5) &+ f &+ v[4] &+ k &+ w[i], v[0], turn(v[1], 30), v[2], v[3]]
            }
            for i in 0..<5 { h[i] = h[i] &+ v[i] }
        }
        return h.flatMap { x in (0..<4).reversed().map { UInt8(truncatingIfNeeded: x >> UInt32(8 * $0)) } }
    }
}
