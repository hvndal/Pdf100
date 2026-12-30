import Foundation

/// Finds copies of removed text in the parts of a file that no page shows.
public struct RemovedText {
    private let pieces: [[String]]
    private let whole: [String]
    public init(_ removed: [String]) {
        pieces = removed.map(RemovedText.words).filter { !$0.isEmpty }
        whole = pieces.map { $0.joined(separator: " ") }.filter { $0.count >= 3 }
    }
    public var isEmpty: Bool { pieces.isEmpty }
    static func words(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    /// True if `text` quotes what was removed: all of a piece, two words in a row, or one telling word such as a number or an address.
    public func isQuoted(in text: String) -> Bool {
        let w = RemovedText.words(text)
        guard !w.isEmpty else { return false }
        let line = " " + w.joined(separator: " ") + " ", packed = w.joined()
        for (words, full) in zip(pieces, pieces.map { $0.joined(separator: " ") }) {
            if full.count >= 3, line.contains(" " + full + " ") || packed.contains(words.joined()) && full.count >= 5 { return true }
            if packed.count >= 4, words.joined().contains(packed) { return true }
            for (a, b) in zip(words, words.dropFirst()) where a.count + b.count >= 6 { if line.contains(" \(a) \(b) ") { return true } }
            for x in words where x.count >= 4 && x.contains(where: \.isNumber) { if line.contains(" \(x) ") { return true } }
        }
        return false
    }
}

/// Removes what a file says about redacted places outside the page content.
public enum DocumentRedaction {
    public struct Counts: Equatable, Sendable { public var annotations = 0, fields = 0, links = 0, bookmarks = 0, properties = 0, descriptions = 0; public init() {} }

    static func box(_ a: PDFObject) -> ContentRect? { ContentRect(a["/Rect"]?.numbers) }

    /// Annotations, form fields and links under the boxes, with their replies and pop-ups.
    public static func annotations(_ doc: QPDFDocument, page index: Int, boxes: [ContentRect]) -> Counts {
        var counts = Counts()
        let page = doc.page(index)
        guard let list = page["/Annots"]?.array else { return counts }
        var gone: Set<Int> = []
        for (i, a) in list.enumerated() {
            guard let r = box(a) else { continue }
            let hit = boxes.contains { b in r.area > 0 ? b.inset(0.5).overlaps(r) : b.contains(ContentPoint(r.midX, r.midY)) || b.overlaps(r.inset(-0.5)) }
            if hit { gone.insert(i) }
        }
        var grown = true
        let ids = list.map(\.objectID)
        while grown {
            grown = false
            for (i, a) in list.enumerated() where !gone.contains(i) {
                for key in ["/IRT", "/Parent"] where key == "/IRT" || a["/Subtype"]?.name == "/Popup" {
                    if let id = a[key]?.objectID, id != 0, let k = ids.firstIndex(of: id), gone.contains(k) { gone.insert(i); grown = true }
                }
            }
        }
        for i in gone.sorted() {
            let a = list[i]
            switch a["/Subtype"]?.name {
            case "/Widget": counts.fields += 1; clearField(doc, widget: a)
            case "/Link": counts.links += 1
            case "/Popup": break
            default: counts.annotations += 1
            }
        }
        if !gone.isEmpty { setAnnotations(doc, page, list.indices.filter { !gone.contains($0) }.map { list[$0] }) }
        return counts
    }
    static func setAnnotations(_ doc: QPDFDocument, _ page: PDFObject, _ list: [PDFObject]) {
        guard !list.isEmpty else { page["/Annots"] = nil; return }
        let a = doc.newArray()
        for x in list { a.append(x) }
        page["/Annots"] = a
    }
    /// Takes a field's value away everywhere, and removes this place where it is shown.
    static func clearField(_ doc: QPDFDocument, widget: PDFObject) {
        for key in ["/V", "/DV", "/RV", "/TU", "/MK", "/AP", "/AA"] { widget[key] = nil }
        // The field that owns the name also owns the value.
        var owner = widget, depth = 0
        while owner["/T"] == nil, let up = owner["/Parent"], depth < 32 {
            owner = up; depth += 1
            for key in ["/V", "/DV", "/RV", "/AA"] { owner[key] = nil }
        }
        for other in owner["/Kids"]?.array ?? [] where other["/T"] == nil { other["/AP"] = nil; other["/V"] = nil }
        var child = widget
        for _ in 0..<32 {
            let parent = child["/Parent"], group = parent ?? doc.root["/AcroForm"], key = parent == nil ? "/Fields" : "/Kids"
            guard let list = group?[key]?.array, child.isIndirect else { break }
            let kept = doc.newArray()
            for x in list where x.objectID != child.objectID { kept.append(x) }
            group?[key] = kept
            guard kept.count == 0, let parent else { break }
            child = parent
        }
        doc.root["/AcroForm"]?["/XFA"] = nil
    }

    /// Every other place that quotes the removed text.
    /// - Parameter pages: The redacted pages.
    public static func document(_ doc: QPDFDocument, pages: Set<Int>, removed: RemovedText) -> Counts {
        var counts = Counts()
        let ids = Set(pages.map { doc.page($0).objectID })
        for i in 0..<doc.pageCount {
            let page = doc.page(i)
            page["/Thumb"] = nil
            if pages.contains(i) { for key in ["/PieceInfo", "/Metadata", "/B", "/AA"] { page[key] = nil } }
            guard !removed.isEmpty, let list = page["/Annots"]?.array else { continue }
            var kept: [PDFObject] = []
            for a in list {
                if a["/Subtype"]?.name == "/Link" {
                    let targets = [a["/A"]?["/URI"], a["/A"]?["/F"], a["/PA"]?["/URI"], a["/Contents"], a["/Alt"]].compactMap { $0?.string }
                    if targets.contains(where: { removed.isQuoted(in: $0.removingPercentEncoding ?? $0) }) { counts.links += 1; continue }
                } else {
                    let texts = ["/Contents", "/RC", "/Subj", "/V", "/TU", "/Alt"].compactMap { a[$0]?.string }
                    if texts.contains(where: removed.isQuoted) {
                        if a["/Subtype"]?.name == "/Widget" { counts.fields += 1; clearField(doc, widget: a) } else { counts.annotations += 1 }
                        continue
                    }
                }
                kept.append(a)
            }
            if kept.count != list.count { setAnnotations(doc, page, kept) }
        }
        // Metadata can hold earlier titles, subjects and even whole edit histories.
        doc.root["/Metadata"] = nil
        doc.root["/PieceInfo"] = nil
        if let info = doc.trailer["/Info"] {
            for key in info.keys { if let v = info[key]?.string, removed.isQuoted(in: v) { info[key] = nil; counts.properties += 1 } }
        }
        if !removed.isEmpty { counts.bookmarks = outlines(doc, removed); counts.fields += values(doc, removed) }
        counts.descriptions = structure(doc, pages: ids, removed)
        return counts
    }

    private static func outlines(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        guard let first = doc.root["/Outlines"]?["/First"] else { return 0 }
        var stack = [first], seen: Set<Int> = [], n = 0
        while let item = stack.popLast(), seen.count < 100_000 {
            guard item.isDictionary, seen.insert(item.objectID).inserted else { continue }
            if let t = item["/Title"]?.string, removed.isQuoted(in: t) { item["/Title"] = doc.newString("Redacted"); n += 1 }
            if let uri = item["/A"]?["/URI"]?.string, removed.isQuoted(in: uri) { item["/A"] = nil }
            if let x = item["/Next"] { stack.append(x) }
            if let x = item["/First"] { stack.append(x) }
        }
        return n
    }
    /// Values of fields that have no visible place.
    private static func values(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        var stack = doc.root["/AcroForm"]?["/Fields"]?.array ?? [], seen: Set<Int> = [], n = 0
        while let f = stack.popLast(), seen.count < 100_000 {
            guard f.isDictionary, !f.isIndirect || seen.insert(f.objectID).inserted else { continue }
            if let v = f["/V"], let t = v.string ?? (v.isStream ? v.streamData().map { String(decoding: $0, as: UTF8.self) } : nil), removed.isQuoted(in: t) {
                for key in ["/V", "/DV", "/RV", "/AP"] { f[key] = nil }
                for k in f["/Kids"]?.array ?? [] { k["/AP"] = nil }
                n += 1
            }
            stack += f["/Kids"]?.array ?? []
        }
        return n
    }
    /// Reading aids for tagged files: text stored next to the page that says what a picture or passage shows.
    private static func structure(_ doc: QPDFDocument, pages: Set<Int>, _ removed: RemovedText) -> Int {
        guard let tree = doc.root["/StructTreeRoot"] else { return 0 }
        var stack: [(PDFObject, Int)] = [(tree, 0)], seen: Set<Int> = [], n = 0
        while let (e, inherited) = stack.popLast(), seen.count < 2_000_000 {
            if let list = e.array { for x in list where x.isDictionary || x.isArray { stack.append((x, inherited)) }; continue }
            guard e.isDictionary, !e.isIndirect || seen.insert(e.objectID).inserted else { continue }
            let page = e["/Pg"]?.objectID ?? inherited
            for key in ["/ActualText", "/Alt", "/E", "/T"] {
                guard let v = e[key]?.string else { continue }
                if pages.contains(page) || removed.isQuoted(in: v) { e[key] = nil; n += 1 }
            }
            if let k = e["/K"] { stack.append((k, page)) }
        }
        return n
    }
}
