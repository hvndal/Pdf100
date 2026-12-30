import Foundation

/// Turns annotations and form fields into ordinary page content.
public final class Flattener {
    public private(set) var fieldCount = 0, annotationCount = 0
    /// Things that could not be drawn because the file doesn't say how they look.
    public private(set) var skipped = 0
    private let document: QPDFDocument
    private var hidden: Set<Int> = []
    public init(_ document: QPDFDocument, setter: TextSetter) throws {
        self.document = document
        // Fields that the file leaves to the reader to draw.
        let form = PDFForm(document)
        if !form.fields.isEmpty { try form.finish(setter: setter) }
        for o in document.root["/OCProperties"]?["/D"]?["/OFF"]?.array ?? [] { hidden.insert(o.objectID) }
    }

    public func flatten(page index: Int) throws {
        let page = document.page(index)
        guard let list = page["/Annots"]?.array else { return }
        let turn = PageGeometry(page: page).rotation
        var kept: [PDFObject] = [], content = ""
        for a in list {
            let type = a["/Subtype"]?.name
            if type == "/Link" { kept.append(a); continue }
            let flags = a["/F"]?.int ?? 0
            // Hidden and no-view annotations were not visible before, so they must not appear now.
            guard type != "/Popup", flags & 2 == 0, flags & 32 == 0, !hidden.contains(a["/OC"]?.objectID ?? -1) else { continue }
            guard let rect = ContentRect(a["/Rect"]?.numbers), let drawing = appearance(a), let box = ContentRect(drawing["/BBox"]?.numbers), box.area > 0 else {
                if type != "/Widget", type != "/Text" { skipped += 1 }
                continue
            }
            let placed = box.mapped(PDFMatrix(drawing["/Matrix"]?.numbers) ?? .identity)
            guard placed.width > 0, placed.height > 0 else { continue }
            let sx = rect.width / placed.width, sy = rect.height / placed.height
            var m = PDFMatrix(sx, 0, 0, sy, rect.left - placed.left * sx, rect.bottom - placed.bottom * sy)
            if flags & 16 != 0, turn != 0 {
                // "Don't rotate": stays upright, pinned at its top left corner.
                let r = Double(turn) * .pi / 180
                m = m.then(PDFMatrix(1, 0, 0, 1, -rect.left, -rect.top)).then(PDFMatrix(cos(r).rounded(), sin(r).rounded(), -sin(r).rounded(), cos(r).rounded(), rect.left, rect.top))
            }
            if drawing["/Subtype"] == nil { drawing["/Subtype"] = document.newName("Form") }
            let name = document.addResource(drawing, category: "/XObject", prefix: "P100A", toPage: index)
            content += "q \(m.operatorText) \(name) Do Q\n"
            if type == "/Widget" { fieldCount += 1 } else { annotationCount += 1 }
        }
        if !content.isEmpty { document.appendContent(Data(content.utf8), toPage: page) }
        DocumentRedaction.setAnnotations(document, page, kept)
        page["/AA"] = nil
    }
    private func appearance(_ a: PDFObject) -> PDFObject? {
        guard let n = a["/AP"]?["/N"] else { return AnnotationDrawing.build(a, document) }
        if n.isStream { return n }
        guard let state = a["/AS"]?.name else { return nil }
        return n[state].flatMap { $0.isStream ? $0 : nil }
    }
    /// Removes the form itself once every page is done.
    public func finish() { document.root["/AcroForm"] = nil }
}
