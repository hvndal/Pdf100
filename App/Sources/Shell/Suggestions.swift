import Foundation
import ToolModel

/// What the app noticed about one file. Gathered on the device by `FileReader`.
struct FileTraits: Equatable, Sendable {
    var kind: FileKind?
    var bytes = 0
    var pages: Int?
    /// It has a password that hasn't been entered.
    var isLocked = false
    /// It has a password, and the person entered it.
    var isUnlocked = false
    var isDamaged = false
    /// False if none of the pages that were checked had any text.
    var hasText = true
    /// The pages are pictures of paper.
    var isScan = false
    /// Form boxes someone can fill in, and how many of them are signature boxes.
    var formFields = 0
    var signatureFields = 0
    var chapters = 0
    /// Highlights, notes and drawings.
    var notes = 0
}

/// Something to do before a tool can take the files.
enum Preparation: Equatable, Sendable {
    case none
    /// Pictures of several kinds become JPGs, so one tool can take them all.
    case imagesToJPG
    /// Pictures become PDFs, so they can be joined with other PDFs.
    case imagesToPDF
}

/// A tool worth offering for the files on screen, and why.
struct Suggestion: Identifiable, Equatable, Sendable {
    let tool: ToolID
    let title: String
    let reason: String
    var preparation = Preparation.none
    var id: ToolID { tool }
}

/// Picks at most three tools for the files on screen. Each comes with a reason that is true of these files.
enum Suggestions {
    static let limit = 3
    /// From here on, most mail services refuse the file.
    static let largeForEmail = 20_000_000
    static let slowToSend = 8_000_000

    static func pick(for files: [FileTraits], limit: Int = limit) -> [Suggestion] {
        var seen: Set<ToolID> = []
        let n = files.count, all = n == 1 ? one(files[0]) : several(files)
        let able = Set(Tool.taking(files.compactMap(\.kind), count: n).map(\.id))
        let usable = all.compactMap { s -> Suggestion? in
            guard let tool = Catalog.tool(s.tool), seen.insert(s.tool).inserted, s.preparation != .none || able.contains(s.tool) else { return nil }
            guard n > tool.input.max else { return s }
            return Suggestion(tool: s.tool, title: s.title, reason: "Takes the first \(tool.input.max) of your \(n) files", preparation: s.preparation)
        }
        return Array(usable.prefix(limit))
    }

    // MARK: One file

    private static func one(_ f: FileTraits) -> [Suggestion] {
        guard let kind = f.kind else { return [] }
        if kind == .pdf { return pdf(f) }
        if FileKind.images.contains(kind) {
            return [Suggestion(tool: maker(for: kind), title: "Make a PDF", reason: kind == .tiff || kind == .gif ? "Every picture inside gets its own page" : "Turn this picture into a page"),
                    Suggestion(tool: "ocr-text", title: "Copy the text", reason: "Reads the words in the picture")]
        }
        return Catalog.all.filter { $0.input.kinds.contains(kind) }.map { Suggestion(tool: $0.id, title: $0.name, reason: $0.summary) }
    }

    private static func pdf(_ f: FileTraits) -> [Suggestion] {
        if f.isDamaged { return [Suggestion(tool: "repair", title: "Repair", reason: "This file has trouble opening")] }
        if f.isLocked { return [Suggestion(tool: "unlock", title: "Remove the password", reason: "It opens with a password")] }
        var list: [Suggestion] = []
        let pages = f.pages ?? 1, size = Wording.size(f.bytes)
        if f.isUnlocked { list.append(Suggestion(tool: "unlock", title: "Remove the password", reason: "Save a copy that opens without it")) }
        let blanks = f.formFields - f.signatureFields
        if blanks > 0 { list.append(Suggestion(tool: "fill-form", title: "Fill the form", reason: "It has \(Wording.count(blanks, "box", "boxes")) to fill in")) }
        if f.signatureFields > 0 { list.append(Suggestion(tool: "sign", title: "Sign", reason: "It has a place for a signature")) }
        if !f.hasText { list.append(Suggestion(tool: "ocr", title: "Make searchable", reason: "The text can't be selected yet")) }
        if f.bytes >= largeForEmail {
            list.append(Suggestion(tool: "compress", title: "Compress", reason: "\(size) is large for email"))
        } else if f.bytes >= slowToSend {
            list.append(Suggestion(tool: "compress", title: "Compress", reason: "\(size) is slow to send"))
        }
        if f.isScan { list.append(Suggestion(tool: "clean-scan", title: "Clean up the scan", reason: "Takes out shadows and gray paper")) }
        if f.chapters > 1, pages >= 20 { list.append(Suggestion(tool: "split-bookmarks", title: "Split by chapters", reason: "It has \(f.chapters) chapters")) }
        if f.notes > 0 { list.append(Suggestion(tool: "flatten", title: "Lock in the notes", reason: "\(Wording.count(f.notes, "note or mark", "notes and marks")) can still be changed")) }
        // Nothing special about the file is left to say, so offer what people do most.
        list.append(Suggestion(tool: "sign", title: "Sign", reason: "Add your signature"))
        if pages >= 20 { list.append(Suggestion(tool: "extract", title: "Extract pages", reason: "Keep only the ones you need of \(pages)")) }
        if f.bytes >= 1_000_000 { list.append(Suggestion(tool: "compress", title: "Compress", reason: "Make \(size) smaller")) }
        list.append(Suggestion(tool: "annotate", title: "Highlight and draw", reason: "Mark what matters"))
        if f.hasText { list.append(Suggestion(tool: "to-word", title: "PDF to Word", reason: "Change the text in Word")) }
        return list
    }

    // MARK: Several files

    private static func several(_ files: [FileTraits]) -> [Suggestion] {
        guard !files.isEmpty else { return [] }
        let kinds = Set(files.compactMap(\.kind)), n = files.count
        guard files.allSatisfy({ $0.kind != nil }) else { return [] }
        if kinds == [.pdf] { return pdfs(files) }
        if kinds.isSubset(of: Set(FileKind.images)) {
            let mixed = kinds.count > 1
            return [Suggestion(tool: mixed ? "from-jpg" : maker(for: files[0].kind ?? .jpg), title: "Make one PDF", reason: "All \(n) pictures, in the order you choose", preparation: mixed ? .imagesToJPG : .none),
                    Suggestion(tool: "ocr-text", title: "Copy the text", reason: "Reads the words in each picture")]
        }
        if kinds.contains(.pdf), kinds.isSubset(of: Set(FileKind.images + [.pdf])) {
            guard !files.contains(where: \.isLocked) else { return [] }
            return [Suggestion(tool: "merge", title: "Merge into one PDF", reason: "The pictures become pages too", preparation: .imagesToPDF)]
        }
        return Tool.taking(Array(kinds), count: n).map { Suggestion(tool: $0.id, title: $0.name, reason: $0.summary) }
    }

    private static func pdfs(_ files: [FileTraits]) -> [Suggestion] {
        let n = files.count, total = files.reduce(0) { $0 + $1.bytes }, unread = files.filter { !$0.hasText }.count
        var list = [Suggestion(tool: "merge", title: "Merge into one PDF", reason: n == 2 ? "Combine both in the order you choose" : "Combine all \(n) in the order you choose")]
        if n == 2, let a = files[0].pages, let b = files[1].pages, abs(a - b) <= 1 {
            if files.allSatisfy(\.isScan), a > 1 {
                list.append(Suggestion(tool: "interleave", title: "Mix two scans", reason: "If one has the fronts and one has the backs"))
            } else if files.allSatisfy(\.hasText) {
                list.append(Suggestion(tool: "compare", title: "Compare them", reason: "They're about the same length. See what changed"))
            }
        }
        list.append(Suggestion(tool: "compress", title: "Compress all", reason: total >= largeForEmail ? "\(Wording.size(total)) is large for email" : "Shrink each file"))
        if unread > 0 { list.append(Suggestion(tool: "ocr", title: "Make all searchable", reason: unread == n ? "The text can't be selected yet" : "The text in \(unread) of them can't be selected yet")) }
        list.append(Suggestion(tool: "encrypt", title: "Protect all", reason: "Add the same password to each"))
        return list
    }

    /// The "… to PDF" tool for a kind of picture.
    static func maker(for kind: FileKind) -> ToolID {
        Catalog.tools(in: .create).first { $0.input.kinds == [kind] }?.id ?? "from-jpg"
    }
}

extension Tool {
    /// True if this tool can open these files as they are.
    func accepts(_ kinds: [FileKind], count: Int) -> Bool {
        count >= max(1, input.min) && count <= input.max && !kinds.isEmpty && kinds.allSatisfy(input.kinds.contains)
    }
    /// The tools for some files. If there are too many files for any tool, the ones that take most of them, because a tool leaves out the rest and says so.
    static func taking(_ kinds: [FileKind], count: Int) -> [Tool] {
        let able = Catalog.all.filter { $0.accepts(kinds, count: count) }
        let most = Catalog.all.filter { $0.accepts(kinds, count: $0.input.max) }.map(\.input.max).max() ?? 0
        guard able.isEmpty, most > 1, count > most else { return able }
        return Catalog.all.filter { $0.input.max == most && $0.accepts(kinds, count: most) }
    }
}
