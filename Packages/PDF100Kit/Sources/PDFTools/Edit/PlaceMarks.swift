import CoreGraphics
import Foundation
import QPDFKit
import ToolModel

/// Tools 79, 80 and 86: puts text, pictures, signatures and stamps on pages as real page content.
struct PlaceMarksRunner: ToolRunner {
    static let tools: [ToolID] = ["add-content", "sign", "stamp"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        let before = EditSupport.notes(doc)
        let groups = EditSupport.marks(job, pageCount: doc.pageCount).map { g in (page: g.page, marks: g.marks.filter(Self.isPlaceable)) }.filter { !$0.marks.isEmpty }
        guard !groups.isEmpty else {
            throw ToolError("There's nothing to save yet", job.tool == "sign" ? "Place a signature on the page first." : "Place something on the page first.")
        }
        try Self.add(groups, on: doc) { job.report(.page($0, of: groups.count)) }
        let total = groups.reduce(0) { $0 + $1.marks.count }
        let place = groups.count == 1 ? "page \(groups[0].page + 1)" : "\(groups.count) pages"
        let name: String, message: String
        switch job.tool {
        case "sign": name = "\(file.name) signed"; message = "Signed on \(place)."
        case "stamp": name = "\(file.name) stamped"; message = "\(EditSupport.count(total, "stamp", "stamps")) added on \(place)."
        default: name = "\(file.name) edited"; message = "\(EditSupport.count(total, "item", "items")) added on \(place)."
        }
        let url = try job.save(doc.write(), name)
        return ToolResult(files: [url], message: message, notes: before)
    }

    static func isPlaceable(_ m: PageMark) -> Bool {
        switch m.kind {
        case let .text(t, size, _, _): return size > 0 && !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .note(t): return !t.isEmpty
        case .redact, .replaceText, .replaceImage, .crop: return false
        default: return true
        }
    }
    static func add(_ groups: [(page: Int, marks: [PageMark])], on doc: QPDFDocument, report: ((Int) -> Void)? = nil) throws {
        let table = Dictionary(uniqueKeysWithValues: groups.map { ($0.page, $0.marks) })
        try Overlay.apply(to: doc, pages: groups.map(\.page), report: report) { c, size, page in
            for m in table[page] ?? [] { try autoreleasepool { try MarkDrawing.draw(m, in: c, height: size.height) } }
        }
        // A note needs somewhere to keep its words, so it stays a note.
        let writer = AnnotationWriter(doc, setter: EditSupport.setter(doc))
        for g in groups {
            for m in g.marks { if case .note = m.kind { try AnnotateRunner.annotate(m, writer: writer) } }
        }
    }
}
