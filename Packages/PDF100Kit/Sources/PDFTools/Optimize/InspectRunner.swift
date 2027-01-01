import Foundation
import QPDFKit
import ToolModel
import UniformTypeIdentifiers

/// Tool 100: add and remove attached files, and show a file as a portfolio.
struct InspectRunner: ToolRunner {
    static let tools: [ToolID] = ["inspect"]
    init() {}

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard let file = job.files.first else { throw ToolError.noPages }
        var add: [URL] = [], remove: [String] = []
        if case let .attachments(a, r) = job.payload { add = a; remove = r }
        let document = try PDFSource.structure(file)
        let notes = Saved.warnings(document, file)
        var tips: [String] = []
        var items = Inspector.attachments(document)
        let gone = Set(remove), dropped = items.filter { gone.contains($0.name) }
        items.removeAll { gone.contains($0.name) }
        for (n, url) in add.enumerated() {
            try Task.checkCancellation()
            items.append(try attach(url, document, taken: Set(items.map(\.name))))
            job.report(ToolProgress(Double(n + 1) / Double(add.count + 1), "File \(n + 1) of \(add.count)"))
        }
        if !dropped.isEmpty { forget(dropped, document) }
        write(items, document)

        let portfolio = job.options.bool("portfolio"), was = document.root["/Collection"] != nil
        var options = QPDFWriteOptions()
        if portfolio {
            if items.isEmpty { throw ToolError("Add a file first", "There are no files inside to show yet.") }
            if !was { document.root["/Collection"] = try document.parse("<< /Type /Collection /View /D /Schema << /FileName << /Type /CollectionField /Subtype /F /N (Name) /O 0 >> /Size << /Type /CollectionField /Subtype /Size /N (Size) /O 1 >> >> /Sort << /S /FileName /A true >> >>") }
            options.minimumVersion = "1.7"
            tips.append("Adobe apps show the files inside first. Others show the pages and keep the files inside.")
        } else if was { document.root["/Collection"] = nil }
        try document.check()
        let url = job.output(file.name, "pdf")
        try document.write(to: url, options)
        var parts: [String] = []
        if !add.isEmpty { parts.append("Added \(add.count) \(add.count == 1 ? "file" : "files").") }
        if !dropped.isEmpty { parts.append("Removed \(dropped.count) \(dropped.count == 1 ? "file" : "files").") }
        if portfolio, !was { parts.append("It now shows the files inside first.") }
        if !portfolio, was { parts.append("It now opens with its pages again.") }
        let rows = items.map { ReportRow($0.name, Bytes.text($0.size)) }
        return ToolResult(files: [url], message: parts.isEmpty ? "Nothing changed." : parts.joined(separator: " "), notes: notes, tips: tips, report: rows.isEmpty ? [] : [ReportSection("Attached files", rows)])
    }

    private func attach(_ url: URL, _ document: QPDFDocument, taken: Set<String>) throws -> Inspector.Attachment {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ToolError.unreadable(url.lastPathComponent) }
        let whole = Inspector.safe(url.lastPathComponent), path = URL(fileURLWithPath: whole), ext = path.pathExtension, base = path.deletingPathExtension().lastPathComponent
        var name = whole, n = 2
        while taken.contains(name) { name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"; n += 1 }
        let stream = document.newStream(data)
        stream["/Type"] = document.newName("/EmbeddedFile")
        if let type = UTType(filenameExtension: ext)?.preferredMIMEType { stream["/Subtype"] = document.newName("/" + type) }
        stream["/Params"] = document.newDictionary(["/Size": document.newInt(data.count), "/ModDate": document.newString(FileInfo.stamp())])
        let spec = document.makeIndirect(document.newDictionary(["/Type": document.newName("/Filespec"), "/F": document.newString(name), "/UF": document.newString(name), "/EF": document.newDictionary(["/F": stream, "/UF": stream])]))
        return Inspector.Attachment(name: name, spec: spec, stream: stream)
    }

    /// Removes pins on pages and other references, so the data really leaves the file.
    private func forget(_ dropped: [Inspector.Attachment], _ document: QPDFDocument) {
        let ids = Set(dropped.map(\.stream.objectID))
        func isDropped(_ spec: PDFObject?) -> Bool {
            guard let files = spec?["/EF"] else { return false }
            return files.keys.contains { key in files[key].map { $0.isIndirect && ids.contains($0.objectID) } ?? false }
        }
        if let related = document.root["/AF"]?.array {
            let rest = related.filter { !isDropped($0) }
            document.root["/AF"] = rest.isEmpty ? nil : document.newArray(rest)
        }
        for i in 0..<document.pageCount {
            guard let marks = document.page(i)["/Annots"]?.array, marks.contains(where: { isDropped($0["/FS"]) }) else { continue }
            document.page(i)["/Annots"] = document.newArray(marks.filter { !isDropped($0["/FS"]) })
        }
    }

    /// Rebuilds the list of attached files. Pins on pages stay where they are and aren't listed twice.
    private func write(_ items: [Inspector.Attachment], _ document: QPDFDocument) {
        var pinned = Set<Int>()
        for i in 0..<document.pageCount { for a in document.page(i)["/Annots"]?.array ?? [] { if let f = a["/FS"]?["/EF"] { for key in f.keys { if let s = f[key] { pinned.insert(s.objectID) } } } } }
        let listed = items.filter { !pinned.contains($0.stream.objectID) }
        guard !listed.isEmpty || document.root["/Names"]?["/EmbeddedFiles"] != nil else { return }
        let names = document.root["/Names"] ?? document.newDictionary()
        if listed.isEmpty { names["/EmbeddedFiles"] = nil } else {
            // Readers search this list by comparing bytes, so it has to be in that order.
            let sorted = listed.map { (key: document.newString($0.name), item: $0) }.sorted { a, b in (a.key.bytes ?? Data()).lexicographicallyPrecedes(b.key.bytes ?? Data()) }
            names["/EmbeddedFiles"] = document.newDictionary(["/Names": document.newArray(sorted.flatMap { [$0.key, $0.item.spec] })])
        }
        document.root["/Names"] = names.keys.isEmpty ? nil : names
    }
}
