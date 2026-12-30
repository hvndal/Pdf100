import FormatKit
import Foundation
import QPDFKit

/// Rebuilds a PDF to follow one of the standards for long-term storage, printing or accessibility.
struct ExportArchive {
    enum Standard: String { case archive = "pdfa", print = "pdfx", accessible = "pdfua" }
    struct Report {
        var redrawn: [Int] = []
        var removedScripts = false, removedActions = false, removedAttachments = false, removedMedia = false, removedSignature = false, removedHidden = false, flattened = false, lostLinks = false, specialInks = false
        /// Letters in form fields that no font could show.
        var missingLetters = ""
        var tagging: ExportTagger.Outcome?
    }

    let document: QPDFDocument
    let standard: Standard
    let title: String
    let language: String
    /// Color descriptions that go into the file.
    let rgbProfile: Data
    let cmykProfile: Data?
    /// Draws a page anew as a picture with invisible text whose font is part of the file. Returns a PDF with that single page.
    let redraw: (Int) throws -> Data
    var progress: (Double) -> Void = { _ in }

    private static let allowedActions: Set<String> = ["/GoTo", "/GoToR", "/GoToE", "/Thread", "/URI", "/Named", "/SubmitForm"]
    private static let intents: Set<String> = ["/RelativeColorimetric", "/AbsoluteColorimetric", "/Perceptual", "/Saturation"]

    mutating func run() throws -> Report {
        var report = Report()
        let root = document.root
        // For printing, fields become part of the page. One without a picture would just be gone.
        if standard == .print || root["/AcroForm"]?["/NeedAppearances"]?.bool == true { report.missingLetters = try EditSupport.drawFields(document) }
        try cleanAnnotations(&report)
        if standard == .accessible {
            try tidy(&report)
            var tagger: ExportTagger.Outcome
            if ExportTagger.isTagged(document) { tagger = ExportTagger.Outcome(); tagger.alreadyTagged = true } else {
                let p = progress
                tagger = try ExportTagger(document, language: language).run { p(0.1 + 0.8 * Double($0) / Double(max(1, $1))) }
            }
            try ExportTagger.complete(document)
            ExportTagger.finish(document, language: language)
            report.tagging = tagger
            try document.check()
        } else {
            if standard == .print { try flatten(&report) }
            let cmyk = try redrawPages(&report)
            try tidy(&report)
            try setColors(cmyk: cmyk)
        }
        finish()
        return report
    }

    func write() throws -> Data {
        var o = QPDFWriteOptions()
        switch standard {
        case .print: o.forceVersion = "1.6"
        default: o.forceVersion = "1.7"
        }
        o.objectStreams = .disable
        return Self.spaced(try document.write(o))
    }

    /// The archive standards want a line break between the data of a stream and the word that ends it, which the writer leaves out.
    /// The file was just written with a plain table of positions, so inserting the breaks only means moving those positions along.
    static func spaced(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        func find(_ word: String, before end: Int) -> Int? {
            let w = Array(word.utf8)
            var i = min(end, bytes.count) - w.count
            while i >= 0 { if bytes[i] == w[0], bytes[i..<(i + w.count)].elementsEqual(w) { return i }; i -= 1 }
            return nil
        }
        func number(_ at: inout Int) -> Int? {
            while at < bytes.count, bytes[at] == 32 || bytes[at] == 10 || bytes[at] == 13 { at += 1 }
            var v: Int?
            while at < bytes.count, (48...57).contains(bytes[at]) { v = (v ?? 0) * 10 + Int(bytes[at] - 48); at += 1 }
            return v
        }
        guard let mark = find("startxref", before: bytes.count) else { return data }
        var at = mark + 9
        guard let table = number(&at), table + 4 < mark, bytes[table..<(table + 4)].elementsEqual(Array("xref".utf8)) else { return data }
        at = table + 4
        guard number(&at) == 0, let count = number(&at) else { return data }
        while at < bytes.count, bytes[at] == 32 || bytes[at] == 10 || bytes[at] == 13 { at += 1 }
        let entries = at
        guard entries + 20 * count <= mark else { return data }
        // Every entry is exactly 20 bytes: ten digits, a space, five digits, a space, and "n" or "f".
        var starts: [(object: Int, offset: Int)] = []
        for n in 0..<count where bytes[entries + 20 * n + 17] == 0x6E {
            var p = entries + 20 * n
            guard let o = number(&p) else { return data }
            starts.append((n, o))
        }
        starts.sort { $0.offset < $1.offset }
        guard let first = starts.first else { return data }
        let tail = Array("endstream\nendobj".utf8)
        var out = Data(capacity: data.count + count)
        out.append(contentsOf: bytes[..<first.offset])
        var moved = [Int](repeating: 0, count: count)
        for (k, s) in starts.enumerated() {
            let end = k + 1 < starts.count ? starts[k + 1].offset : table
            guard end > s.offset else { return data }
            moved[s.object] = out.count
            var last = end
            while last > s.offset, bytes[last - 1] == 10 || bytes[last - 1] == 13 { last -= 1 }
            let word = last - tail.count
            if word > s.offset, bytes[word..<last].elementsEqual(tail) {
                out.append(contentsOf: bytes[s.offset..<word])
                out.append(10)
                out.append(contentsOf: bytes[word..<end])
            } else { out.append(contentsOf: bytes[s.offset..<end]) }
        }
        let place = out.count
        out.append(contentsOf: bytes[table..<entries])
        for n in 0..<count {
            let entry = bytes[(entries + 20 * n)..<(entries + 20 * n + 20)]
            if entry[entry.startIndex + 17] == 0x6E { out.append(Data(String(format: "%010d", moved[n]).utf8)); out.append(contentsOf: entry.dropFirst(10)) } else { out.append(contentsOf: entry) }
        }
        out.append(contentsOf: bytes[(entries + 20 * count)..<mark])
        out.append(Data("startxref\n\(place)\n%%EOF\n".utf8))
        return out
    }

    // MARK: Notes, form fields and links

    private func remove(_ gone: Set<Int>, from list: PDFObject) { for i in gone.sorted(by: >) { list.remove(at: i) } }

    private func cleanAnnotations(_ report: inout Report) throws {
        for n in 0..<document.pageCount {
            let page = document.page(n)
            guard let list = page["/Annots"], list.isArray else { continue }
            var gone: Set<Int> = []
            for i in 0..<list.count {
                let a = list[i]
                guard a.isDictionary else { gone.insert(i); continue }
                let kind = a["/Subtype"]?.name ?? "", flags = a["/F"]?.int ?? 0
                if ["/3D", "/Sound", "/Screen", "/Movie", "/RichMedia"].contains(kind), standard != .accessible { gone.insert(i); report.removedMedia = true; continue }
                if kind == "/FileAttachment", standard != .accessible { gone.insert(i); report.removedAttachments = true; continue }
                if kind == "/Popup", standard == .print { gone.insert(i); continue }
                // Hidden, or not meant to be seen on screen.
                if kind != "/Popup", kind != "/Widget", flags & (2 | 32) != 0 { gone.insert(i); report.removedHidden = true; continue }
                guard standard != .accessible else { continue }
                if kind == "/Widget", flags & (2 | 32) != 0 {
                    // The field stays, but shows nothing, just as before.
                    a.put("/Rect", document.newArray(numbers: [0, 0, 0, 0]))
                    a.drop("/AP")
                }
                if kind != "/Popup" { a.put("/F", document.newInt((flags | 4) & ~(1 | 2 | 32 | 256))) }
                if let ap = a["/AP"] {
                    ap.drop("/R"); ap.drop("/D")
                    if ap["/N"] == nil { a.drop("/AP") }
                }
                if a["/AP"] == nil { ExportAppearance.add(to: a, in: document) }
            }
            remove(gone, from: list)
        }
    }

    private func flatten(_ report: inout Report) throws {
        var any = false
        for n in 0..<document.pageCount {
            for a in document.page(n)["/Annots"]?.array ?? [] { if a["/Subtype"]?.name == "/Link" { report.lostLinks = true } else { any = true } }
        }
        report.flattened = any
        try document.flattenAnnotations()
        for n in 0..<document.pageCount { document.page(n).drop("/Annots") }
        document.root.drop("/AcroForm")
    }

    // MARK: Fonts and content

    /// True if this appearance draws text with a font that isn't in the file.
    private func hasOpenFont(_ form: PDFObject, _ reader: ExportReader, _ depth: Int = 0) -> Bool {
        guard depth < 8 else { return false }
        if !form.isStream { return form.keys.contains { k in form[k].map { $0.isDictionary || $0.isStream ? hasOpenFont($0, reader, depth + 1) : false } ?? false } }
        let fonts = form["/Resources"]?["/Font"]
        guard let fonts, fonts.isDictionary, fonts.keys.contains(where: { k in fonts[k].map { $0.isDictionary && !reader.font($0).embedded } ?? false }) else { return false }
        guard let d = form.streamData() else { return false }
        return ExportLexer.ops(d).contains { ["Tj", "TJ", "'", "\""].contains($0.name) }
    }

    /// Replaces pages that rely on fonts of the reading device. Returns whether any page uses ink colors.
    private func redrawPages(_ report: inout Report) throws -> Bool {
        let reader = ExportReader(document, options: .init(keepStreams: true))
        var cmyk = false
        let count = document.pageCount
        for n in 0..<count {
            try Task.checkCancellation()
            progress(0.8 * Double(n) / Double(max(1, count)))
            let page = document.page(n)
            let content = try reader.read(n)
            let annots = page["/Annots"]?.array ?? []
            let bare = annots.contains { a in
                let k = a["/Subtype"]?.name ?? "", r = a["/Rect"]?.numbers ?? []
                return a["/AP"] == nil && k != "/Popup" && k != "/Link" && !(r.count == 4 && r[0] == r[2] && r[1] == r[3])
            }
            let open = content.fonts.contains { $0.visible && !$0.font.embedded } || bare || annots.contains { a in a["/AP"]?["/N"].map { hasOpenFont($0, reader) } ?? false }
            if open {
                let new = try QPDFDocument(data: try redraw(n))
                let form = try document.pageAsXObject(from: new, index: 0)
                let resources = document.newDictionary(), forms = document.newDictionary()
                forms.put("/Page", form)
                resources.put("/XObject", forms)
                page.put("/Resources", resources)
                let g = PageGeometry(page: page)
                page.put("/Contents", document.makeIndirect(document.newStream(Data("q \(g.toPage.operatorText) /Page Do Q".utf8))))
                if let list = page["/Annots"], list.isArray { remove(Set((0..<list.count).filter { list[$0]["/Subtype"]?.name != "/Link" }), from: list) }
                for t in ["/StructParents", "/Group"] { page.drop(t) }
                report.redrawn.append(n)
                continue
            }
            // Every part names what it uses itself instead of borrowing from the page around it.
            if let r = page.inherited("/Resources") { page.put("/Resources", r) }
            for s in content.streams {
                if !cmyk, s.ops.contains(where: { $0.name == "k" || $0.name == "K" || (["cs", "CS"].contains($0.name) && $0.operands.first?.name == "DeviceCMYK") || $0.name == "BI" && ["CMYK", "DeviceCMYK"].contains($0.operands.first?["CS"]?.name ?? $0.operands.first?["ColorSpace"]?.name ?? "") }) { cmyk = true }
                if let f = s.form, f["/Resources"] == nil, let r = page["/Resources"] { f.put("/Resources", r) }
            }
        }
        if !report.redrawn.isEmpty { prune(report.redrawn) }
        return cmyk
    }

    /// Form fields that were drawn into a page no longer have a place to show, so the form forgets them.
    private func prune(_ pages: [Int]) {
        guard let form = document.root["/AcroForm"], let fields = form["/Fields"] else { return }
        var shown: Set<Int> = []
        for n in 0..<document.pageCount { for a in document.page(n)["/Annots"]?.array ?? [] { shown.insert(a.objectID) } }
        func alive(_ f: PDFObject, _ depth: Int) -> Bool {
            if shown.contains(f.objectID) { return true }
            guard depth < 40, let kids = f["/Kids"], kids.isArray else { return false }
            for i in (0..<kids.count).reversed() where !alive(kids[i], depth + 1) { kids.remove(at: i) }
            return kids.count > 0
        }
        if fields.isArray { for i in (0..<fields.count).reversed() where !alive(fields[i], 0) { fields.remove(at: i) } }
        if fields.count == 0 { document.root.drop("/AcroForm") }
    }

    /// Takes out what the standards forbid, everywhere in the file.
    private func tidy(_ report: inout Report) throws {
        let root = document.root
        let strict = standard != .accessible
        for k in ["/AA", "/Requirements"] where root.has(k) { root.drop(k) }
        if let names = root["/Names"], names.isDictionary {
            if names.has("/JavaScript") { names.drop("/JavaScript"); report.removedScripts = true }
            if strict { for k in ["/AlternatePresentations", "/Renditions"] { names.drop(k) } }
            if strict, names.has("/EmbeddedFiles") { names.drop("/EmbeddedFiles"); report.removedAttachments = true }
        }
        if strict { root.drop("/AF"); root.drop("/Collection") }
        if let form = root["/AcroForm"], form.isDictionary {
            for k in ["/XFA", "/NeedAppearances", "/SigFlags"] { form.drop(k) }
        }
        if root.has("/Perms") { root.drop("/Perms"); report.removedSignature = true }
        if let oc = root["/OCProperties"] {
            var number = 0
            for c in [oc["/D"]].compactMap({ $0 }) + (oc["/Configs"]?.array ?? []) {
                number += 1
                if strict { c.drop("/Order") }
                c.drop("/AS")
                c.put("/Name", document.newString("Layers \(number)"))
            }
        }
        var scripts = false, actions = false, signature = false, inks = false
        try ExportWalk.all(from: [root]) { o in
            if o.isArray {
                if strict, o[0].name == "/DeviceN" {
                    let known = o.count > 4 ? o[4]["/Colorants"] : nil
                    if (o[1].array ?? []).contains(where: { n in n.name.map { !["/None", "/Cyan", "/Magenta", "/Yellow", "/Black"].contains($0) && known?.has($0) != true } ?? false }) { inks = true }
                }
                return
            }
            if o.has("/AA") { o.drop("/AA"); scripts = true }
            for k in ["/A", "/OpenAction", "/Next"] {
                guard let a = o[k], a.isDictionary, let s = a["/S"]?.name, a.has("/S"), k != "/Next" || o.has("/S") else { continue }
                // In the tag tree /A holds attributes and /S a tag name.
                if o["/Type"]?.name == "/StructElem" { continue }
                if s == "/Named", strict, let name = a["/N"]?.name, !["/NextPage", "/PrevPage", "/FirstPage", "/LastPage"].contains(name) { o.drop(k); actions = true } else if s == "/JavaScript" { o.drop(k); scripts = true } else if !Self.allowedActions.contains(s) || (strict && o["/Subtype"]?.name == "/Widget") { o.drop(k); actions = true }
            }
            if o["/FT"]?.name == "/Sig", o.has("/V") { o.drop("/V"); signature = true }
            let sub = o["/Subtype"]?.name
            if o.has("/FontFile") || o.has("/FontFile2") || o.has("/FontFile3") { o.drop("/CIDSet"); o.drop("/CharSet") }
            if sub == "/CIDFontType2", o["/CIDToGIDMap"] == nil { o.put("/CIDToGIDMap", document.newName("/Identity")) }
            guard strict else { return }
            if o.isStream, sub == "/Image" {
                if o["/Interpolate"]?.bool == true { o.put("/Interpolate", document.newBool(false)) }
                o.drop("/Alternates"); o.drop("/OPI")
                if let i = o["/Intent"]?.name, !Self.intents.contains(i) { o.drop("/Intent") }
            }
            if o.isStream, sub == "/Form" { for k in ["/OPI", "/PS", "/Subtype2", "/Ref"] { o.drop(k) } }
            if let x = o["/XObject"], x.isDictionary { for k in x.keys where x[k]?["/Subtype"]?.name == "/PS" { x.drop(k) } }
            if let states = o["/ExtGState"], states.isDictionary {
                for k in states.keys {
                    guard let g = states[k], g.isDictionary else { continue }
                    for d in ["/TR", "/HTP", "/HT"] { g.drop(d) }
                    if g.has("/TR2"), g["/TR2"]?.name != "/Default" { g.drop("/TR2") }
                    if g["/OPM"]?.int == 1 { g.put("/OPM", document.newInt(0)) }
                    if let i = g["/RI"]?.name, !Self.intents.contains(i) { g.drop("/RI") }
                }
            }
            if o["/Type"]?.name == "/Page" { o.drop("/PresSteps") }
        }
        report.removedScripts = report.removedScripts || scripts
        report.specialInks = inks
        report.removedActions = report.removedActions || actions
        report.removedSignature = report.removedSignature || signature
    }

    // MARK: Colors

    private func profile(_ data: Data, parts: Int) -> PDFObject {
        let s = document.makeIndirect(document.newStream(data))
        s.put("/N", document.newInt(parts))
        return document.makeIndirect(document.newArray([document.newName("/ICCBased"), s]))
    }

    private func setColors(cmyk used: Bool) throws {
        var cmyk = used, resources: [PDFObject] = []
        try ExportWalk.all(from: [document.root]) { o in
            if o.isArray { if !cmyk, (0..<min(o.count, 4)).contains(where: { o[$0].name == "/DeviceCMYK" }) { cmyk = true }; return }
            if !cmyk, ["/ColorSpace", "/CS"].contains(where: { o[$0]?.name == "/DeviceCMYK" }) { cmyk = true }
            if let r = o["/Resources"], r.isDictionary { resources.append(r) }
        }
        let root = document.root
        let intent = document.newDictionary(["/Type": document.newName("/OutputIntent")])
        var defaults: [(String, PDFObject)] = []
        if standard == .print {
            guard let cmykProfile else { return }
            intent.put("/S", document.newName("/GTS_PDFX"))
            intent.put("/OutputConditionIdentifier", document.newString("Custom"))
            intent.put("/OutputCondition", document.newString("Generic CMYK printing"))
            intent.put("/Info", document.newString("Generic CMYK printing"))
            let p = profile(cmykProfile, parts: 4)
            intent.put("/DestOutputProfile", p[1])
            defaults = [("/DefaultRGB", profile(rgbProfile, parts: 3))]
        } else {
            intent.put("/S", document.newName("/GTS_PDFA1"))
            intent.put("/OutputConditionIdentifier", document.newString("sRGB IEC61966-2.1"))
            intent.put("/RegistryName", document.newString("http://www.color.org"))
            intent.put("/Info", document.newString("sRGB IEC61966-2.1"))
            intent.put("/DestOutputProfile", profile(rgbProfile, parts: 3)[1])
            if cmyk, let cmykProfile { defaults = [("/DefaultCMYK", profile(cmykProfile, parts: 4))] }
        }
        root.put("/OutputIntents", document.newArray([document.makeIndirect(intent)]))
        for r in resources {
            for (k, v) in defaults {
                if r["/ColorSpace"]?.isDictionary != true { r.put("/ColorSpace", document.newDictionary()) }
                if let c = r["/ColorSpace"], !c.has(k) { c.put(k, v) }
            }
        }
    }

    // MARK: Description

    private func finish() {
        var m = ExportMetadata(document, title: title)
        switch standard {
        case .archive:
            m.claims = [("http://www.aiim.org/pdfa/ns/id/", "pdfaid", "<pdfaid:part>2</pdfaid:part>\n<pdfaid:conformance>B</pdfaid:conformance>")]
        case .print:
            m.trapped = "False"
            let id = "uuid:" + UUID().uuidString.lowercased()
            m.claims = [("http://www.npes.org/pdfx/ns/id/", "pdfxid", "<pdfxid:GTS_PDFXVersion>PDF/X-4</pdfxid:GTS_PDFXVersion>"),
                        ("http://ns.adobe.com/xap/1.0/mm/", "xmpMM", "<xmpMM:DocumentID>\(id)</xmpMM:DocumentID>\n<xmpMM:VersionID>1</xmpMM:VersionID>\n<xmpMM:RenditionClass>default</xmpMM:RenditionClass>")]
            for n in 0..<document.pageCount {
                let page = document.page(n)
                guard let media = page.inherited("/MediaBox")?.numbers, media.count == 4 else { continue }
                let box = [min(media[0], media[2]), min(media[1], media[3]), max(media[0], media[2]), max(media[1], media[3])]
                func inside(_ r: [Double]?) -> [Double] {
                    guard let r, r.count == 4 else { return box }
                    let c = [max(box[0], min(r[0], r[2])), max(box[1], min(r[1], r[3])), min(box[2], max(r[0], r[2])), min(box[3], max(r[1], r[3]))]
                    return c[2] > c[0] && c[3] > c[1] ? c : box
                }
                let crop = inside(page.inherited("/CropBox")?.numbers)
                var trim = page["/TrimBox"]?.numbers.map { inside($0) } ?? crop
                if let b = page["/BleedBox"]?.numbers { let bleed = inside(b); trim = [max(trim[0], bleed[0]), max(trim[1], bleed[1]), min(trim[2], bleed[2]), min(trim[3], bleed[3])]; if trim[2] <= trim[0] || trim[3] <= trim[1] { trim = bleed } }
                page.put("/MediaBox", document.newArray(numbers: box))
                page.put("/TrimBox", document.newArray(numbers: trim))
                page.drop("/ArtBox")
            }
        case .accessible:
            m.language = document.root["/Lang"]?.string ?? language
            m.claims = [("http://www.aiim.org/pdfua/ns/id/", "pdfuaid", "<pdfuaid:part>1</pdfuaid:part>")]
        }
        m.apply(to: document)
    }
}

/// Draws simple looks for notes that leave their drawing to the reading app.
enum ExportAppearance {
    static func add(to a: PDFObject, in document: QPDFDocument) {
        guard let r = a["/Rect"]?.numbers, r.count == 4 else { return }
        let rect = [min(r[0], r[2]), min(r[1], r[3]), max(r[0], r[2]), max(r[1], r[3])]
        let n = PDFNumber.text
        func color(_ key: String, _ stroke: Bool) -> String? {
            guard let c = a[key]?.numbers, !c.isEmpty else { return nil }
            let op = [1: stroke ? "G" : "g", 3: stroke ? "RG" : "rg", 4: stroke ? "K" : "k"][c.count]
            return op.map { c.map(n).joined(separator: " ") + " " + $0 }
        }
        let width = a["/BS"]?["/W"]?.double ?? (a["/Border"]?.numbers).flatMap { $0.count > 2 ? $0[2] : nil } ?? 1
        let stroke = color("/C", true)
        var s = "", blend = false
        let quads = a["/QuadPoints"]?.numbers ?? [rect[0], rect[3], rect[2], rect[3], rect[0], rect[1], rect[2], rect[1]]
        func eachQuad(_ f: ([Double]) -> String) -> String { stride(from: 0, to: quads.count - 7, by: 8).map { f(Array(quads[$0..<($0 + 8)])) }.joined(separator: "\n") }
        func path(_ p: [Double]) -> String { stride(from: 0, to: p.count - 1, by: 2).map { "\(n(p[$0])) \(n(p[$0 + 1])) " + ($0 == 0 ? "m" : "l") }.joined(separator: " ") }
        func shape(_ body: String) -> String {
            let fill = color("/IC", false)
            let line = width > 0 ? stroke ?? "0 G" : nil
            return [fill, line, line == nil ? nil : "\(n(width)) w", body, fill != nil && line != nil ? "B" : fill != nil ? "f" : line != nil ? "S" : "n"].compactMap { $0 }.joined(separator: "\n")
        }
        switch a["/Subtype"]?.name {
        case "/Highlight": blend = true; s = (color("/C", false) ?? "1 1 0 rg") + "\n" + eachQuad { q in path([q[0], q[1], q[2], q[3], q[6], q[7], q[4], q[5]]) + " h f" }
        case "/Underline", "/Squiggly": s = (stroke ?? "0 G") + " 1 w\n" + eachQuad { q in path([q[4], q[5] + 1, q[6], q[7] + 1]) + " S" }
        case "/StrikeOut": s = (stroke ?? "0 G") + " 1 w\n" + eachQuad { q in path([(q[0] + q[4]) / 2, (q[1] + q[5]) / 2, (q[2] + q[6]) / 2, (q[3] + q[7]) / 2]) + " S" }
        case "/Square": s = shape("\(n(rect[0] + width / 2)) \(n(rect[1] + width / 2)) \(n(rect[2] - rect[0] - width)) \(n(rect[3] - rect[1] - width)) re")
        case "/Circle":
            let x = (rect[0] + rect[2]) / 2, y = (rect[1] + rect[3]) / 2, u = (rect[2] - rect[0] - width) / 2, v = (rect[3] - rect[1] - width) / 2, k = 0.5523
            func c(_ p: [Double]) -> String { p.map(n).joined(separator: " ") + " c" }
            s = shape("\(n(x + u)) \(n(y)) m " + [c([x + u, y + k * v, x + k * u, y + v, x, y + v]), c([x - k * u, y + v, x - u, y + k * v, x - u, y]), c([x - u, y - k * v, x - k * u, y - v, x, y - v]), c([x + k * u, y - v, x + u, y - k * v, x + u, y])].joined(separator: " ") + " h")
        case "/Line": if let l = a["/L"]?.numbers, l.count == 4 { s = "\(stroke ?? "0 G") \(n(width)) w \(path(l)) S" }
        case "/Polygon", "/PolyLine": if let v = a["/Vertices"]?.numbers, v.count >= 4 { s = a["/Subtype"]?.name == "/Polygon" ? shape(path(v) + " h") : "\(stroke ?? "0 G") \(n(width)) w \(path(v)) S" }
        case "/Ink": s = "\(stroke ?? "0 G") \(n(width)) w 1 J 1 j\n" + (a["/InkList"]?.array ?? []).compactMap(\.numbers).map { path($0) + " S" }.joined(separator: "\n")
        case "/Text", "/Caret":
            let x = rect[0], y = rect[1], w = rect[2] - x, h = rect[3] - y
            s = "\(color("/C", false) ?? "1 0.85 0.2 rg") 0.3 G 0.75 w\n\(n(x + 0.5)) \(n(y + 0.5)) \(n(w - 1)) \(n(h - 1)) re B\n"
            s += [0.3, 0.5, 0.7].map { path([x + 0.2 * w, y + $0 * h, x + 0.8 * w, y + $0 * h]) + " S" }.joined(separator: "\n")
        default: return
        }
        guard !s.isEmpty else { return }
        let resources = document.newDictionary()
        let alpha = a["/CA"]?.double ?? 1
        if blend || alpha < 1 {
            let g = document.newDictionary(["/Type": document.newName("/ExtGState"), "/CA": document.newReal(alpha), "/ca": document.newReal(alpha)])
            if blend { g.put("/BM", document.newName("/Multiply")) }
            let states = document.newDictionary()
            states.put("/G", g)
            resources.put("/ExtGState", states)
            s = "/G gs\n" + s
        }
        let form = document.makeIndirect(document.newStream(Data(s.utf8)))
        form.put("/Type", document.newName("/XObject"))
        form.put("/Subtype", document.newName("/Form"))
        form.put("/BBox", document.newArray(numbers: rect))
        form.put("/Resources", resources)
        let ap = document.newDictionary()
        ap.put("/N", form)
        a.put("/AP", ap)
    }
}
