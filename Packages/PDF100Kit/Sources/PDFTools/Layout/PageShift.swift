import Foundation
import QPDFKit

/// Moves what sits on top of a page (notes, links, fields) and everything that points at a place on it.
enum PageShift {
    static func scale(_ s: Double) -> PDFMatrix { PDFMatrix(s, 0, 0, s, 0, 0) }
    static func translate(_ x: Double, _ y: Double) -> PDFMatrix { PDFMatrix(1, 0, 0, 1, x, y) }

    /// The box around a transformed rectangle [left, bottom, right, top].
    static func rect(_ r: [Double], _ m: PDFMatrix) -> [Double] {
        let p = [m.apply(r[0], r[1]), m.apply(r[2], r[1]), m.apply(r[0], r[3]), m.apply(r[2], r[3])]
        let xs = p.map(\.x), ys = p.map(\.y)
        return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0]
    }

    static func annotation(_ a: PDFObject, by m: PDFMatrix) {
        let doc = a.document
        func points(_ list: [Double]) -> PDFObject {
            var out: [Double] = []
            for i in stride(from: 0, to: list.count - 1, by: 2) { let p = m.apply(list[i], list[i + 1]); out += [p.x, p.y] }
            return doc.newArray(numbers: out)
        }
        if let r = a["/Rect"]?.numbers, r.count == 4 { a["/Rect"] = doc.newArray(numbers: rect(r, m)) }
        for key in ["/QuadPoints", "/Vertices", "/L", "/CL"] { if let n = a[key]?.numbers { a[key] = points(n) } }
        if let strokes = a["/InkList"]?.array { a["/InkList"] = doc.newArray(strokes.compactMap { $0.numbers.map(points) }) }
        let s = abs(m.a * m.d - m.b * m.c).squareRoot()
        guard abs(s - 1) > 1e-6 else { return }
        if let rd = a["/RD"]?.numbers { a["/RD"] = doc.newArray(numbers: rd.map { $0 * s }) }
        if let style = a["/BS"], let w = style["/W"]?.double {
            let copy = doc.newDictionary()
            for k in style.keys { copy[k] = style[k] }
            copy["/W"] = doc.newReal(w * s); a["/BS"] = copy
        }
        if let b = a["/Border"]?.array, b.count >= 3 {
            a["/Border"] = doc.newArray(b.enumerated().map { i, v in i < 3 ? doc.newReal((v.double ?? 0) * s) : v })
        }
        if let da = a["/DA"]?.string { a["/DA"] = doc.newString(fontScaled(da, by: s)) }
    }
    /// Scales the size in a field's text style, for example "/Helv 12 Tf 0 g". Zero means automatic and stays.
    static func fontScaled(_ style: String, by s: Double) -> String {
        var parts = style.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" }).map(String.init)
        for i in parts.indices where parts[i] == "Tf" && i > 0 { if let v = Double(parts[i - 1]) { parts[i - 1] = PDFNumber.text(v * s) } }
        return parts.joined(separator: " ")
    }

    /// Applies one transform per page to annotations and to every destination in the document.
    static func apply(_ moves: [Int: PDFMatrix], to doc: QPDFDocument) {
        guard moves.contains(where: { $0.value != .identity }) else { return }
        var byID: [Int: PDFMatrix] = [:]
        for (i, m) in moves { byID[doc.page(i).objectID] = m }
        var seen: Set<Int> = []
        func fresh(_ o: PDFObject) -> Bool { o.objectID == 0 || seen.insert(o.objectID).inserted }
        /// Rewrites an explicit destination where it is stored.
        func dest(_ d: PDFObject?) {
            guard let d else { return }
            if d.isDictionary { if fresh(d) { dest(d["/D"]) }; return }
            guard d.isArray, d.count > 1, fresh(d) else { return }
            let first = d[0]
            let m: PDFMatrix
            if first.isDictionary, let x = byID[first.objectID] { m = x } else if let n = first.int, !first.isDictionary, let x = moves[n] { m = x } else { return }
            let t = PageTarget(page: 0, view: d[1].name ?? "/Fit", numbers: d.count > 2 ? (2..<d.count).map { d[$0].double } : []).moved(by: m)
            while d.count > 1 { d.remove(at: d.count - 1) }
            d.append(doc.newName(t.view))
            for n in t.numbers { d.append(n.map { doc.newReal($0) } ?? doc.newNull()) }
        }
        func action(_ a: PDFObject?, _ depth: Int = 0) {
            guard let a, depth < 20 else { return }
            if a.isArray { if fresh(a) { for x in a.array ?? [] { action(x, depth + 1) } }; return }
            guard a.isDictionary, fresh(a) else { return }
            if a["/S"]?.name == "/GoTo" { dest(a["/D"]) }
            action(a["/Next"], depth + 1)
        }
        func triggers(_ aa: PDFObject?) { if let aa, aa.isDictionary, fresh(aa) { for k in aa.keys { action(aa[k]) } } }

        for i in 0..<doc.pageCount {
            let page = doc.page(i)
            triggers(page["/AA"])
            let m = moves[i] ?? .identity
            for a in page["/Annots"]?.array ?? [] where a.isDictionary && fresh(a) {
                if m != .identity { annotation(a, by: m) }
                dest(a["/Dest"]); action(a["/A"]); triggers(a["/AA"])
            }
            if m != .identity {
                for bead in page["/B"]?.array ?? [] where bead.isDictionary {
                    if let r = bead["/R"]?.numbers, r.count == 4 { bead["/R"] = doc.newArray(numbers: rect(r, m)) }
                }
            }
        }
        let root = doc.root
        if let open = root["/OpenAction"] { if open.isArray { dest(open) } else { action(open) } }
        for (_, d) in NameTree.entries(root["/Names"]?["/Dests"]) { dest(d) }
        if let old = root["/Dests"], old.isDictionary { for k in old.keys { dest(old[k]) } }
        var stack = [root["/Outlines"]?["/First"]].compactMap { $0 }
        while let item = stack.popLast() {
            guard item.isDictionary, fresh(item) else { continue }
            dest(item["/Dest"]); action(item["/A"])
            if let n = item["/Next"] { stack.append(n) }
            if let c = item["/First"] { stack.append(c) }
        }
    }
}
