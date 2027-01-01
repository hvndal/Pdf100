import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Reads the fields of a fillable form.
public enum FormReader {
    /// One entry for every box on a page. Several boxes can share a name, as radio buttons do. Empty if the file has no form.
    public static func fields(_ file: InputFile) throws -> [FormField] {
        let doc = try PDFSource.structure(file)
        let form = PDFForm(doc)
        if form.fields.isEmpty, form.hasXFA { throw xfaOnly }
        var captions: [Int: FieldFinder] = [:]
        var out: [FormField] = []
        for f in form.fields {
            for w in f.widgets {
                // Hidden boxes are there for scripts, not for people.
                let flags = w.object["/F"]?.int ?? 0
                guard flags & 2 == 0, w.rect.width > 0, w.rect.height > 0 else { continue }
                let g = doc.geometry(ofPage: w.page), rect = g.rect(w.rect)
                var label = f.title ?? ""
                if label.isEmpty {
                    if captions[w.page] == nil { captions[w.page] = FieldFinder(try PageContent(document: doc, page: w.page), geometry: g) }
                    let box = FieldFinder.Box(rect.x, rect.y, rect.x + rect.width, rect.y + rect.height)
                    label = captions[w.page]?.caption(for: box, isCheckbox: isBox(f.kind)) ?? ""
                }
                if label.isEmpty { label = readable(f.name) }
                out.append(FormField(id: f.name, label: label, page: w.page, rect: rect, kind: kind(f.kind), value: f.value, isReadOnly: f.isReadOnly, allowsSeveral: f.allowsSeveral))
            }
        }
        return out
    }
    static let xfaOnly = ToolError("This form can't be filled here", "It's an Adobe XFA form, which only Adobe Acrobat can open. Ask the sender for a normal PDF form, or for a printable copy.")

    private static func isBox(_ k: PDFForm.Kind) -> Bool {
        switch k { case .checkbox, .radio: return true; default: return false }
    }
    private static func kind(_ k: PDFForm.Kind) -> FormField.Kind {
        switch k {
        case let .text(multiline): return .text(multiline: multiline)
        case .checkbox: return .checkbox
        case let .radio(options): return .radio(options: options)
        case let .choice(options): return .choice(options: options)
        case .signature: return .signature
        case .button: return .button
        }
    }
    /// "form1.page1[0].first_name[0]" becomes "first name".
    static func readable(_ name: String) -> String {
        let last = name.split(separator: ".").last.map(String.init) ?? name
        let plain = last.replacingOccurrences(of: "\\[\\d+\\]$", with: "", options: .regularExpression).replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return plain.isEmpty ? name : plain
    }
}

/// Tool 81: fills a form and keeps it a form.
struct FillFormRunner: ToolRunner {
    static let tools: [ToolID] = ["fill-form"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        var notes = EditSupport.notes(doc)
        let form = PDFForm(doc)
        guard !form.fields.isEmpty else {
            throw form.hasXFA ? FormReader.xfaOnly : ToolError("This PDF has no fields to fill", "Make it fillable first, or add text on top of it.", fix: "detect-fields")
        }
        guard case let .formValues(values) = job.payload, !values.isEmpty else { throw ToolError("Nothing is filled in yet", "Fill in at least one field first.") }
        let hadXFA = form.hasXFA, setter = EditSupport.setter(doc)
        var filled = 0
        for (n, name) in values.keys.sorted().enumerated() {
            try Task.checkCancellation()
            guard let value = values[name], let field = form.fields.first(where: { $0.name == name }) else {
                notes.append("The field “\(FormReader.readable(name))” isn't in this file, so it was skipped.")
                continue
            }
            let title = field.title ?? FormReader.readable(name)
            if field.isReadOnly { notes.append("“\(title)” can't be changed. The form's author locked it."); continue }
            do {
                let stored = try form.set(name, to: value, setter: setter)
                filled += 1
                if case .text = field.kind, stored != value { notes.append("“\(title)” only has room for \(EditSupport.count(stored.count, "character", "characters")), so the rest was left out.") }
            } catch let PDFForm.Problem.notAnOption(_, v) {
                notes.append("“\(v)” isn't one of the choices for “\(title)”, so that field stays as it was.")
            }
            job.report(ToolProgress(Double(n + 1) / Double(values.count), "Field \(n + 1) of \(values.count)"))
        }
        guard filled > 0 else { throw ToolError("No field could be filled", notes.last ?? "Check what you typed and try again.") }
        try form.finish(setter: setter)
        if hadXFA { notes.append("This form also had an Adobe-only version of itself, which was removed so that both can't disagree. All fields are still here.") }
        if form.hasCalculations { notes.append("This form has fields that work themselves out, such as totals. They aren't recalculated here, so check them.") }
        if let missing = EditSupport.missingLetters(setter) { notes.append(missing) }
        let url = try job.save(doc.write(), "\(file.name) filled")
        return ToolResult(files: [url], message: "\(EditSupport.count(filled, "field", "fields")) filled in. You can still change them later.", notes: uniqueNotes(notes))
    }
}

/// Tool 82: finds the places to write on a flat form and turns them into real fields.
struct DetectFieldsRunner: ToolRunner {
    static let tools: [ToolID] = ["detect-fields"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        var notes = EditSupport.notes(doc)
        let existing = PDFForm(doc)
        if existing.fields.isEmpty, existing.hasXFA { throw FormReader.xfaOnly }
        var source: ScanReader?
        var fields: [PDFForm.NewField] = []
        var boxes = 0, letters = 0, scans = 0, pages = Set<Int>()
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            let g = doc.geometry(ofPage: i)
            let content = try PageContent(document: doc, page: i)
            var finder = FieldFinder(content, geometry: g)
            if ScanReader.isScan(content, g) {
                if source == nil { source = try ScanReader(file) }
                if let read = try await source?.finder(page: i, width: g.displayWidth, height: g.displayHeight) { finder = read; scans += 1 }
            }
            autoreleasepool {
                for f in existing.fields {
                    for w in f.widgets where w.page == i {
                        let r = g.rect(w.rect)
                        finder.taken.append(FieldFinder.Box(r.x, r.y, r.x + r.width, r.y + r.height))
                    }
                }
                for found in finder.find() {
                    let b = found.box, box = g.box(PageMark.Rect(x: b.x0, y: b.y0, width: b.width, height: b.height))
                    var new = PDFForm.NewField(name: Self.name(found.label), title: found.label, page: i, rect: box)
                    switch found.kind {
                    case .checkbox: new.isCheckbox = true; boxes += 1
                    case let .text(multiline): new.isMultiline = multiline
                    case let .letters(n): new.comb = n; letters += 1
                    }
                    if new.name.isEmpty { new.name = found.kind == .checkbox ? "Checkbox" : "Field" }
                    fields.append(new)
                    pages.insert(i)
                }
            }
            job.report(.page(i + 1, of: doc.pageCount))
        }
        guard !fields.isEmpty else {
            throw ToolError("No places to write were found", existing.fields.isEmpty ? "This works on forms with lines, boxes or underscores. You can still add text anywhere yourself." : "This file already has \(EditSupport.count(existing.fields.count, "field", "fields")) you can fill in.", fix: existing.fields.isEmpty ? "add-content" : "fill-form")
        }
        let setter = EditSupport.setter(doc)
        try PDFForm.add(fields, to: doc, setter: setter)
        if scans > 0 { notes.append("\(scans == 1 ? "1 page is a scan" : "\(scans) pages are scans"), so check that each field sits in the right place.") }
        let texts = fields.count - boxes
        let parts = [texts > 0 ? EditSupport.count(texts, "text field", "text fields") : nil, boxes > 0 ? EditSupport.count(boxes, "checkbox", "checkboxes") : nil].compactMap { $0 }
        let message = "Found \(parts.joined(separator: " and ")) on \(pages.count == 1 ? "page \((pages.first ?? 0) + 1)" : "\(pages.count) pages"). Check them before you share the form."
        let url = try job.save(doc.write(), "\(file.name) fillable")
        return ToolResult(files: [url], message: message, notes: uniqueNotes(notes))
    }
    /// Short and free of odd characters, because other apps show these names too.
    static func name(_ label: String) -> String {
        let kept = String(label.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" })
        return kept.split(separator: " ").prefix(8).joined(separator: " ")
    }
}

/// Looks at pages that are pictures of paper.
struct ScanReader {
    let document: PDFDocument
    init(_ file: InputFile) throws { document = try PDFSource.document(file) }

    /// A page whose visible content is mostly one or more large pictures, with next to no real text.
    static func isScan(_ content: PageContent, _ g: PageGeometry) -> Bool {
        let area = content.images.reduce(0.0) { $0 + $1.box.intersection(g.visible).area }
        guard area > g.visible.area * 0.5 else { return false }
        return content.glyphs.lazy.filter { !$0.isSpace && !content.shows[$0.show].isInvisible }.prefix(40).count < 40
    }
    /// Words of a rendered page, in points from the top left of the upright page.
    static func words(_ image: CGImage, width: Double, height: Double) async throws -> [[FieldFinder.Text]] {
        place(try await OCR.recognize(image, language: "auto"), width: width, height: height)
    }
    /// The same for code that can't suspend, see `OCR.recognizeInPlace`.
    static func words(_ image: CGImage, width: Double, height: Double) throws -> [[FieldFinder.Text]] {
        place(try OCR.recognizeInPlace(image, language: "auto"), width: width, height: height)
    }
    private static func place(_ lines: [OCRLine], width: Double, height: Double) -> [[FieldFinder.Text]] {
        lines.map { line in
            line.words.map { w in
                let b = w.quad.box
                return FieldFinder.Text(w.text, FieldFinder.Box(Double(b.minX) * width, (1 - Double(b.maxY)) * height, Double(b.maxX) * width, (1 - Double(b.minY)) * height))
            }
        }
    }
    func finder(page index: Int, width: Double, height: Double) async throws -> FieldFinder? {
        guard let page = document.pageIfAny(at: index) else { return nil }
        let image = try autoreleasepool { try PageImage.render(page, dpi: 150, gray: true) }
        let columns = image.width, rows = image.height
        guard let pixels = try Self.pixels(image) else { return nil }
        let texts = try await Self.words(image, width: width, height: height).flatMap { $0 }
        return FieldFinder(pixels: pixels, columns: columns, rows: rows, width: width, height: height, texts: texts)
    }
    private static func pixels(_ image: CGImage) throws -> [UInt8]? {
        let columns = image.width, rows = image.height
        guard let c = PageImage.bitmap(width: columns, height: rows, gray: true) else { throw ToolError("Not enough memory", "Close other apps and try again.") }
        c.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let data = c.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self), stride = c.bytesPerRow
        var pixels: [UInt8] = []
        pixels.reserveCapacity(columns * rows)
        for y in 0..<rows { pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + y * stride, count: columns)) }
        return pixels
    }
}
