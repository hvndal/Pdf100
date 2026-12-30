import Foundation

extension QPDFDocument {
    /// Page numbers by object number.
    var pageNumbers: [Int: Int] { Dictionary((0..<pageCount).map { (page($0).objectID, $0) }, uniquingKeysWith: { a, _ in a }) }

    /// A number that stands for everything a page draws, down to its fonts and pictures, and where its links lead. Equal pages of two versions of a file give the same number while the app runs.
    /// Form fields are left out, because filling a signed form is usually allowed.
    public func fingerprint(ofPage index: Int) -> Int { fingerprint(ofPage: index, pageNumbers) }
    func fingerprint(ofPage index: Int, _ numbers: [Int: Int]) -> Int {
        let p = page(index), g = PageGeometry(page: p)
        let parts = ["/Contents", "/Resources"].map { p.inherited($0) } + (p["/Annots"]?.array ?? []).filter { $0["/Subtype"]?.name != "/Widget" }
        var hasher = Hasher()
        hasher.combine([g.x, g.y, g.width, g.height, Double(g.rotation)])
        hasher.combine(fingerprint(of: parts, numbers))
        return hasher.finalize()
    }
    func fingerprint(of parts: [PDFObject?], _ numbers: [Int: Int]) -> Int {
        var hasher = Hasher(), seen: [Int: Int] = [:], budget = 2_000_000
        func add(_ o: PDFObject, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < 60 else { return }
            if o.isIndirect {
                // Links name pages and fields. What those look like is compared on its own.
                if let n = numbers[o.objectID] { hasher.combine("page \(n)"); return }
                if depth > 0, o["/Subtype"]?.name == "/Widget" || o["/Type"]?.name == "/StructElem" { hasher.combine("field " + PDFForm.name(o)); return }
                // The place in line rather than the number, because rewriting a file changes numbers.
                if let n = seen[o.objectID] { hasher.combine(n); return }
                seen[o.objectID] = seen.count
            }
            if o.isDictionary || o.isStream {
                for key in o.keys.sorted() where !["/Parent", "/P", "/Length", "/StructParents", "/StructParent", "/Metadata", "/PieceInfo", "/LastModified", "/M", "/Popup"].contains(key) {
                    hasher.combine(key)
                    if let v = o[key] { add(v, depth + 1) }
                }
                if o.isStream { hasher.combine(o.streamData(.raw) ?? Data()) }
            } else if let list = o.array { hasher.combine(list.count); for x in list { add(x, depth + 1) } } else { hasher.combine(o.syntax) }
        }
        for v in parts { if let v { add(v, 0) } else { hasher.combine(0) } }
        return hasher.finalize()
    }
}

/// What people would see differently in a newer version of a file.
public enum VisibleChange: Equatable, Sendable {
    case pageCount
    /// Zero-based.
    case pages([Int])
    /// Hidden layers can be switched on without touching a page.
    case layers
    /// A signature with a box of its own, which can show anything.
    case signature(page: Int)
    case values
    case fieldLooks(page: Int)
    /// Something runs when the file is opened.
    case scripts

    /// The first difference that matters, or nil if both versions look and work the same.
    public static func between(_ old: QPDFDocument, _ new: QPDFDocument) -> VisibleChange? {
        guard old.pageCount == new.pageCount else { return .pageCount }
        let before = old.pageNumbers, after = new.pageNumbers
        struct Look: Equatable { let rect: [Double]?, look: Int, isSignature, isVisible: Bool }
        func looks(_ d: QPDFDocument, _ page: Int, _ numbers: [Int: Int]) -> [String: Look] {
            var out: [String: Look] = [:], count: [String: Int] = [:]
            for a in d.page(page)["/Annots"]?.array ?? [] where a["/Subtype"]?.name == "/Widget" {
                let name = PDFForm.name(a), n = count[name, default: 0], rect = ContentRect(a["/Rect"]?.numbers)
                count[name] = n + 1
                out["\(name)|\(n)"] = Look(rect: rect?.numbers, look: d.fingerprint(of: [a["/AP"], a["/AS"], a["/MK"], a["/F"], a["/OC"], a["/A"], a["/AA"]], numbers),
                                           isSignature: a.inherited("/FT")?.name == "/Sig", isVisible: (rect?.area ?? 0) > 0 && (a["/F"]?.int ?? 0) & 2 == 0)
            }
            return out
        }
        var changed: Set<Int> = [], signed: Int?, restyled: Int?
        for i in 0..<new.pageCount {
            if old.fingerprint(ofPage: i, before) != new.fingerprint(ofPage: i, after) { changed.insert(i) }
            let was = looks(old, i, before), now = looks(new, i, after)
            for (name, w) in now {
                if let o = was[name] {
                    if o == w { continue }
                    // Moving a field can cover something else.
                    if o.rect != w.rect || o.isVisible != w.isVisible { changed.insert(i) } else if !w.isVisible { continue } else if w.isSignature { signed = signed ?? i } else { restyled = restyled ?? i }
                } else if w.isVisible { if w.isSignature { signed = signed ?? i } else { changed.insert(i) } }
            }
            if was.contains(where: { now[$0.key] == nil && $0.value.isVisible }) { changed.insert(i) }
        }
        if !changed.isEmpty { return .pages(changed.sorted()) }
        func whole(_ d: QPDFDocument, _ keys: [PDFObject?], _ numbers: [Int: Int]) -> Int { d.fingerprint(of: keys, numbers) }
        if whole(old, [old.root["/OCProperties"]], before) != whole(new, [new.root["/OCProperties"]], after) { return .layers }
        if let signed { return .signature(page: signed) }
        func values(_ d: QPDFDocument) -> [String: String] { Dictionary(PDFForm(d).fields.filter { $0.kind != .signature }.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a }) }
        if values(old) != values(new) { return .values }
        if let restyled { return .fieldLooks(page: restyled) }
        func scripts(_ d: QPDFDocument) -> [PDFObject?] { [d.root["/OpenAction"], d.root["/AA"], d.root["/Names"]?["/JavaScript"]] }
        if whole(old, scripts(old), before) != whole(new, scripts(new), after) { return .scripts }
        return nil
    }
}
