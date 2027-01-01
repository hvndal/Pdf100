import Foundation

/// EPUB 3 with an EPUB 2 table of contents, so old readers work too.
public enum EpubWriter {
    private struct Chapter { var file, title: String; var body: String; var anchors: [(level: Int, id: String, title: String)] }

    public static func write(_ doc: RichDocument) throws -> Data {
        var media: [(id: String, file: String, type: String, data: Data)] = []
        var names: [String: String] = [:]
        for b in doc.blocks {
            guard case .image(let id, _, _) = b, names[id] == nil, let data = doc.images[id], let type = Picture.type(data), ["png", "jpg", "gif", "webp"].contains(type) else { continue }
            let file = "images/image\(media.count + 1).\(type)"
            names[id] = file
            media.append(("img\(media.count + 1)", file, Picture.mime(type), data))
        }
        let rtl = doc.isRightToLeft
        let flow = FlowHTML(bodySize: doc.bodySize, rightToLeft: rtl) { names[$0].map { "../" + $0 } }
        let title = doc.displayTitle, language = doc.language.isEmpty ? "en" : doc.language
        let groups = split(doc.blocks)
        var chapters: [Chapter] = []
        for blocks in groups {
            let n = chapters.count + 1
            var anchors: [(level: Int, id: String, title: String)] = []
            let body = flow.body(RichDocument.parts(blocks)) { level, runs in
                let text = runs.plainText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !text.isEmpty else { return nil }
                let id = "s\(n)-\(anchors.count + 1)"
                if level <= 3 { anchors.append((level, id, text)) }
                return id
            }
            if body.isEmpty { continue }
            let name = anchors.first?.title ?? (groups.count == 1 ? title : chapters.isEmpty ? "Beginning" : "Part \(n)")
            chapters.append(Chapter(file: "text/chapter\(n).xhtml", title: name, body: body, anchors: anchors))
        }
        if chapters.isEmpty { chapters = [Chapter(file: "text/chapter1.xhtml", title: title, body: "<p>\(xml(title))</p>", anchors: [])] }

        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        let zip = ZipWriter()
        zip.add("mimetype", Data("application/epub+zip".utf8), compress: false)
        func part(_ path: String, _ s: String) { zip.add(path, Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + s).utf8)) }
        part("META-INF/container.xml", "<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>")
        var manifest = "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/><item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/><item id=\"css\" href=\"style.css\" media-type=\"text/css\"/>"
        for (i, c) in chapters.enumerated() { manifest += "<item id=\"c\(i + 1)\" href=\"\(c.file)\" media-type=\"application/xhtml+xml\"/>" }
        for m in media { manifest += "<item id=\"\(m.id)\" href=\"\(m.file)\" media-type=\"\(m.type)\"/>" }
        let spine = chapters.indices.map { "<itemref idref=\"c\($0 + 1)\"/>" }.joined()
        let creator = doc.author.isEmpty ? "" : "<dc:creator>\(xml(doc.author))</dc:creator>"
        part("OEBPS/content.opf", "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" unique-identifier=\"id\" xml:lang=\"\(xml(language))\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:identifier id=\"id\">\(id)</dc:identifier><dc:title>\(xml(title))</dc:title><dc:language>\(xml(language))</dc:language>\(creator)<meta property=\"dcterms:modified\">\(OOXML.timestamp())</meta></metadata><manifest>\(manifest)</manifest><spine toc=\"ncx\"\(rtl ? " page-progression-direction=\"rtl\"" : "")>\(spine)</spine></package>")

        // Contents: every chapter, with the headings inside it one step in.
        var nav = "", points = "", order = 0
        func point(_ label: String, _ src: String, _ inner: String) -> String {
            order += 1
            return "<navPoint id=\"p\(order)\" playOrder=\"\(order)\"><navLabel><text>\(xml(label))</text></navLabel><content src=\"\(src)\"/>\(inner)</navPoint>"
        }
        for c in chapters {
            let inner = c.anchors.dropFirst()
            let items = inner.map { "<li><a href=\"\(c.file)#\($0.id)\">\(xml($0.title))</a></li>" }.joined()
            nav += "<li><a href=\"\(c.file)\">\(xml(c.title))</a>\(items.isEmpty ? "" : "<ol>\(items)</ol>")</li>\n"
            order += 1
            let own = order
            let sub = inner.map { point($0.title, "\(c.file)#\($0.id)", "") }.joined()
            points += "<navPoint id=\"p\(own)\" playOrder=\"\(own)\"><navLabel><text>\(xml(c.title))</text></navLabel><content src=\"\(c.file)\"/>\(sub)</navPoint>"
        }
        let depth = chapters.contains { $0.anchors.count > 1 } ? 2 : 1
        part("OEBPS/nav.xhtml", page(title: title, language: language, rightToLeft: rtl, css: "style.css", body: "<nav epub:type=\"toc\" id=\"toc\"><h1>Contents</h1><ol>\n\(nav)</ol></nav>"))
        part("OEBPS/toc.ncx", "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\" version=\"2005-1\"><head><meta name=\"dtb:uid\" content=\"\(id)\"/><meta name=\"dtb:depth\" content=\"\(depth)\"/><meta name=\"dtb:totalPageCount\" content=\"0\"/><meta name=\"dtb:maxPageNumber\" content=\"0\"/></head><docTitle><text>\(xml(title))</text></docTitle><navMap>\(points)</navMap></ncx>")
        zip.add("OEBPS/style.css", Data(css.utf8))
        for c in chapters { part("OEBPS/" + c.file, page(title: c.title, language: language, rightToLeft: rtl, css: "../style.css", body: c.body)) }
        for m in media { zip.add("OEBPS/" + m.file, m.data, compress: false) }
        return try zip.finish()
    }

    /// Starts a chapter at each level 1 or 2 heading. Long stretches without one are cut too, since readers slow down on huge files.
    private static func split(_ blocks: [RichDocument.Block]) -> [ArraySlice<RichDocument.Block>] {
        var out: [ArraySlice<RichDocument.Block>] = []
        var start = 0, weight = 0, hasText = false
        for (i, b) in blocks.enumerated() {
            var cut = false
            switch b {
            // A title followed directly by a subtitle stays together.
            case .heading(let level, _): cut = level <= 2 && hasText
            case .listItem: break
            default: cut = weight > 250_000
            }
            if cut, i > start { out.append(blocks[start..<i]); start = i; weight = 0; hasText = false }
            switch b {
            case .heading(_, let r): weight += r.plainText.utf8.count
            case .paragraph(let r, _), .listItem(let r, _, _): weight += r.plainText.utf8.count; hasText = true
            case .table(let rows, _): weight += rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.plainText.utf8.count + 20 } }; hasText = true
            case .image: hasText = true
            case .pageBreak: break
            }
        }
        if start < blocks.count { out.append(blocks[start...]) }
        return out
    }

    private static func page(title: String, language: String, rightToLeft: Bool, css: String, body: String) -> String {
        let lang = xml(language)
        return "<!DOCTYPE html>\n<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" lang=\"\(lang)\" xml:lang=\"\(lang)\"\(rightToLeft ? " dir=\"rtl\"" : "")><head><title>\(xml(title))</title><link rel=\"stylesheet\" type=\"text/css\" href=\"\(css)\"/></head>\n<body>\n\(body)\n</body></html>"
    }
    private static let css = """
    body { margin: 0 5%; line-height: 1.5; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.4em 0 0.5em; page-break-after: avoid; break-after: avoid; }
    p { margin: 0 0 0.8em; }
    figure { margin: 1em 0; text-align: center; page-break-inside: avoid; break-inside: avoid; }
    img { max-width: 100%; height: auto; }
    table { border-collapse: collapse; margin: 1em 0; }
    th, td { border: 1px solid #999; padding: 0.3em 0.5em; text-align: start; vertical-align: top; }
    li { margin: 0.2em 0; }

    """
}
