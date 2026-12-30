import CoreGraphics
import Foundation
import QPDFKit
import ToolModel

/// Tool 87: writes marks as real PDF notes, which other apps show, list and can still change.
struct AnnotateRunner: ToolRunner {
    static let tools: [ToolID] = ["annotate"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        var notes = EditSupport.notes(doc)
        let groups = EditSupport.marks(job, pageCount: doc.pageCount).map { g in (page: g.page, marks: g.marks.filter(PlaceMarksRunner.isPlaceable)) }.filter { !$0.marks.isEmpty }
        guard !groups.isEmpty else { throw ToolError("There's nothing to save yet", "Highlight or draw something on the page first.") }
        let setter = EditSupport.setter(doc)
        let writer = AnnotationWriter(doc, setter: setter)
        var drawn: [(page: Int, marks: [PageMark])] = []
        var total = 0
        for (n, g) in groups.enumerated() {
            try Task.checkCancellation()
            var rest: [PageMark] = []
            for m in g.marks {
                if try Self.annotate(m, writer: writer) { total += 1 } else { rest.append(m) }
            }
            if !rest.isEmpty { drawn.append((page: g.page, marks: rest)) }
            job.report(.page(n + 1, of: groups.count))
        }
        if !drawn.isEmpty {
            try PlaceMarksRunner.add(drawn, on: doc)
            total += drawn.reduce(0) { $0 + $1.marks.count }
            notes.append("Pictures, check marks and turned shapes became part of the page, so other apps can't move them.")
        }
        if let missing = EditSupport.missingLetters(setter) { notes.append(missing) }
        let pages = groups.count == 1 ? "page \(groups[0].page + 1)" : "\(groups.count) pages"
        let url = try job.save(doc.write(), "\(file.name) with notes")
        return ToolResult(files: [url], message: "\(EditSupport.count(total, "mark", "marks")) saved on \(pages).", notes: notes)
    }

    /// Returns false for marks that PDF has no fitting kind of note for.
    @discardableResult
    static func annotate(_ m: PageMark, writer: AnnotationWriter) throws -> Bool {
        let g = writer.document.geometry(ofPage: m.page)
        let kind: AnnotationWriter.Kind
        var box = g.box(m.rect), angle = 0.0
        let turned = m.rotation.truncatingRemainder(dividingBy: 360) != 0
        switch m.kind {
        case let .highlight(r): kind = .highlight(r.map(g.box))
        case let .underline(r): kind = .underline(r.map(g.box))
        case let .strikethrough(r): kind = .strikeout(r.map(g.box))
        case let .ink(strokes):
            guard !turned else { return false }
            kind = .ink(strokes.filter { !$0.points.isEmpty }.map { s in (points: s.points.map(g.point), width: s.width) })
        case let .note(text): kind = .note(text)
        case let .text(text, size, bold, font):
            kind = .text(text, size: size, style: ContentStyle(isBold: bold, isSerif: font == "serif", isFixedPitch: font == "mono"))
            // The writer turns an upright box around its middle, so the box keeps the shape people see.
            let w = m.rect.width, h = m.rect.height
            box = ContentRect(left: box.midX - w / 2, bottom: box.midY - h / 2, right: box.midX + w / 2, top: box.midY + h / 2)
            angle = Double(g.rotation) - m.rotation
        case let .shape(shape, width, filled):
            let y = m.rect.y + m.rect.height / 2
            switch shape {
            case .line, .arrow:
                let a = turn(PageMark.Point(m.rect.x, y), in: m), b = turn(PageMark.Point(m.rect.x + m.rect.width, y), in: m)
                kind = .shape(shape == .line ? .line : .arrow, from: g.point(a), to: g.point(b), lineWidth: width, filled: filled)
            case .rectangle, .ellipse:
                guard !turned else { return false }
                kind = .shape(shape == .rectangle ? .rectangle : .ellipse, from: ContentPoint(box.left, box.bottom), to: ContentPoint(box.right, box.top), lineWidth: width, filled: filled)
            }
        default: return false
        }
        try writer.add(kind, page: m.page, rect: box, color: EditSupport.rgb(m.color), opacity: min(1, max(0, m.opacity)), angle: angle, id: m.id.uuidString)
        return true
    }
    private static func turn(_ p: PageMark.Point, in m: PageMark) -> PageMark.Point {
        let a = m.rotation * .pi / 180, cx = m.rect.x + m.rect.width / 2, cy = m.rect.y + m.rect.height / 2
        let dx = p.x - cx, dy = p.y - cy
        return PageMark.Point(cx + dx * cos(a) - dy * sin(a), cy + dx * sin(a) + dy * cos(a))
    }
}
