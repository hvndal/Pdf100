import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Reads what a PDF is made of, and handles the files attached to it.
public enum Inspector {
    // MARK: Report

    public static func report(_ file: InputFile) throws -> [ReportSection] {
        let document = try PDFSource.structure(file)
        let size = (try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? NSNumber)?.intValue ?? 0
        let survey = survey(document)
        var out = [self.file(document, size, survey), security(document), content(document, survey)]
        if !survey.fonts.isEmpty { out.append(ReportSection("Fonts", survey.fonts.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }.map { ReportRow($0.key, $0.value ? "Included" : "Not included") })) }
        return out
    }

    private static func file(_ d: QPDFDocument, _ size: Int, _ s: Survey) -> ReportSection {
        var rows: [ReportRow] = []
        for (label, key) in [("Title", "title"), ("Author", "author"), ("Subject", "subject"), ("Keywords", "keywords")] { if let v = FileInfo.read(d)[key] { rows.append(ReportRow(label, v)) } }
        rows.append(ReportRow("Size", Bytes.text(size)))
        rows.append(ReportRow("Pages", "\(d.pageCount)"))
        rows += sizes(d)
        rows.append(ReportRow("PDF version", d.version))
        if let v = d.info("Creator"), !v.isEmpty { rows.append(ReportRow("Made with", v)) }
        if let v = d.info("Producer"), !v.isEmpty { rows.append(ReportRow("Saved with", v)) }
        for (label, key) in [("Created", "CreationDate"), ("Changed", "ModDate")] { if let v = date(d.info(key)) { rows.append(ReportRow(label, v)) } }
        rows.append(ReportRow("Loads fast on the web", d.isLinearized ? "Yes" : "No"))
        return ReportSection("File", rows)
    }

    /// "210 × 297 mm (A4)", or one row for each size if pages differ.
    private static func sizes(_ d: QPDFDocument) -> [ReportRow] {
        var found: [(text: String, count: Int)] = []
        for i in 0..<d.pageCount {
            let g = d.geometry(ofPage: i), text = Self.size(g.displayWidth, g.displayHeight)
            if let at = found.firstIndex(where: { $0.text == text }) { found[at].count += 1 } else { found.append((text, 1)) }
        }
        if found.count <= 1 { return found.map { ReportRow("Page size", $0.text) } }
        let sorted = found.sorted { $0.count > $1.count }
        var rows = sorted.prefix(6).map { ReportRow("Page size", "\($0.text), \(Saved.pages($0.count))") }
        if sorted.count > 6 { rows.append(ReportRow("Other page sizes", "\(sorted.count - 6)")) }
        return rows
    }
    static func size(_ width: Double, _ height: Double, metric: Bool = Locale.current.measurementSystem != .us) -> String {
        let known: [(String, Double, Double)] = [("A3", 841.9, 1190.6), ("A4", 595.3, 841.9), ("A5", 419.5, 595.3), ("Letter", 612, 792), ("Legal", 612, 1008), ("Tabloid", 792, 1224)]
        let a = min(width, height), b = max(width, height)
        let name = known.first { abs($0.1 - a) < 2.5 && abs($0.2 - b) < 2.5 }?.0
        let text: String
        if metric { text = "\(Int((width / 72 * 25.4).rounded())) × \(Int((height / 72 * 25.4).rounded())) mm" } else {
            func inches(_ v: Double) -> String { let r = (v / 72 * 100).rounded() / 100; return r == r.rounded() ? "\(Int(r))" : PDFNumber.text(r) }
            text = "\(inches(width)) × \(inches(height)) in"
        }
        return name.map { "\(text) (\($0)\(width > height ? ", sideways" : ""))" } ?? text
    }

    private static func date(_ s: String?) -> String? {
        guard let s, TitleGuess.day(pdfDate: s) != nil else { return nil }
        let digits = String(s.drop { !$0.isNumber }.prefix { $0.isNumber }.prefix(14))
        let rest = s.drop { !$0.isNumber }.drop { $0.isNumber }
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = String("yyyyMMddHHmmss".prefix(digits.count))
        if let sign = rest.first, sign == "+" || sign == "-" {
            let n = rest.dropFirst().split { !$0.isNumber }.compactMap { Int($0) }
            parse.timeZone = TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * ((n.first ?? 0) * 3600 + (n.dropFirst().first ?? 0) * 60))
        } else if rest.first == "Z" { parse.timeZone = TimeZone(identifier: "UTC") }
        guard let date = parse.date(from: digits) else { return TitleGuess.day(pdfDate: s) }
        let show = DateFormatter()
        show.dateStyle = .medium; show.timeStyle = digits.count >= 12 ? .short : .none
        return show.string(from: date)
    }

    private static func security(_ d: QPDFDocument) -> ReportSection {
        var rows = [ReportRow("Locked", d.isEncrypted ? "Yes" : "No")]
        if d.isEncrypted {
            let p = d.permissions
            func yes(_ v: Bool) -> String { v ? "Allowed" : "Not allowed" }
            rows += [ReportRow("Lock type", lock(d)), ReportRow("Printing", yes(p.print)), ReportRow("Copying text", yes(p.copy)), ReportRow("Editing", yes(p.modify)), ReportRow("Comments", yes(p.annotate)), ReportRow("Filling in forms", yes(p.fillForms))]
        }
        let signatures = signatureCount(d)
        rows.append(ReportRow("Digital signatures", signatures == 0 ? "None" : "\(signatures)"))
        return ReportSection("Security", rows)
    }
    private static func lock(_ d: QPDFDocument) -> String {
        guard let e = d.trailer["/Encrypt"] else { return "Password" }
        switch e["/V"]?.int ?? 0 {
        case 5: return "AES, 256 bit"
        case 4:
            let name = e["/StmF"]?.name ?? "/StdCF"
            return e["/CF"]?[name]?["/CFM"]?.name == "/AESV2" ? "AES, 128 bit" : "RC4, 128 bit (old and weak)"
        default: return "RC4, \(e["/Length"]?.int ?? 40) bit (old and weak)"
        }
    }
    private static func fields(_ d: QPDFDocument) -> [PDFObject] {
        var out: [PDFObject] = [], stack = d.root["/AcroForm"]?["/Fields"]?.array ?? [], steps = 0
        while let f = stack.popLast(), steps < 100_000 {
            steps += 1
            let kids = (f["/Kids"]?.array ?? []).filter { $0["/T"] != nil }
            if kids.isEmpty { out.append(f) } else { stack += kids }
        }
        return out
    }
    private static func signatureCount(_ d: QPDFDocument) -> Int { fields(d).filter { $0.inherited("/FT")?.name == "/Sig" && $0["/V"]?.isDictionary == true }.count }

    private static func content(_ d: QPDFDocument, _ s: Survey) -> ReportSection {
        let root = d.root
        var rows = [ReportRow("Pictures", "\(s.images)")]
        let fields = fields(d).filter { $0.inherited("/FT")?.name != "/Sig" }.count
        rows.append(ReportRow("Form fields", root["/AcroForm"]?["/XFA"] != nil ? "\(fields), as an XFA form" : "\(fields)"))
        rows.append(ReportRow("Comments", "\(s.comments)"))
        rows.append(ReportRow("Links", "\(s.links)"))
        rows.append(ReportRow("Attached files", "\(attachments(d).count)"))
        rows.append(ReportRow("Bookmarks", root["/Outlines"]?["/First"] != nil ? "Yes" : "No"))
        rows.append(ReportRow("Layers", "\(root["/OCProperties"]?["/OCGs"]?.count ?? 0)"))
        rows.append(ReportRow("Tagged for screen readers", root["/MarkInfo"]?["/Marked"]?.bool == true && root["/StructTreeRoot"] != nil ? "Yes" : "No"))
        if let v = root["/Lang"]?.string, !v.isEmpty { rows.append(ReportRow("Language", Locale.current.localizedString(forIdentifier: v) ?? v)) }
        rows.append(ReportRow("PDF/A", archive(d) ?? "No"))
        return ReportSection("Content", rows)
    }
    /// The PDF/A label a file gives itself, for example "Says it is PDF/A-2b". Nothing here checks whether that's true.
    private static func archive(_ d: QPDFDocument) -> String? {
        guard let xmp = d.root["/Metadata"]?.streamData().flatMap(XMPPacket.text), let at = xmp.range(of: "pdfaid:part") else { return nil }
        guard let part = xmp[at.upperBound...].prefix(12).first(where: \.isNumber) else { return nil }
        var level = ""
        if let c = xmp.range(of: "pdfaid:conformance") { level = xmp[c.upperBound...].prefix(6).first(where: \.isLetter).map { $0.lowercased() } ?? "" }
        return "Says it is PDF/A-\(part)\(level)"
    }

    // MARK: Survey

    private struct Survey { var fonts: [String: Bool] = [:]; var images = 0, comments = 0, links = 0 }

    private static func survey(_ d: QPDFDocument) -> Survey {
        var out = Survey(), seen = Set<Int>()
        func font(_ f: PDFObject) {
            let inner = f["/DescendantFonts"]?.array?.first ?? f
            var name = String((f["/BaseFont"]?.name ?? inner["/BaseFont"]?.name ?? "/Unnamed").dropFirst())
            // Six capitals and a plus mark a font with only the used letters.
            if name.count > 7, Array(name)[6] == "+" { name = String(name.dropFirst(7)) }
            let details = inner["/FontDescriptor"]
            let included = f["/Subtype"]?.name == "/Type3" || ["/FontFile", "/FontFile2", "/FontFile3"].contains { details?[$0] != nil }
            out.fonts[name] = (out.fonts[name] ?? true) && included
        }
        func resources(_ r: PDFObject?, _ depth: Int) {
            guard let r, depth < 10 else { return }
            if r.isIndirect, !seen.insert(r.objectID).inserted { return }
            if let fonts = r["/Font"] { for key in fonts.keys { if let f = fonts[key], f.isDictionary, !f.isIndirect || seen.insert(f.objectID).inserted { font(f) } } }
            for group in ["/XObject", "/Pattern"] {
                guard let items = r[group] else { continue }
                for key in items.keys {
                    guard let x = items[key], x.isStream || x.isDictionary, !x.isIndirect || seen.insert(x.objectID).inserted else { continue }
                    if x["/Subtype"]?.name == "/Image" { out.images += 1 } else { resources(x["/Resources"], depth + 1) }
                }
            }
        }
        for i in 0..<d.pageCount {
            let page = d.page(i)
            resources(page.inherited("/Resources"), 0)
            for a in page["/Annots"]?.array ?? [] {
                switch a["/Subtype"]?.name {
                case "/Link": out.links += 1
                case "/Widget", "/Popup", nil: break
                default: out.comments += 1
                }
                if let looks = a["/AP"]?["/N"], looks.isStream { resources(looks["/Resources"], 1) }
            }
        }
        resources(d.root["/AcroForm"]?["/DR"], 1)
        return out
    }

    // MARK: Attachments

    struct Attachment { var name: String; var spec: PDFObject; var stream: PDFObject
        var size: Int { stream["/Params"]?["/Size"]?.int ?? stream.streamData()?.count ?? stream["/Length"]?.int ?? 0 }
    }

    /// Files attached to the document, to its pages as pins, or to parts of it. Names are unique.
    static func attachments(_ d: QPDFDocument) -> [Attachment] {
        var out: [Attachment] = [], seen = Set<Int>(), names = Set<String>()
        func add(_ spec: PDFObject?, _ key: String?) {
            guard let spec, spec.isDictionary, let files = spec["/EF"], let stream = files["/UF"] ?? files["/F"] ?? files.keys.compactMap({ files[$0] }).first, stream.isStream else { return }
            if stream.isIndirect, !seen.insert(stream.objectID).inserted { return }
            let path = spec["/UF"]?.string ?? spec["/F"]?.string ?? key ?? "Attachment"
            let name = safe(path), dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
            var unique = name, n = 2
            while !names.insert(unique).inserted { unique = "\(name[..<dot]) \(n)\(name[dot...])"; n += 1 }
            out.append(Attachment(name: unique, spec: spec, stream: stream))
        }
        for (key, spec) in tree(d.root["/Names"]?["/EmbeddedFiles"]) { add(spec, key) }
        for spec in d.root["/AF"]?.array ?? [] { add(spec, nil) }
        for i in 0..<d.pageCount { for a in d.page(i)["/Annots"]?.array ?? [] where a["/Subtype"]?.name == "/FileAttachment" { add(a["/FS"], nil) } }
        return out
    }
    /// A file name without folders, so an attachment can't be saved anywhere but where it belongs.
    static func safe(_ path: String) -> String {
        let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? ""
        let clean = String(String.UnicodeScalarView(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces)
        let shown = clean.drop { $0 == "." }
        return shown.isEmpty ? "Attachment" : String(shown.suffix(200))
    }
    /// All entries of a name tree.
    static func tree(_ node: PDFObject?) -> [(String, PDFObject)] {
        guard let node else { return [] }
        var out: [(String, PDFObject)] = [], stack = [node], seen = Set<Int>()
        while let n = stack.popLast() {
            if n.isIndirect, !seen.insert(n.objectID).inserted { continue }
            if let names = n["/Names"]?.array { for i in stride(from: 0, to: names.count - 1, by: 2) { out.append((names[i].string ?? "", names[i + 1])) } }
            stack += (n["/Kids"]?.array ?? []).reversed()
        }
        return out
    }

    public static func attachments(_ file: InputFile) throws -> [(name: String, size: Int)] { attachments(try PDFSource.structure(file)).map { ($0.name, $0.size) } }
    /// True if the file opens as a portfolio, a cover with a list of the files inside.
    public static func isPortfolio(_ file: InputFile) throws -> Bool { try PDFSource.structure(file).root["/Collection"] != nil }

    /// Saves one attached file in `folder` and returns where it is. An existing file is never replaced.
    public static func extract(_ name: String, from file: InputFile, to folder: URL) throws -> URL {
        let document = try PDFSource.structure(file)
        guard let found = attachments(document).first(where: { $0.name == name }) else { throw ToolError("This file isn't there any more", "Open the PDF again to see what's inside.") }
        guard let data = found.stream.streamData() ?? (found.stream.filters.last == "/DCTDecode" ? found.stream.streamData(.raw) : nil) else { throw ToolError("\(name) couldn't be saved", "It's damaged inside the PDF.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let whole = URL(fileURLWithPath: found.name), ext = whole.pathExtension, base = whole.deletingPathExtension().lastPathComponent
        var url = folder.appendingPathComponent(found.name), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1 }
        try data.write(to: url, options: .atomic)
        return url
    }
}
