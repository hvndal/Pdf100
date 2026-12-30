import Foundation

/// The document outline, which readers show as bookmarks or chapters.
public enum Outlines {
    public struct Item: Equatable, Sendable {
        public var title: String
        /// Zero-based, or nil if it leads somewhere other than a page.
        public var page: Int?
        public var children: [Item]
        public init(title: String, page: Int?, children: [Item] = []) { self.title = title; self.page = page; self.children = children }
    }

    public static func read(_ doc: QPDFDocument) -> [Item] {
        guard let first = doc.root["/Outlines"]?["/First"] else { return [] }
        var pages: [Int: Int] = [:]
        for i in 0..<doc.pageCount { pages[doc.page(i).objectID] = i }
        var seen: Set<Int> = [], names: [String: PDFObject]?
        func page(_ destination: PDFObject?, _ depth: Int = 0) -> Int? {
            guard let d = destination, depth < 8 else { return nil }
            if d.isDictionary { return page(d["/D"], depth + 1) }
            if let n = d.name { return page(doc.root["/Dests"]?[n], depth + 1) }
            if d.isString {
                if names == nil { names = [:]; collect(doc.root["/Names"]?["/Dests"], into: &names!, 0) }
                return page(d.string.flatMap { names?[$0] }, depth + 1)
            }
            guard d.isArray, d.count > 0 else { return nil }
            // Some writers put the page number where the page itself belongs.
            if let n = d[0].int { return n >= 0 && n < doc.pageCount ? n : nil }
            return pages[d[0].objectID]
        }
        func level(_ start: PDFObject?, _ depth: Int) -> [Item] {
            var out: [Item] = [], node = start
            while let n = node, n.isDictionary, depth < 64, !n.isIndirect || seen.insert(n.objectID).inserted {
                let action = n["/A"]
                let target = n["/Dest"] ?? (action?["/S"]?.name == "/GoTo" ? action?["/D"] : nil)
                out.append(Item(title: n["/Title"]?.string ?? "", page: page(target), children: level(n["/First"], depth + 1)))
                node = n["/Next"]
            }
            return out
        }
        return level(first, 0)
    }
    private static func collect(_ node: PDFObject?, into names: inout [String: PDFObject], _ depth: Int) {
        guard let node, depth < 32 else { return }
        if let n = node["/Names"]?.array { for i in stride(from: 0, to: n.count - 1, by: 2) { if let k = n[i].string { names[k] = n[i + 1] } } }
        for k in node["/Kids"]?.array ?? [] { collect(k, into: &names, depth + 1) }
    }

    /// Replaces the outline. Items without a page get the page of their first child, or the first page.
    public static func write(_ items: [Item], to doc: QPDFDocument) {
        guard !items.isEmpty else {
            doc.root["/Outlines"] = nil
            if doc.root["/PageMode"]?.name == "/UseOutlines" { doc.root["/PageMode"] = nil }
            return
        }
        let root = doc.makeIndirect(doc.newDictionary(["/Type": doc.newName("Outlines")]))
        func target(_ i: Item) -> Int { max(0, min(i.page ?? i.children.first.map(target) ?? 0, doc.pageCount - 1)) }
        func add(_ list: [Item], under parent: PDFObject) -> Int {
            let nodes = list.map { _ in doc.makeIndirect(doc.newDictionary()) }
            var total = 0
            for (k, item) in list.enumerated() {
                let n = nodes[k], p = target(item), g = doc.geometry(ofPage: p)
                n["/Title"] = doc.newString(item.title)
                n["/Parent"] = parent
                if k > 0 { n["/Prev"] = nodes[k - 1] }
                if k + 1 < nodes.count { n["/Next"] = nodes[k + 1] }
                // The corner that is at the top left as people see the page. Zero keeps the reader's zoom.
                let corner = g.pageRect(left: 0, top: 0, width: 0, height: 0)
                n["/Dest"] = doc.newArray([doc.page(p), doc.newName("XYZ"), doc.newReal(corner[0]), doc.newReal(corner[3]), doc.newInt(0)])
                let inside = item.children.isEmpty ? 0 : add(item.children, under: n)
                // Open, so the count of visible entries includes what is below.
                if inside > 0 { n["/Count"] = doc.newInt(inside) }
                total += 1 + inside
            }
            parent["/First"] = nodes[0]; parent["/Last"] = nodes[nodes.count - 1]
            return total
        }
        root["/Count"] = doc.newInt(add(items, under: root))
        doc.root["/Outlines"] = root
        if doc.root["/PageMode"] == nil || doc.root["/PageMode"]?.name == "/UseNone" { doc.root["/PageMode"] = doc.newName("UseOutlines") }
    }
}
