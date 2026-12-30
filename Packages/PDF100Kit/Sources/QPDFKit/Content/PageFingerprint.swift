import Foundation

extension QPDFDocument {
    /// A number that stands for everything a page draws, down to its fonts and pictures. Equal pages of two versions of a file give the same number while the app runs.
    /// Form fields are left out, because filling a signed form is usually allowed.
    public func fingerprint(ofPage index: Int) -> Int {
        var hasher = Hasher()
        let p = page(index), g = PageGeometry(page: p)
        hasher.combine([g.x, g.y, g.width, g.height, Double(g.rotation)])
        var seen: [Int: Int] = [:], budget = 200_000
        func add(_ o: PDFObject, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < 60 else { return }
            if o.isIndirect {
                // The place in line rather than the number, because rewriting a file changes numbers.
                if let n = seen[o.objectID] { hasher.combine(n); return }
                seen[o.objectID] = seen.count
            }
            if o.isDictionary || o.isStream {
                for key in o.keys.sorted() where !["/Parent", "/P", "/Length", "/StructParents", "/StructParent", "/Metadata", "/PieceInfo", "/LastModified", "/M", "/Popup", "/Dest", "/A"].contains(key) {
                    hasher.combine(key)
                    if let v = o[key] { add(v, depth + 1) }
                }
                if o.isStream { hasher.combine(o.streamData(.raw) ?? Data()) }
            } else if let list = o.array { hasher.combine(list.count); for x in list { add(x, depth + 1) } } else { hasher.combine(o.syntax) }
        }
        for key in ["/Contents", "/Resources"] { if let v = p.inherited(key) { add(v, 0) } }
        for a in p["/Annots"]?.array ?? [] where a["/Subtype"]?.name != "/Widget" { add(a, 0) }
        return hasher.finalize()
    }
}
