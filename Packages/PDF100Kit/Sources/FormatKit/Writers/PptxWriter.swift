import Foundation

public enum PptxWriter {
    /// One slide per item: the picture fills the background and each box is an ordinary, editable text box.
    /// A presentation has one slide size, so slides of another size are scaled to fit and centered.
    public static func write(_ slides: [SlideContent], title: String) throws -> Data {
        let zip = ZipWriter()
        try write(slides, title: title, picture: { slides[$0].background }, add: { zip.add($0, $1) })
        return try zip.finish()
    }

    /// The same for presentations that are too large to hold: `picture` makes the background of one slide when its turn comes, and `add` takes each finished part of the file.
    public static func write(_ slides: [SlideContent], title: String, picture: (Int) throws -> Data?, add: (String, Data) throws -> Void) throws {
        guard let first = slides.first, first.width > 0, first.height > 0, first.width.isFinite, first.height.isFinite else { throw FormatError(.unsupported, "There are no slides to save.") }
        // PowerPoint takes slides from 1 to 56 inches.
        let grow = max(1, 72 / min(first.width, first.height)), shrink = min(1, 4032 / (max(first.width, first.height) * grow))
        let width = first.width * grow * shrink, height = first.height * grow * shrink
        let cx = emu(width), cy = emu(height)
        func part(_ path: String, _ s: String) throws { try add(path, Data((OOXML.header + s).utf8)) }
        let ns = "xmlns:a=\"\(OOXML.a)\" xmlns:r=\"\(OOXML.r)\" xmlns:p=\"\(OOXML.p)\""
        let tree = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

        var types = "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>"
        func type(_ path: String, _ kind: String) { types += "<Override PartName=\"/\(path)\" ContentType=\"application/vnd.openxmlformats-officedocument.\(kind)+xml\"/>" }
        type("ppt/presentation.xml", "presentationml.presentation.main"); type("ppt/slideMasters/slideMaster1.xml", "presentationml.slideMaster")
        type("ppt/slideLayouts/slideLayout1.xml", "presentationml.slideLayout"); type("ppt/theme/theme1.xml", "theme"); type("docProps/app.xml", "extended-properties")
        for i in slides.indices { type("ppt/slides/slide\(i + 1).xml", "presentationml.slide") }
        types += "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>"
        try part("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\(types)</Types>")
        try part("_rels/.rels", OOXML.packageLinks("ppt/presentation.xml"))
        try part("docProps/core.xml", OOXML.core(title: title, author: "", language: ""))
        try part("docProps/app.xml", OOXML.app)

        let ids = slides.indices.map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 10)\"/>" }.joined()
        try part("ppt/presentation.xml", "<p:presentation \(ns) saveSubsetFonts=\"1\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx=\"\(cx)\" cy=\"\(cy)\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
        try part("ppt/_rels/presentation.xml.rels", OOXML.links(OOXML.link("rId1", "slideMaster", "slideMasters/slideMaster1.xml") + OOXML.link("rId2", "theme", "theme/theme1.xml") + slides.indices.map { OOXML.link("rId\($0 + 10)", "slide", "slides/slide\($0 + 1).xml") }.joined()))
        let white = "<p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>"
        let level = { (n: Int) in "<a:lvl\(n)pPr marL=\"0\" algn=\"l\" rtl=\"0\"><a:buNone/><a:defRPr sz=\"1800\" kern=\"1200\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:latin typeface=\"+mn-lt\"/><a:ea typeface=\"+mn-ea\"/><a:cs typeface=\"+mn-cs\"/></a:defRPr></a:lvl\(n)pPr>" }
        let levels = (1...9).map(level).joined()
        try part("ppt/slideMasters/slideMaster1.xml", "<p:sldMaster \(ns)><p:cSld>\(white)<p:spTree>\(tree)</p:spTree></p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle>\(levels)</p:titleStyle><p:bodyStyle>\(levels)</p:bodyStyle><p:otherStyle>\(levels)</p:otherStyle></p:txStyles></p:sldMaster>")
        try part("ppt/slideMasters/_rels/slideMaster1.xml.rels", OOXML.links(OOXML.link("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml") + OOXML.link("rId2", "theme", "../theme/theme1.xml")))
        try part("ppt/slideLayouts/slideLayout1.xml", "<p:sldLayout \(ns) type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\"><p:spTree>\(tree)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>")
        try part("ppt/slideLayouts/_rels/slideLayout1.xml.rels", OOXML.links(OOXML.link("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")))
        try part("ppt/theme/theme1.xml", theme)

        for (i, s) in slides.enumerated() {
            let k = s.width > 0 && s.height > 0 ? min(width / s.width, height / s.height) : 1
            let dx = (width - s.width * k) / 2, dy = (height - s.height * k) / 2
            let fills = dx < 0.5 && dy < 0.5
            var rels = OOXML.link("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")
            var background = "", shapes = "", id = 2
            if let data = try picture(i), let type = Picture.type(data), type == "png" || type == "jpg" {
                try add("ppt/media/image\(i + 1).\(type)", data)
                rels += OOXML.link("rId2", "image", "../media/image\(i + 1).\(type)")
                if fills {
                    background = "<p:bg><p:bgPr><a:blipFill dpi=\"0\" rotWithShape=\"1\"><a:blip r:embed=\"rId2\"/><a:srcRect/><a:stretch><a:fillRect/></a:stretch></a:blipFill><a:effectLst/></p:bgPr></p:bg>"
                } else {
                    shapes += "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"Page picture\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"rId2\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"\(emu(dx))\" y=\"\(emu(dy))\"/><a:ext cx=\"\(emu(s.width * k))\" cy=\"\(emu(s.height * k))\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
                    id += 1
                }
            }
            var links: [String] = []
            for b in s.boxes {
                guard b.x.isFinite, b.y.isFinite, b.width.isFinite, b.height.isFinite else { continue }
                var body = ""
                let largest = b.paragraphs.joined().compactMap(\.size).max() ?? 18
                for p in b.paragraphs {
                    body += "<a:p>" + (RichDocument.isRightToLeft(p) ? "<a:pPr algn=\"r\" rtl=\"1\"/>" : "") + p.merged.map { run($0, scale: k, links: &links) }.joined() + "</a:p>"
                }
                if body.isEmpty { continue }
                // One line per paragraph must not wrap when the font is a little wider than the original.
                let wrap = b.height < (Double(b.paragraphs.count) + 0.7) * largest * 1.25 ? "none" : "square"
                shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"Text \(id)\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\(emu(dx + b.x * k))\" y=\"\(emu(dy + b.y * k))\"/><a:ext cx=\"\(max(1, emu(b.width * k)))\" cy=\"\(max(1, emu(b.height * k)))\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"\(wrap)\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" rtlCol=\"0\" anchor=\"t\"><a:noAutofit/></a:bodyPr><a:lstStyle/>\(body)</p:txBody></p:sp>"
                id += 1
            }
            for (n, l) in links.enumerated() { rels += OOXML.link("rIdL\(n + 1)", "hyperlink", l, external: true) }
            try part("ppt/slides/slide\(i + 1).xml", "<p:sld \(ns)><p:cSld>\(background)<p:spTree>\(tree)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>")
            try part("ppt/slides/_rels/slide\(i + 1).xml.rels", OOXML.links(rels))
        }
    }

    private static func emu(_ points: Double) -> Int { Int((min(max(points, -100_000), 100_000) * 12700).rounded()) }

    private static func run(_ r: RichDocument.Run, scale: Double, links: inout [String]) -> String {
        let size = Int((min(max((r.size ?? 18) * scale, 1), 4000) * 100).rounded())
        var p = "lang=\"en-US\" sz=\"\(size)\""
        if r.bold { p += " b=\"1\"" }
        if r.italic { p += " i=\"1\"" }
        if r.underline { p += " u=\"sng\"" }
        var inner = ""
        if let c = r.hexColor { inner += "<a:solidFill><a:srgbClr val=\"\(c)\"/></a:solidFill>" }
        if let f = r.font, !f.isEmpty { let n = xml(f); inner += "<a:latin typeface=\"\(n)\"/><a:cs typeface=\"\(n)\"/>" }
        if let t = r.target {
            let n = links.firstIndex(of: t) ?? links.count
            if n == links.count { links.append(t) }
            inner += "<a:hlinkClick r:id=\"rIdL\(n + 1)\"/>"
        }
        let properties = "<a:rPr \(p) dirty=\"0\">\(inner)</a:rPr>"
        return r.text.split(separator: "\n", omittingEmptySubsequences: false).map { "<a:r>\(properties)<a:t>\(xml(String($0)))</a:t></a:r>" }.joined(separator: "<a:br/>")
    }

    private static let theme: String = {
        let colors = [("dk1", "000000"), ("lt1", "FFFFFF"), ("dk2", "44546A"), ("lt2", "E7E6E6"), ("accent1", "4472C4"), ("accent2", "ED7D31"), ("accent3", "A5A5A5"), ("accent4", "FFC000"), ("accent5", "5B9BD5"), ("accent6", "70AD47"), ("hlink", "0563C1"), ("folHlink", "954F72")]
            .map { "<a:\($0.0)><a:srgbClr val=\"\($0.1)\"/></a:\($0.0)>" }.joined()
        let font = "<a:latin typeface=\"Calibri\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>"
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let line = "<a:ln w=\"6350\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>"
        let effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        func three(_ s: String) -> String { s + s + s }
        return "<a:theme xmlns:a=\"\(OOXML.a)\" name=\"Office\"><a:themeElements><a:clrScheme name=\"Office\">\(colors)</a:clrScheme><a:fontScheme name=\"Office\"><a:majorFont>\(font)</a:majorFont><a:minorFont>\(font)</a:minorFont></a:fontScheme><a:fmtScheme name=\"Office\"><a:fillStyleLst>\(three(fill))</a:fillStyleLst><a:lnStyleLst>\(three(line))</a:lnStyleLst><a:effectStyleLst>\(three(effect))</a:effectStyleLst><a:bgFillStyleLst>\(three(fill))</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
    }()
}
