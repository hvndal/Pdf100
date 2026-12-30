import Foundation
import QPDFKit
import ToolModel

/// Title, author, subject and keywords of a file, for filling in forms.
public enum FileInfo {
    /// Keys are title, author, subject and keywords. Missing values are left out.
    public static func read(_ file: InputFile) throws -> [String: String] { read(try PDFSource.structure(file)) }

    static func read(_ document: QPDFDocument) -> [String: String] {
        var out = document.root["/Metadata"]?.streamData().flatMap(XMPPacket.text).map(XMPPacket.read) ?? [:]
        for (key, name) in [("title", "Title"), ("author", "Author"), ("subject", "Subject"), ("keywords", "Keywords")] {
            if let v = document.info(name)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { out[key] = v }
        }
        return out
    }
    /// A date in the form PDF uses.
    static func stamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMddHHmmss"
        return "D:\(f.string(from: date))Z"
    }
}

/// Tools 95 and 96: remove hidden data, and edit file info.
struct PrivacyRunner: ToolRunner {
    static let tools: [ToolID] = ["scrub", "metadata"]
    init() {}
    func run(_ job: ToolJob) async throws -> ToolResult {
        job.tool == "scrub" ? try await scrub(job) : try await edit(job)
    }

    // MARK: File info

    private func edit(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError.noPages }
        let document = try PDFSource.structure(file), notes = Saved.warnings(document, file)
        func value(_ id: String) -> String { job.options.string(id).trimmingCharacters(in: .whitespacesAndNewlines) }
        let title = value("title"), author = value("author"), subject = value("subject"), keywords = value("keywords")
        for (name, v) in [("Title", title), ("Author", author), ("Subject", subject), ("Keywords", keywords)] { document.setInfo(name, v.isEmpty ? nil : v) }
        let now = Date()
        document.setInfo("ModDate", FileInfo.stamp(now))
        let old = document.root["/Metadata"]?.streamData().flatMap(XMPPacket.text)
        let packet = document.newStream(Data(XMPPacket.updated(old, title: title, author: author, subject: subject, keywords: keywords, now: now).utf8))
        packet["/Type"] = document.newName("/Metadata"); packet["/Subtype"] = document.newName("/XML")
        document.root["/Metadata"] = packet
        try Task.checkCancellation()
        let url = job.output(file.name, "pdf")
        try document.write(to: url)
        job.report(ToolProgress(1, "Saving"))
        return ToolResult(files: [url], message: "The file info is saved.", notes: notes)
    }

    // MARK: Hidden data

    private struct Made { var url: URL; var found: Bool; var section: ReportSection; var notes: [String] }

    private func scrub(_ job: ToolJob) async throws -> ToolResult {
        let batch = try await Batch<Made>.run(job) { file, report in
            let document = try PDFSource.structure(file)
            var notes = Saved.warnings(document, file)
            var scrubber = Scrubber(document)
            scrubber.countRevisions(try Data(contentsOf: file.url, options: .mappedIfSafe))
            try scrubber.run { report($0, $1) }
            notes += scrubber.notes(for: file.name)
            let url = job.output("\(file.name) without hidden data", "pdf")
            try document.write(to: url)
            let rows = scrubber.rows
            return Made(url: url, found: !rows.isEmpty, section: ReportSection(job.files.count == 1 ? "Removed" : "Removed from \(file.name)", rows.isEmpty ? [ReportRow("Hidden data", "None found")] : rows), notes: notes)
        }
        let n = batch.done.filter(\.value.found).count
        let message = n == 0 ? "No hidden data was found." : batch.done.count == 1 ? "The hidden data is gone." : "Removed hidden data from \(n) \(n == 1 ? "file" : "files")."
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: batch.done.flatMap(\.value.notes) + batch.notes, report: batch.done.map(\.value.section))
    }
}

/// Walks through every object of a file and takes out what people don't see.
struct Scrubber {
    private let document: QPDFDocument
    private var info: [ReportRow] = []
    private var counts: [String: Int] = [:]
    private var revisions = 0, comments = 0, hadArchiveLabel = false
    private var hadLocation = false

    init(_ document: QPDFDocument) { self.document = document }

    private mutating func add(_ what: String, _ n: Int = 1) { counts[what, default: 0] += n }

    /// Files saved with changes at the end still contain what they looked like before.
    mutating func countRevisions(_ data: Data) {
        var n = 0, at = data.startIndex
        let mark = Data("startxref".utf8)
        while let r = data.range(of: mark, in: at..<data.endIndex) { n += 1; at = r.upperBound }
        revisions = max(0, n - (document.isLinearized ? 2 : 1))
    }

    mutating func run(_ report: (Int, Int) -> Void) throws {
        let trailer = document.trailer, root = document.root
        let names = ["/Title": "Title", "/Author": "Author", "/Subject": "Subject", "/Keywords": "Keywords", "/Creator": "Made with", "/Producer": "Saved with", "/CreationDate": "Created", "/ModDate": "Changed"]
        if let old = trailer["/Info"] {
            for key in old.keys {
                guard let v = old[key]?.string ?? old[key]?.name, !v.isEmpty else { continue }
                let date = key.hasSuffix("Date") ? TitleGuess.day(pdfDate: v) : nil
                info.append(ReportRow(names[key] ?? String(key.dropFirst()), date ?? v))
            }
        }
        // Without the old ID the file gets a fresh one and can't be matched to earlier copies.
        for key in ["/Info", "/ID", "/DocChecksum", "/AdditionalStreams"] { trailer[key] = nil }
        if let xmp = root["/Metadata"]?.streamData().flatMap(XMPPacket.text), xmp.contains("pdfaid") { hadArchiveLabel = true }
        if root["/PieceInfo"]?["/SearchIndex"] != nil { add("Search index") }
        for key in ["/SpiderInfo", "/Perms"] where root[key] != nil { root[key] = nil; add("Private data of other apps") }
        // Certificates of the people who signed.
        if root["/DSS"] != nil { root["/DSS"] = nil; add("Signature details") }
        if let tree = root["/Names"] {
            if tree["/JavaScript"] != nil { tree["/JavaScript"] = nil; add("Scripts") }
            for key in ["/IDS", "/URLS"] where tree[key] != nil { tree[key] = nil; add("Web addresses it was saved from") }
        }
        if let form = root["/AcroForm"], form["/XFA"] != nil, (form["/Fields"]?.count ?? 0) > 0 { form["/XFA"] = nil; add("Second copy of the form") }

        // Every page is a step, the rest of the file is one more.
        let count = document.pageCount
        var seen = Set<Int>()
        for i in 0..<count {
            try Task.checkCancellation()
            try walk(document.page(i), &seen)
            report(i + 1, count + 1)
        }
        try walk(root, &seen)
        if counts["Signature details"] != nil, let form = root["/AcroForm"] { form["/SigFlags"] = nil }
        try document.check()
        report(count + 1, count + 1)
    }

    private mutating func walk(_ start: PDFObject, _ seen: inout Set<Int>) throws {
        var stack = [start], steps = 0
        while let object = stack.popLast() {
            steps += 1
            if steps % 2000 == 0 { try Task.checkCancellation() }
            if object.isIndirect, !seen.insert(object.objectID).inserted { continue }
            if let items = object.array { stack += items.filter { $0.isArray || $0.isDictionary || $0.isStream }; continue }
            guard object.isDictionary || object.isStream else { continue }
            try clean(object)
            for key in object.keys {
                guard let v = object[key], v.isArray || v.isDictionary || v.isStream else { continue }
                stack.append(v)
            }
        }
    }

    private mutating func clean(_ o: PDFObject) throws {
        if let m = o["/Metadata"], m.isStream { o["/Metadata"] = nil; add("Extended file info") }
        if o["/PieceInfo"] != nil { o["/PieceInfo"] = nil; add("Private data of other apps") }
        if o["/LastModified"] != nil { o["/LastModified"] = nil; add("Dates on pages and pictures") }
        if o["/Thumb"] != nil { o["/Thumb"] = nil; add("Small previews of pages") }
        for key in ["/A", "/OpenAction", "/Next"] where o[key]?["/S"]?.name == "/JavaScript" { o[key] = nil; add("Scripts") }
        // An action can be followed by a list of others.
        if let next = o["/Next"]?.array {
            let rest = next.filter { $0["/S"]?.name != "/JavaScript" }
            if rest.count < next.count { o["/Next"] = rest.isEmpty ? nil : document.newArray(rest); add("Scripts", next.count - rest.count) }
        }
        if let triggers = o["/AA"] {
            for key in triggers.keys where triggers[key]?["/S"]?.name == "/JavaScript" { triggers[key] = nil; add("Scripts") }
            if triggers.keys.isEmpty { o["/AA"] = nil }
        }
        // Actions that play a film can carry a script of their own.
        if o["/S"]?.name != nil, o["/JS"] != nil { o["/JS"] = nil; add("Scripts") }
        // Who signed, when, where and why. The picture of the signature on the page stays.
        if let v = o["/V"], v.isDictionary, v["/ByteRange"] != nil || v["/Type"]?.name == "/Sig" || (o["/FT"] ?? o.inherited("/FT"))?.name == "/Sig" { o["/V"] = nil; add("Signature details") }
        if let embedded = o["/EF"], embedded.isDictionary {
            for key in embedded.keys {
                guard let details = embedded[key]?["/Params"] else { continue }
                for date in ["/CreationDate", "/ModDate", "/Mac"] where details[date] != nil { details[date] = nil; add("Dates on attached files") }
            }
            for key in ["/F", "/UF", "/DOS", "/Mac", "/Unix"] {
                guard let path = o[key]?.string, let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last, name.count < path.count else { continue }
                o[key] = document.newString(String(name)); add("Folder names of attached files")
            }
        }
        if o["/Rect"] != nil, let kind = o["/Subtype"]?.name {
            if o["/M"] != nil { o["/M"] = nil; add("Dates on comments and links") }
            if kind != "/Widget" {
                if o["/CreationDate"] != nil { o["/CreationDate"] = nil; add("Dates on comments and links") }
                if o["/T"] != nil { o["/T"] = nil; add("Names on comments") }
                o["/NM"] = nil
                if kind != "/Link", kind != "/Popup" { comments += 1 }
            }
        }
        if o.isStream, o["/Subtype"]?.name == "/Image" { cleanPicture(o) }
    }

    /// Photos carry their own notes, often with the place they were taken. The picture data stays as it is.
    private mutating func cleanPicture(_ o: PDFObject) {
        let filters = o.filters
        guard let last = filters.last, last == "/DCTDecode" || last == "/JPXDecode", filters.count <= 2, var data = o.streamData(.raw) else { return }
        if filters.count == 2 {
            guard let inner = document.newStream(data, filter: filters[0]).streamData() else { return }
            data = inner
        }
        let parameters = o["/DecodeParms"].flatMap { $0.isArray ? ($0.count > 0 ? $0[$0.count - 1] : nil) : $0 }.flatMap { $0.isDictionary ? $0 : nil }
        if last == "/JPXDecode" {
            guard let clean = JPEG2000File.withoutHiddenData(data) else { return }
            o.setStream(clean, filter: last, parameters: parameters); add("Notes inside photos"); return
        }
        guard let clean = JPEGFile.withoutHiddenData(data) else { return }
        if clean.hadLocation { hadLocation = true; add("Places where photos were taken") }
        add(clean.hadCameraDetails ? "Camera details in photos" : "Notes inside photos")
        o.setStream(clean.data, filter: last, parameters: parameters)
    }

    var rows: [ReportRow] {
        var out = info
        for (name, n) in counts.sorted(by: { $0.key < $1.key }) { out.append(ReportRow(name, "\(n)")) }
        if revisions > 0 { out.append(ReportRow("Earlier versions of the file", "\(revisions)")) }
        return out
    }

    func notes(for name: String) -> [String] {
        var out: [String] = []
        let files = Inspector.attachments(document).count
        if files > 0 { out.append("\(name) still has \(files) attached \(files == 1 ? "file" : "files"). \(files == 1 ? "It" : "They") may contain hidden data of \(files == 1 ? "its" : "their") own.") }
        if comments > 0 { out.append("\(comments) \(comments == 1 ? "comment stays" : "comments stay") on the pages of \(name), without names and dates.") }
        if let off = document.root["/OCProperties"]?["/D"]?["/OFF"], off.count > 0 { out.append("\(name) has layers that are switched off. What's on them is still in the file.") }
        if counts["Scripts"] != nil, (document.root["/AcroForm"]?["/Fields"]?.count ?? 0) > 0 { out.append("Form fields in \(name) no longer calculate or check what's typed, because scripts were removed.") }
        if counts["Signature details"] != nil { out.append("If a signature shows a name or date on a page of \(name), it still does.") }
        if hadArchiveLabel { out.append("\(name) was marked as PDF/A. That mark is part of the hidden data, so it's gone too.") }
        return out
    }
}
