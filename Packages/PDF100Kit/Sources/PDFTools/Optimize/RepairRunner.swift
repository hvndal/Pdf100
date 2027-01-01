import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tool 99: bring damaged files back.
struct RepairRunner: ToolRunner {
    static let tools: [ToolID] = ["repair"]
    init() {}
    private struct Made { var url: URL; var fixed: Bool; var notes, tips: [String] }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let fast = job.options.bool("linearize")
        let batch = try await Batch<Made>.run(job) { file, report in
            let result = try Self.repair(Data(contentsOf: file.url), file, fast: fast) { report($0, $1) }
            let url = job.output("\(file.name) repaired", "pdf")
            try result.data.write(to: url, options: .atomic)
            return Made(url: url, fixed: result.fixed, notes: result.notes, tips: result.tips)
        }
        let n = batch.done.filter(\.value.fixed).count
        let message: String
        if n == 0 { message = fast ? "No damage was found. The copy loads faster on the web." : "No damage was found." } else { message = batch.done.count == 1 ? "The file is repaired." : "Repaired \(n) \(n == 1 ? "file" : "files")." }
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: batch.done.flatMap(\.value.notes) + batch.notes, tips: uniqueNotes(batch.done.flatMap(\.value.tips)))
    }

    struct Repaired {
        var data: Data
        var fixed: Bool
        /// What people have to check, and what is already right again.
        var notes, tips: [String]
    }

    static func repair(_ data: Data, _ file: InputFile, fast: Bool, report: (Int, Int) -> Void) throws -> Repaired {
        var options = QPDFWriteOptions()
        options.linearize = fast
        var lostLock = false
        for step in 0..<3 {
            try Task.checkCancellation()
            // First as it is, then with a new ending, then with a new list of pages.
            guard let candidate = step == 0 ? closed(data) : step == 1 ? withNewEnding(data) : withNewPageList(data) else { continue }
            do {
                let document = try QPDFDocument(data: candidate, password: file.password)
                let promised = document.root["/Pages"]?["/Count"]?.int ?? 0
                let count = document.pageCount
                guard count > 0, isUsable(document) else { continue }
                let found = document.takeWarnings()
                // A locked file whose ending is gone opens without a password, but its pages are still scrambled.
                if !document.isEncrypted, step > 0 || !found.isEmpty, hasLock(data) { lostLock = true; break }
                if step == 2 { restoreParents(document) }
                var notes = Saved.warnings(document, file), tips: [String] = []
                let out = try document.write(options)
                let problems = found + document.takeWarnings()
                // Downloads sometimes save other data in front of the PDF. Many readers refuse such a file.
                let stray = !data.starts(with: Data("%PDF-".utf8))
                if stray { tips.append("Data that didn't belong to \(file.name) was removed from its start.") }
                // Only hand over what the system can open too.
                guard let check = PDFDocument(data: out), check.pageCount > 0 else { continue }
                let (damage, fixed) = explain(problems, file.name)
                notes += damage; tips += fixed
                // A file that was cut off says nothing about what stood behind the cut, so only a person can tell.
                if step == 2 { notes.append("The list of pages in \(file.name) was lost. The pages were found one by one, so check their order.") } else if damage.isEmpty, candidate.count > data.count {
                    notes.append("The end of \(file.name) was missing and was made again. Check that nothing else is missing.")
                }
                if promised > count { notes.append("\(Saved.pages(promised - count)) of \(file.name) couldn't be brought back.") }
                report(1, 1)
                return Repaired(data: out, fixed: step > 0 || stray || !problems.isEmpty, notes: notes, tips: tips)
            } catch let e as QPDFError {
                if e.code == .wrongPassword { throw ToolError.locked }
            }
        }
        if let redrawn = try redraw(data, file, report, lostLock: lostLock) {
            var out = redrawn
            if fast, let document = try? QPDFDocument(data: redrawn), let quick = try? document.write(options) { out = quick }
            return Repaired(data: out, fixed: true, notes: ["\(file.name) was badly damaged, so its pages were drawn again. Links, bookmarks and form fields are lost."], tips: [])
        }
        if lostLock { throw ToolError("This file can't be repaired", "It was locked, and the part needed to unlock it is missing. Try to get the file again from where it came from.") }
        throw ToolError("This file can't be repaired", "Too much of it is missing. Try to get the file again from where it came from.")
    }

    /// At least one page must have a size and something to read.
    private static func isUsable(_ d: QPDFDocument) -> Bool {
        (0..<d.pageCount).contains { d.page($0).isDictionary && d.page($0).inherited("/MediaBox") != nil }
    }

    /// True if the bytes hold the entry that says how a PDF was locked.
    static func hasLock(_ data: Data) -> Bool {
        let key = Data("/Filter".utf8), name = Array("/Standard".utf8)
        var at = data.startIndex
        while let found = data.range(of: key, in: at..<data.endIndex) {
            at = found.upperBound
            var i = at
            while i < data.endIndex, isSpace(data[i]) { i += 1 }
            if data.endIndex - i >= name.count, data[i..<(i + name.count)].elementsEqual(name) { return true }
        }
        return false
    }

    /// What the engine's warnings mean. Only damaged content is something to check, the rest is right again.
    static func explain(_ warnings: [String], _ name: String) -> (notes: [String], tips: [String]) {
        var index = false, content = false, pages = false, other = false
        for w in warnings.map({ $0.lowercased() }) {
            if w.contains("xref") || w.contains("cross-reference") || w.contains("startxref") || w.contains("trailer") || w.contains("file is damaged") || w.contains("header") { index = true } else if w.contains("stream") || w.contains("inflate") || w.contains("decod") || w.contains("filter") { content = true } else if w.contains("page") || w.contains("kids") { pages = true } else { other = true }
        }
        var tips: [String] = []
        if index { tips.append("The index of the file was broken and was built again.") }
        if pages { tips.append("The list of pages had mistakes, which are corrected.") }
        if other { tips.append("Some entries weren't valid and were corrected.") }
        return (content ? ["Some content in \(name) was damaged, and some text or pictures may be missing. Check the pages."] : [], tips)
    }

    // MARK: Rebuilding

    /// Object numbers of all dictionaries with a certain type, found by reading the bytes. Later versions of an object replace earlier ones.
    static func objects(_ data: Data, type: String) -> [(id: Int, generation: Int)] {
        let key = Data("/Type".utf8), name = Array("/\(type)".utf8), start = Data("obj".utf8)
        var out: [(id: Int, generation: Int)] = [], at = data.startIndex
        while let found = data.range(of: key, in: at..<data.endIndex) {
            at = found.upperBound
            var i = found.upperBound
            while i < data.endIndex, isSpace(data[i]) { i += 1 }
            guard data.endIndex - i > name.count, data[i..<(i + name.count)].elementsEqual(name) else { continue }
            let next = data[i + name.count]
            // "/Page" must not match "/Pages".
            if (next >= 65 && next <= 90) || (next >= 97 && next <= 122) { continue }
            let from = max(data.startIndex, found.lowerBound - 20_000)
            guard let head = data.range(of: start, options: .backwards, in: from..<found.lowerBound) else { continue }
            guard let (id, generation) = numbers(data, before: head.lowerBound) else { continue }
            if let old = out.firstIndex(where: { $0.id == id }) { out[old] = (id, generation) } else { out.append((id, generation)) }
        }
        return out
    }
    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (c >= 9 && c <= 13) || c == 0 }
    /// Two numbers stand before "obj": the object's number and its generation. After "endobj" there are none.
    private static func numbers(_ data: Data, before end: Int) -> (id: Int, generation: Int)? {
        var j = end
        func number() -> Int? {
            while j > data.startIndex, isSpace(data[j - 1]) { j -= 1 }
            var value = 0, scale = 1, digits = 0
            while j > data.startIndex, data[j - 1] >= 48, data[j - 1] <= 57, digits < 9 { j -= 1; value += Int(data[j] - 48) * scale; scale *= 10; digits += 1 }
            return digits > 0 ? value : nil
        }
        guard let generation = number(), let id = number(), id > 0 else { return nil }
        return (id, generation)
    }
    private static func highestObject(_ data: Data) -> Int {
        var most = 0, at = data.startIndex
        while let r = data.range(of: Data("obj".utf8), in: at..<data.endIndex) { at = r.upperBound; most = max(most, numbers(data, before: r.lowerBound)?.id ?? 0) }
        return most
    }
    /// The engine drops the last object if nothing at all follows it, which is just where a download stops.
    private static func closed(_ data: Data) -> Data {
        data.suffix(1100).range(of: Data("startxref".utf8)) == nil ? data + Data("\n%%EOF\n".utf8) : data
    }
    private static func withNewEnding(_ data: Data) -> Data? {
        guard let root = objects(data, type: "Catalog").last else { return nil }
        return data + Data("\ntrailer\n<< /Root \(root.id) \(root.generation) R /Size \(root.id + 1) >>\nstartxref\n0\n%%EOF\n".utf8)
    }
    private static func withNewPageList(_ data: Data) -> Data? {
        let pages = objects(data, type: "Page")
        guard !pages.isEmpty else { return nil }
        let free = highestObject(data) + 1
        let kids = pages.map { "\($0.id) \($0.generation) R" }.joined(separator: " ")
        return data + Data("\n\(free) 0 obj\n<< /Type /Catalog /Pages \(free + 1) 0 R >>\nendobj\n\(free + 1) 0 obj\n<< /Type /Pages /Count \(pages.count) /Kids [\(kids)] /MediaBox [0 0 612 792] >>\nendobj\ntrailer\n<< /Root \(free) 0 R /Size \(free + 2) >>\nstartxref\n0\n%%EOF\n".utf8)
    }
    private static func restoreParents(_ d: QPDFDocument) {
        guard let tree = d.root["/Pages"] else { return }
        for i in 0..<d.pageCount { d.page(i)["/Parent"] = tree }
    }

    /// The system's own reader sometimes opens what nothing else does. Its pages are drawn into a new file.
    private static func redraw(_ data: Data, _ file: InputFile, _ report: (Int, Int) -> Void, lostLock: Bool) throws -> Data? {
        guard let source = PDFDocument(data: data), source.isEncrypted || !lostLock else { return nil }
        if source.isLocked, !(file.password.map { source.unlock(withPassword: $0) } ?? false) { throw ToolError.locked }
        let count = source.pageCount
        guard count > 0 else { return nil }
        let canvas = try PDFCanvas()
        var drawn = 0
        for i in 0..<count {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = source.page(at: i) else { return }
                let size = page.displaySize
                guard size.width >= 1, size.height >= 1 else { return }
                canvas.page(size) { page.drawUpright(in: $0, rect: CGRect(origin: .zero, size: size)) }
                drawn += 1
            }
            report(i + 1, count)
        }
        return drawn > 0 ? canvas.finish() : nil
    }
}
