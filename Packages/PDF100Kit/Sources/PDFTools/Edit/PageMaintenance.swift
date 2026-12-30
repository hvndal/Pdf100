import Foundation
import QPDFKit
import ToolModel

/// Tool 83: makes form fields and notes part of the page.
struct FlattenRunner: ToolRunner {
    static let tools: [ToolID] = ["flatten"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var urls: [URL] = [], notes: [String] = [], fields = 0, marks = 0, unchanged: [String] = []
        try job.eachFile { file, send in
            let doc = try PDFSource.structure(file)
            guard doc.pageCount > 0 else { throw ToolError.damaged }
            let form = PDFForm(doc)
            if form.fields.isEmpty, form.hasXFA { throw FormReader.xfaOnly }
            let about = EditSupport.notes(doc), setter = EditSupport.setter(doc)
            let flattener = try Flattener(doc, setter: setter)
            for i in 0..<doc.pageCount {
                try Task.checkCancellation()
                try flattener.flatten(page: i)
                send(Double(i + 1) / Double(doc.pageCount), "Page \(i + 1) of \(doc.pageCount)")
            }
            guard flattener.fieldCount + flattener.annotationCount > 0 || !form.fields.isEmpty else { unchanged.append(file.name); return }
            flattener.finish()
            fields += flattener.fieldCount; marks += flattener.annotationCount
            notes += about
            if flattener.skipped > 0 { notes.append("\(EditSupport.count(flattener.skipped, "note", "notes")) in \(file.name) had no picture to keep, such as attached files or sounds, and \(flattener.skipped == 1 ? "was" : "were") removed.") }
            if let missing = EditSupport.missingLetters(setter) { notes.append(missing) }
            urls.append(try job.save(doc.write(), "\(file.name) flat"))
        }
        guard !urls.isEmpty else { return ToolResult(files: [], message: "There's nothing to flatten. \(job.files.count == 1 ? "This file has" : "These files have") no form fields or notes.") }
        for name in unchanged { notes.append("\(name) has no form fields or notes, so no copy was made.") }
        let parts = [fields > 0 ? EditSupport.count(fields, "field", "fields") : nil, marks > 0 ? EditSupport.count(marks, "note", "notes") : nil].compactMap { $0 }
        return ToolResult(files: urls, message: "\(parts.isEmpty ? "The form" : parts.joined(separator: " and ")) \(fields + marks > 1 ? "are" : "is") now part of the page.", notes: uniqueNotes(notes))
    }
}

/// Tool 88: removes highlights, comments and drawings that sit on top of the pages.
struct RemoveAnnotationsRunner: ToolRunner {
    static let tools: [ToolID] = ["remove-annotations"]
    /// Things people add while reading. Films, 3D models and printer's marks belong to the document.
    private static let notes: Set<String> = ["/Text", "/FreeText", "/Line", "/Square", "/Circle", "/Polygon", "/PolyLine", "/Highlight", "/Underline", "/Squiggly", "/StrikeOut",
                                             "/Stamp", "/Caret", "/Ink", "/Popup", "/FileAttachment", "/Sound", "/Redact", "/Projection"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let keepLinks = job.options.bool("keepLinks"), keepForms = job.options.bool("keepForms")
        var urls: [URL] = [], notes: [String] = [], total = 0, links = 0, fields = 0, unchanged: [String] = []
        try job.eachFile { file, send in
            let doc = try PDFSource.structure(file)
            guard doc.pageCount > 0 else { throw ToolError.damaged }
            let about = EditSupport.notes(doc)
            var changed = 0
            for i in 0..<doc.pageCount {
                try Task.checkCancellation()
                send(Double(i + 1) / Double(doc.pageCount), "Page \(i + 1) of \(doc.pageCount)")
                let page = doc.page(i)
                guard let list = page["/Annots"]?.array, !list.isEmpty else { continue }
                var kept: [PDFObject] = [], gone: [PDFObject] = []
                for a in list {
                    let type = a["/Subtype"]?.name ?? ""
                    if type == "/Link", !keepLinks { links += 1; changed += 1; gone.append(a) } else if type == "/Widget", !keepForms { fields += 1; changed += 1; gone.append(a) } else if Self.notes.contains(type) {
                        // A pop-up is the open window of another note, not a note of its own.
                        if type != "/Popup" { total += 1 }
                        changed += 1
                        gone.append(a)
                    } else { kept.append(a) }
                }
                for a in gone { DocumentRedaction.erase(a) }
                if kept.count != list.count { page["/Annots"] = kept.isEmpty ? nil : doc.newArray(kept) }
            }
            if !keepForms, doc.root["/AcroForm"] != nil { doc.root["/AcroForm"] = nil; changed += 1 }
            guard changed > 0 else { unchanged.append(file.name); return }
            notes += about
            urls.append(try job.save(doc.write(), "\(file.name) clean"))
        }
        guard !urls.isEmpty else { return ToolResult(files: [], message: "There's nothing to remove. \(job.files.count == 1 ? "This file has" : "These files have") no notes.") }
        for name in unchanged { notes.append("\(name) has no notes, so no copy was made.") }
        let parts = [total > 0 ? EditSupport.count(total, "note", "notes") : nil, links > 0 ? EditSupport.count(links, "link", "links") : nil, fields > 0 ? EditSupport.count(fields, "form field", "form fields") : nil].compactMap { $0 }
        return ToolResult(files: urls, message: parts.isEmpty ? "Notes removed." : "\(parts.joined(separator: ", ")) removed.", notes: uniqueNotes(notes))
    }
}

/// Reads the chapters of a file.
public enum BookmarkReader {
    public static func read(_ file: InputFile) throws -> [Bookmark] { convert(Outlines.read(try PDFSource.structure(file))) }

    /// Chapters that open a website or nothing at all get the page of their first part, or of the chapter before them.
    static func convert(_ items: [Outlines.Item]) -> [Bookmark] {
        var last = 0
        func first(_ i: Outlines.Item) -> Int? {
            if let p = i.page { return p }
            for c in i.children { if let p = first(c) { return p } }
            return nil
        }
        func walk(_ list: [Outlines.Item]) -> [Bookmark] {
            list.map { i in
                let page = first(i) ?? last
                last = page
                return Bookmark(title: i.title, page: page, children: walk(i.children))
            }
        }
        return walk(items)
    }
}

/// Tool 89: writes the chapter list.
struct BookmarksRunner: ToolRunner {
    static let tools: [ToolID] = ["bookmarks"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        guard case let .bookmarks(list) = job.payload else { throw ToolError("There are no chapters to save", "Add a chapter first.") }
        var notes = EditSupport.notes(doc)
        let before = Outlines.read(doc)
        func pageless(_ l: [Outlines.Item]) -> Int { l.reduce(0) { $0 + ($1.page == nil && $1.children.isEmpty ? 1 : 0) + pageless($1.children) } }
        if pageless(before) > 0 { notes.append("Some chapters in this file opened a website or nothing at all. They now open a page. Check them.") }
        var moved = 0, count = 0
        func convert(_ l: [Bookmark]) -> [Outlines.Item] {
            l.compactMap { b in
                let title = b.title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let page = min(max(0, b.page), doc.pageCount - 1)
                if page != b.page { moved += 1 }
                count += 1
                return Outlines.Item(title: title.isEmpty ? "Page \(page + 1)" : title, page: page, children: convert(b.children))
            }
        }
        let items = convert(list)
        if moved > 0 { notes.append("\(EditSupport.count(moved, "chapter", "chapters")) pointed past the last page and now \(moved == 1 ? "opens" : "open") the last page.") }
        Outlines.write(items, to: doc)
        // Shows the chapter list when the file is opened, as other apps do.
        if items.isEmpty { if doc.root["/PageMode"]?.name == "/UseOutlines" { doc.root["/PageMode"] = nil } } else if doc.root["/PageMode"] == nil { doc.root["/PageMode"] = doc.newName("UseOutlines") }
        job.report(ToolProgress(1, "Saving chapters"))
        let url = try job.save(doc.write(), "\(file.name) with chapters")
        return ToolResult(files: [url], message: items.isEmpty ? "All chapters removed." : "\(EditSupport.count(count, "chapter", "chapters")) saved.", notes: notes)
    }
}
