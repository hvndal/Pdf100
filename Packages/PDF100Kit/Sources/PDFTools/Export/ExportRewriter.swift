import FormatKit
import Foundation
import QPDFKit

/// Changes the drawing instructions of a page while leaving everything else as it was, byte for byte.
enum ExportRewriter {
    struct Edit {
        var before = "", after = ""
        /// Takes the place of the instruction.
        var text: String?
    }

    static func data(_ stream: ExportStream, _ edits: [Int: Edit]) -> Data {
        guard !edits.isEmpty else { return stream.data }
        var out = Data(capacity: stream.data.count + edits.count * 24)
        let base = stream.data.startIndex
        var at = 0
        for n in edits.keys.sorted() where stream.ops.indices.contains(n) {
            guard let e = edits[n] else { continue }
            let op = stream.ops[n]
            out.append(stream.data[(base + at)..<(base + op.start)])
            // Instructions may stand right next to each other, so new ones bring their own space.
            if !e.before.isEmpty { out.append(Data((" " + e.before + " ").utf8)) } else if e.text != nil { out.append(0x20) }
            if let t = e.text { out.append(Data(t.utf8)) } else { out.append(stream.data[(base + op.start)..<(base + op.end)]) }
            if !e.after.isEmpty { out.append(Data(("\n" + e.after + "\n").utf8)) } else if e.text != nil { out.append(0x20) }
            at = op.end
        }
        out.append(stream.data[(base + at)...])
        return out
    }

    /// A copy of a form with other content.
    static func copy(_ form: PDFObject, data: Data, in document: QPDFDocument) -> PDFObject {
        let new = document.makeIndirect(document.newStream(data))
        for key in form.keys where !["/Length", "/Filter", "/DecodeParms"].contains(key) {
            if let v = form[key] { new.put(key, v) }
        }
        return new
    }

    /// A copy of the resources whose entries can be changed without touching other pages.
    static func ownResources(_ resources: PDFObject?, in document: QPDFDocument) -> PDFObject {
        let out = document.newDictionary()
        for key in resources?.keys ?? [] {
            guard let v = resources?[key] else { continue }
            if v.isDictionary, !v.isStream {
                let part = document.newDictionary()
                for k in v.keys { if let x = v[k] { part.put(k, x) } }
                out.put(key, part)
            } else { out.put(key, v) }
        }
        return out
    }

    /// Makes the given pieces of text invisible without moving anything else.
    static func hideText(_ sources: Set<LayoutSource>, page index: Int, content: ExportPage, in document: QPDFDocument) {
        var edits = [[Int: Edit]](repeating: [:], count: content.streams.count)
        for s in sources where s.stream < edits.count {
            let mode = content.modes[s] ?? 0
            if mode == 3 || mode == 7 { continue }
            // Text that also cuts out what follows keeps doing that.
            let quiet = mode >= 4 ? 7 : 3
            edits[s.stream][s.op] = Edit(before: "\(quiet) Tr", after: "\(mode) Tr")
        }
        var resources: [Int: PDFObject] = [:]
        // Forms inside forms come later in the list, so going backwards has every form ready before its parent needs it.
        for n in content.streams.indices.reversed() where n > 0 && !edits[n].isEmpty {
            guard let form = content.streams[n].form, let parent = content.streams[n].parent else { continue }
            let new = copy(form, data: data(content.streams[n], edits[n]), in: document)
            if let own = resources[n] { new.put("/Resources", own) }
            let name = "Quiet\(n)"
            let outer: PDFObject
            if let r = resources[parent.stream] { outer = r } else {
                outer = ownResources(inherited(content.streams, parent.stream, document.page(index)), in: document)
                resources[parent.stream] = outer
            }
            if let x = outer["/XObject"] { x.put("/" + name, new) } else { let forms = document.newDictionary(); forms.put("/" + name, new); outer.put("/XObject", forms) }
            edits[parent.stream][parent.op] = Edit(text: "/\(name) Do")
        }
        let page = document.page(index)
        if !edits[0].isEmpty { page.put("/Contents", document.makeIndirect(document.newStream(data(content.streams[0], edits[0])))) }
        if let r = resources[0] { page.put("/Resources", r) }
    }

    /// Resources a stream uses, which for old forms are those of the page around them.
    private static func inherited(_ streams: [ExportStream], _ n: Int, _ page: PDFObject) -> PDFObject? {
        var n = n
        while n > 0 {
            if let r = streams[n].form?["/Resources"] { return r }
            guard let p = streams[n].parent else { break }
            n = p.stream
        }
        return page.inherited("/Resources")
    }
}
