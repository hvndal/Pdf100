import Foundation

public enum DocxWriter {
    public static func write(_ doc: RichDocument) throws -> Data {
        var w = Builder(doc)
        return try w.build()
    }

    private struct Builder {
        let doc: RichDocument
        var links: [(id: String, target: String)] = []
        var media: [(id: String, name: String, data: Data)] = []
        var mediaIDs: [String: String] = [:]
        var pictures = 0
        var orderedLists = 0
        var breakBefore = false
        let page = Paper.size
        let margin = 72.0
        var textWidth: Double { page.width - 2 * margin }

        init(_ doc: RichDocument) { self.doc = doc }

        mutating func build() throws -> Data {
            var body = ""
            for p in doc.parts {
                switch p {
                case .list(let items):
                    if items.contains(where: \.ordered) { orderedLists += 1 }
                    for i in items { body += paragraph(i.runs, style: "ListParagraph", list: (i.ordered ? orderedLists + 1 : 1, i.level)) }
                case .block(let b): body += block(b)
                }
            }
            if body.isEmpty || body.hasSuffix("</w:tbl>") { body += "<w:p/>" }
            func twips(_ v: Double) -> Int { Int((v * 20).rounded()) }
            body += "<w:sectPr><w:pgSz w:w=\"\(twips(page.width))\" w:h=\"\(twips(page.height))\"/><w:pgMar w:top=\"\(twips(margin))\" w:right=\"\(twips(margin))\" w:bottom=\"\(twips(margin))\" w:left=\"\(twips(margin))\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr>"

            let zip = ZipWriter()
            var types = "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>"
            for (part, type) in [("document", "document.main"), ("styles", "styles"), ("numbering", "numbering"), ("settings", "settings")] {
                types += "<Override PartName=\"/word/\(part).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.\(type)+xml\"/>"
            }
            types += "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/><Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/>"
            func part(_ path: String, _ s: String) { zip.add(path, Data((OOXML.header + s).utf8)) }
            part("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\(types)</Types>")
            part("_rels/.rels", OOXML.packageLinks("word/document.xml"))
            part("word/document.xml", "<w:document xmlns:w=\"\(OOXML.w)\" xmlns:r=\"\(OOXML.r)\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"\(OOXML.a)\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><w:body>\(body)</w:body></w:document>")
            var rels = [("rIdS", "styles", "styles.xml"), ("rIdN", "numbering", "numbering.xml"), ("rIdT", "settings", "settings.xml")]
                .map { OOXML.link($0.0, $0.1, $0.2) }.joined()
            for m in media { rels += OOXML.link(m.id, "image", "media/\(m.name)") }
            for l in links { rels += OOXML.link(l.id, "hyperlink", l.target, external: true) }
            part("word/_rels/document.xml.rels", OOXML.links(rels))
            part("word/styles.xml", styles)
            part("word/numbering.xml", numbering)
            part("word/settings.xml", "<w:settings xmlns:w=\"\(OOXML.w)\"><w:zoom w:percent=\"100\"/><w:defaultTabStop w:val=\"720\"/><w:compat><w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/></w:compat></w:settings>")
            part("docProps/core.xml", OOXML.core(title: doc.title, author: doc.author, language: doc.language))
            part("docProps/app.xml", OOXML.app)
            for m in media { zip.add("word/media/\(m.name)", m.data) }
            return try zip.finish()
        }

        mutating func block(_ b: RichDocument.Block) -> String {
            switch b {
            case .heading(let level, let runs): return paragraph(runs, style: "Heading\(min(max(level, 1), 6))")
            case .paragraph(let runs, let alignment): return paragraph(runs, alignment: alignment)
            case .listItem(let runs, _, _): return paragraph(runs, style: "ListParagraph")
            case .table(let rows, let header): return table(rows, header)
            case .pageBreak: breakBefore = true; return ""
            case .image(let id, let width, let height):
                guard let data = doc.images[id], let drawing = picture(id, data, width, height) else { return "" }
                return "<w:p>\(properties())<w:r>\(drawing)</w:r></w:p>"
            }
        }

        /// Child order follows the schema, which Word insists on.
        mutating func properties(style: String? = nil, alignment: RichDocument.Alignment = .left, list: (id: Int, level: Int)? = nil, rightToLeft: Bool = false) -> String {
            var s = ""
            if let style { s += "<w:pStyle w:val=\"\(style)\"/>" }
            if breakBefore { s += "<w:pageBreakBefore/>"; breakBefore = false }
            if let list { s += "<w:numPr><w:ilvl w:val=\"\(list.level)\"/><w:numId w:val=\"\(list.id)\"/></w:numPr>" }
            if rightToLeft { s += "<w:bidi/>" }
            switch alignment {
            case .left: break
            case .center: s += "<w:jc w:val=\"center\"/>"
            // In a paragraph from right to left the right is where lines begin anyway, and Word takes "right" for the other side.
            case .right: if !rightToLeft { s += "<w:jc w:val=\"right\"/>" }
            case .justify: s += "<w:jc w:val=\"both\"/>"
            }
            return s.isEmpty ? "" : "<w:pPr>\(s)</w:pPr>"
        }
        mutating func paragraph(_ runs: [RichDocument.Run], style: String? = nil, alignment: RichDocument.Alignment = .left, list: (id: Int, level: Int)? = nil) -> String {
            let rtl = RichDocument.isRightToLeft(runs)
            return "<w:p>" + properties(style: style, alignment: alignment, list: list, rightToLeft: rtl) + self.runs(runs, rightToLeft: rtl) + "</w:p>"
        }

        mutating func runs(_ runs: [RichDocument.Run], rightToLeft: Bool) -> String {
            var out = ""
            for r in runs.merged {
                var p = ""
                let target = r.target
                if target != nil { p += "<w:rStyle w:val=\"Hyperlink\"/>" }
                if let f = r.font, !f.isEmpty { let n = xml(f); p += "<w:rFonts w:ascii=\"\(n)\" w:hAnsi=\"\(n)\" w:cs=\"\(n)\"/>" }
                if r.bold { p += "<w:b/><w:bCs/>" }
                if r.italic { p += "<w:i/><w:iCs/>" }
                if let c = r.hexColor, target == nil { p += "<w:color w:val=\"\(c)\"/>" }
                if let s = r.size, s.isFinite { let half = Int((min(max(s, 1), 1638) * 2).rounded()); p += "<w:sz w:val=\"\(half)\"/><w:szCs w:val=\"\(half)\"/>" }
                if r.underline { p += "<w:u w:val=\"single\"/>" }
                var run = ""
                for part in RichDocument.directions(r.text, base: rightToLeft) {
                    var text = "", first = true
                    for line in part.text.split(separator: "\n", omittingEmptySubsequences: false) {
                        if !first { text += "<w:br/>" }
                        first = false
                        for (i, piece) in line.split(separator: "\t", omittingEmptySubsequences: false).enumerated() {
                            if i > 0 { text += "<w:tab/>" }
                            if !piece.isEmpty { text += "<w:t xml:space=\"preserve\">\(xml(String(piece)))</w:t>" }
                        }
                    }
                    let style = p + (part.rightToLeft ? "<w:rtl/>" : "")
                    run += "<w:r>\(style.isEmpty ? "" : "<w:rPr>\(style)</w:rPr>")\(text)</w:r>"
                }
                if let target {
                    let id = links.first { $0.target == target }?.id ?? "rIdL\(links.count + 1)"
                    if !links.contains(where: { $0.id == id }) { links.append((id, target)) }
                    out += "<w:hyperlink r:id=\"\(id)\" w:history=\"1\">\(run)</w:hyperlink>"
                } else { out += run }
            }
            return out
        }

        mutating func picture(_ key: String, _ data: Data, _ width: Double, _ height: Double) -> String? {
            guard let type = Picture.type(data), type == "png" || type == "jpg" else { return nil }
            let id: String
            if let known = mediaIDs[key] { id = known } else {
                id = "rIdM\(media.count + 1)"
                media.append((id, "image\(media.count + 1).\(type)", data)); mediaIDs[key] = id
            }
            let size = RichDocument.fit(width, height, data: data, maxWidth: textWidth, maxHeight: page.height - 2 * margin - 20)
            let cx = Int((size.width * 12700).rounded()), cy = Int((size.height * 12700).rounded())
            pictures += 1
            let n = pictures
            return "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:docPr id=\"\(n)\" name=\"Picture \(n)\"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect=\"1\"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(n)\" name=\"Picture \(n)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\(id)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>"
        }

        mutating func table(_ rows: [[[RichDocument.Run]]], _ header: Bool) -> String {
            let shares = RichDocument.columnShares(rows)
            guard !shares.isEmpty else { return "" }
            let widths = shares.map { Int(($0 * textWidth * 20).rounded(.down)) }
            let mirrored = RichDocument.isRightToLeft(rows)
            var out = ""
            if breakBefore { out += "<w:p>\(properties())</w:p>" }
            out += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/>\(mirrored ? "<w:bidiVisual/>" : "")<w:tblW w:w=\"\(widths.reduce(0, +))\" w:type=\"dxa\"/><w:tblLayout w:type=\"fixed\"/><w:tblLook w:val=\"0\(header ? "420" : "400")\" w:firstRow=\"\(header ? 1 : 0)\" w:lastRow=\"0\" w:firstColumn=\"0\" w:lastColumn=\"0\" w:noHBand=\"0\" w:noVBand=\"1\"/></w:tblPr><w:tblGrid>"
            out += widths.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined() + "</w:tblGrid>"
            for (i, row) in rows.enumerated() {
                let isHeader = header && i == 0
                out += "<w:tr>" + (isHeader ? "<w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>" : "<w:trPr><w:cantSplit/></w:trPr>")
                for (c, width) in widths.enumerated() {
                    out += "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>" + (isHeader ? "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F2F2F2\"/>" : "") + "</w:tcPr>"
                    var cell = c < row.count ? row[c] : []
                    if isHeader { for k in cell.indices { cell[k].bold = true } }
                    // Figures stand on the same side as the words around them.
                    let rtl = RichDocument.isRightToLeft(cell) || mirrored && !LayoutBidi.isLTR(cell.plainText)
                    out += "<w:p><w:pPr><w:pStyle w:val=\"TableText\"/>\(rtl ? "<w:bidi/>" : "")</w:pPr>" + runs(cell, rightToLeft: rtl) + "</w:p></w:tc>"
                }
                out += "</w:tr>"
            }
            // Without a paragraph between them Word would join two tables.
            return out + "</w:tbl><w:p><w:pPr><w:pStyle w:val=\"TableText\"/></w:pPr></w:p>"
        }

        var styles: String {
            var s = "<w:styles xmlns:w=\"\(OOXML.w)\"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:cs=\"Times New Roman\"/><w:sz w:val=\"22\"/><w:szCs w:val=\"22\"/><w:lang w:val=\"\(xml(doc.language.isEmpty ? "en-US" : doc.language))\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"140\" w:line=\"264\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            s += "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            s += "<w:style w:type=\"character\" w:default=\"1\" w:styleId=\"DefaultParagraphFont\"><w:name w:val=\"Default Paragraph Font\"/><w:uiPriority w:val=\"1\"/><w:semiHidden/></w:style>"
            s += "<w:style w:type=\"table\" w:default=\"1\" w:styleId=\"TableNormal\"><w:name w:val=\"Normal Table\"/><w:uiPriority w:val=\"99\"/><w:semiHidden/><w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/><w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr></w:style>"
            for (i, size) in [40, 32, 28, 24, 22, 22].enumerated() {
                let l = i + 1
                s += "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(l)\"><w:name w:val=\"heading \(l)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:uiPriority w:val=\"9\"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before=\"\(l == 1 ? 360 : 240)\" w:after=\"100\"/><w:outlineLvl w:val=\"\(i)\"/></w:pPr><w:rPr><w:b/><w:bCs/>\(l == 6 ? "<w:i/><w:iCs/>" : "")<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr></w:style>"
            }
            s += "<w:style w:type=\"paragraph\" w:styleId=\"ListParagraph\"><w:name w:val=\"List Paragraph\"/><w:basedOn w:val=\"Normal\"/><w:uiPriority w:val=\"34\"/><w:qFormat/><w:pPr><w:spacing w:after=\"60\"/><w:ind w:left=\"720\"/></w:pPr></w:style>"
            s += "<w:style w:type=\"paragraph\" w:customStyle=\"1\" w:styleId=\"TableText\"><w:name w:val=\"Table Text\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:spacing w:before=\"40\" w:after=\"40\" w:line=\"240\" w:lineRule=\"auto\"/></w:pPr></w:style>"
            s += "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:uiPriority w:val=\"99\"/><w:rPr><w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/></w:rPr></w:style>"
            let edges = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"A6A6A6\"/>" }.joined()
            s += "<w:style w:type=\"table\" w:styleId=\"TableGrid\"><w:name w:val=\"Table Grid\"/><w:basedOn w:val=\"TableNormal\"/><w:uiPriority w:val=\"39\"/><w:tblPr><w:tblBorders>\(edges)</w:tblBorders></w:tblPr></w:style>"
            return s + "</w:styles>"
        }

        var numbering: String {
            func levels(_ make: (Int) -> (format: String, text: String, font: String)) -> String {
                (0..<9).map { l in
                    let v = make(l)
                    let font = v.font.isEmpty ? "" : "<w:rPr><w:rFonts w:ascii=\"\(v.font)\" w:hAnsi=\"\(v.font)\" w:cs=\"\(v.font)\"/></w:rPr>"
                    return "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(v.format)\"/><w:lvlText w:val=\"\(v.text)\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 * (l + 1))\" w:hanging=\"360\"/></w:pPr>\(font)</w:lvl>"
                }.joined()
            }
            var s = "<w:numbering xmlns:w=\"\(OOXML.w)\"><w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
            s += levels { l in ("bullet", ["•", "◦", "▪"][l % 3], "Arial") } + "</w:abstractNum>"
            s += "<w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"hybridMultilevel\"/>" + levels { l in (["decimal", "lowerLetter", "lowerRoman"][l % 3], "%\(l + 1).", "") } + "</w:abstractNum>"
            s += "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
            // Each list gets its own number, so it starts at 1 again.
            for i in 0..<orderedLists {
                s += "<w:num w:numId=\"\(i + 2)\"><w:abstractNumId w:val=\"1\"/>" + (0..<9).map { "<w:lvlOverride w:ilvl=\"\($0)\"><w:startOverride w:val=\"1\"/></w:lvlOverride>" }.joined() + "</w:num>"
            }
            return s + "</w:numbering>"
        }
    }
}

/// Pieces every Office file needs.
enum OOXML {
    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    static let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let a = "http://schemas.openxmlformats.org/drawingml/2006/main"
    static let p = "http://schemas.openxmlformats.org/presentationml/2006/main"
    static func link(_ id: String, _ type: String, _ target: String, external: Bool = false) -> String {
        "<Relationship Id=\"\(id)\" Type=\"\(r)/\(type)\" Target=\"\(xml(target))\"\(external ? " TargetMode=\"External\"" : "")/>"
    }
    static func links(_ body: String) -> String { "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(body)</Relationships>" }
    static func packageLinks(_ main: String) -> String {
        links(link("rId1", "officeDocument", main) + "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>" + link("rId3", "extended-properties", "docProps/app.xml"))
    }
    static func core(title: String, author: String, language: String) -> String {
        let now = timestamp()
        let creator = author.isEmpty ? "" : "<dc:creator>\(xml(author))</dc:creator>"
        let lang = language.isEmpty ? "" : "<dc:language>\(xml(language))</dc:language>"
        return "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:title>\(xml(title))</dc:title>\(creator)\(lang)<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(now)</dcterms:created><dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(now)</dcterms:modified></cp:coreProperties>"
    }
    static let app = "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>PDF 100</Application></Properties>"
    static func timestamp(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}
