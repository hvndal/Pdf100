import Foundation
import QPDFKit

/// A destination as (page, view), whatever way the file spelled it.
struct PageTarget {
    var page: Int
    /// "/XYZ", "/Fit", "/FitH" and so on.
    var view: String
    /// Nil keeps the reader's current value.
    var numbers: [Double?]

    /// The same view after the page's content moved by `m`.
    func moved(by m: PDFMatrix) -> PageTarget {
        guard m != .identity else { return self }
        func n(_ i: Int) -> Double? { numbers.indices.contains(i) ? numbers[i] : nil }
        let turned = abs(m.b) + abs(m.c) > 1e-6
        var out = self
        switch view {
        case "/XYZ":
            let p = m.apply(n(0) ?? 0, n(1) ?? 0)
            if turned {
                guard n(0) != nil, n(1) != nil else { return PageTarget(page: page, view: "/Fit", numbers: []) }
                out.numbers = [p.x, p.y, n(2)]
            } else { out.numbers = [n(0).map { _ in p.x }, n(1).map { _ in p.y }, n(2)] }
        case "/FitH", "/FitBH":
            if turned { return PageTarget(page: page, view: "/Fit", numbers: []) }
            out.numbers = [n(0).map { m.apply(0, $0).y }]
        case "/FitV", "/FitBV":
            if turned { return PageTarget(page: page, view: "/Fit", numbers: []) }
            out.numbers = [n(0).map { m.apply($0, 0).x }]
        case "/FitR":
            guard let l = n(0), let b = n(1), let r = n(2), let t = n(3) else { return PageTarget(page: page, view: "/Fit", numbers: []) }
            out.numbers = PageShift.rect([l, b, r, t], m)
        default: break
        }
        return out
    }
    func object(in doc: QPDFDocument, page target: PDFObject) -> PDFObject {
        doc.newArray([target, doc.newName(view)] + numbers.map { $0.map { doc.newReal($0) } ?? doc.newNull() })
    }
}

/// An input file opened for taking pages out of, with the parts of its catalog that point at pages read on demand.
final class AssemblySource {
    let doc: QPDFDocument
    let name: String
    let pageCount: Int
    /// Object number to page index.
    let indexOfPage: [Int: Int]

    init(_ doc: QPDFDocument, name: String) {
        self.doc = doc; self.name = name
        pageCount = doc.pageCount
        var map: [Int: Int] = [:]
        for i in 0..<pageCount { map[doc.page(i).objectID] = i }
        indexOfPage = map
    }

    // MARK: Destinations

    private(set) lazy var namedDests: [(name: Data, dest: PDFObject)] = {
        var out = NameTree.entries(doc.root["/Names"]?["/Dests"])
        if let old = doc.root["/Dests"], old.isDictionary {
            for k in old.keys { if let v = old[k] { out.append((Data(PDFName.bytes(k).dropFirst()), v)) } }
        }
        return out
    }()
    private lazy var destByName: [Data: PDFObject] = Dictionary(namedDests.map { ($0.name, $0.dest) }, uniquingKeysWith: { a, _ in a })

    /// Finds the page a destination leads to: an explicit array, a name, or a dictionary holding one.
    func resolve(_ dest: PDFObject?, depth: Int = 0) -> PageTarget? {
        guard let dest, depth < 8 else { return nil }
        if dest.isArray {
            guard dest.count > 0 else { return nil }
            let first = dest[0]
            let page: Int
            if first.isDictionary, let i = indexOfPage[first.objectID] { page = i } else if let n = first.int, (0..<pageCount).contains(n) { page = n } else { return nil }
            let view = dest.count > 1 ? dest[1].name ?? "/Fit" : "/Fit"
            let numbers: [Double?] = dest.count > 2 ? (2..<dest.count).map { dest[$0].double } : []
            return PageTarget(page: page, view: view, numbers: numbers)
        }
        if dest.isDictionary { return resolve(dest["/D"], depth: depth + 1) }
        if let bytes = dest.bytes { return resolve(destByName[bytes], depth: depth + 1) }
        if let n = dest.name { return resolve(destByName[Data(PDFName.bytes(n).dropFirst())], depth: depth + 1) }
        return nil
    }
    /// Where a link or bookmark goes inside this file, or nil if it leads elsewhere or nowhere.
    func target(of holder: PDFObject) -> PageTarget? {
        if let d = holder["/Dest"] { return resolve(d) }
        if let a = holder["/A"], a["/S"]?.name == "/GoTo" { return resolve(a["/D"]) }
        return nil
    }

    // MARK: Bookmarks

    struct Node { let object: PDFObject; let target: PageTarget?; let children: [Node]; var hasAction: Bool }
    private(set) lazy var outline: [Node] = {
        guard let root = doc.root["/Outlines"], root.isDictionary else { return [] }
        var seen: Set<Int> = [root.objectID]
        func read(_ first: PDFObject?, _ depth: Int) -> [Node] {
            var out: [Node] = [], next = first
            while let item = next, item.isDictionary, depth < 60 {
                if item.objectID != 0, !seen.insert(item.objectID).inserted { break }
                let t = target(of: item)
                out.append(Node(object: item, target: t, children: read(item["/First"], depth + 1), hasAction: t == nil && item["/A"] != nil))
                next = item["/Next"]
            }
            return out
        }
        return read(root["/First"], 0)
    }()

    // MARK: Page labels

    struct Label: Equatable { var style: String?; var prefix: String; var number: Int }
    var hasLabels: Bool { !labelRanges.isEmpty }
    private lazy var labelRanges: [(start: Int, label: Label)] = NumberTree.entries(doc.root["/PageLabels"]).compactMap { k, v in
        v.isDictionary && k >= 0 ? (k, Label(style: v["/S"]?.name, prefix: v["/P"]?.string ?? "", number: max(1, v["/St"]?.int ?? 1))) : nil
    }.sorted { $0.0 < $1.0 }
    func label(ofPage i: Int) -> Label {
        guard let r = labelRanges.last(where: { $0.start <= i }) else { return Label(style: "/D", prefix: "", number: i + 1) }
        return Label(style: r.label.style, prefix: r.label.prefix, number: r.label.number + i - r.start)
    }

    // MARK: Tags

    /// One entry under a structure element.
    enum Kid { case element(Int), content(Int), marked(PDFObject), object(PDFObject) }
    var tagRoot: PDFObject? { doc.root["/StructTreeRoot"].flatMap { $0.isDictionary ? $0 : nil } }
    private(set) lazy var parentTree: [Int: PDFObject] = Dictionary(NumberTree.entries(tagRoot?["/ParentTree"]), uniquingKeysWith: { a, _ in a })
    private var kidCache: [Int: [Kid]] = [:]
    /// The children of an element, by object number. Cached, because splitting a file asks once per part.
    func kids(_ id: Int, of element: PDFObject) -> [Kid] {
        if let k = kidCache[id] { return k }
        guard let k = element["/K"] else { kidCache[id] = []; return [] }
        let list: [Kid] = (k.array ?? [k]).compactMap { item in
            if let n = item.int { return .content(n) }
            guard item.isDictionary else { return nil }
            switch item["/Type"]?.name {
            case "/MCR": return .marked(item)
            case "/OBJR": return .object(item)
            default: return item.objectID != 0 ? .element(item.objectID) : nil
            }
        }
        kidCache[id] = list
        return list
    }

    // MARK: Facts for notes

    var hasAttachments: Bool { doc.root["/Names"]?.has("/EmbeddedFiles") ?? false }
    private(set) lazy var isSigned: Bool = {
        guard let form = doc.root["/AcroForm"] else { return false }
        if (form["/SigFlags"]?.int ?? 0) & 1 != 0 { return true }
        return form["/Fields"]?.array?.contains { $0["/FT"]?.name == "/Sig" && $0["/V"] != nil } ?? false
    }()
    static let signedNote = "This file has a digital signature. Any change makes that signature invalid."
}

/// Name trees and number trees, read into flat lists.
enum NameTree {
    static func entries(_ root: PDFObject?) -> [(Data, PDFObject)] {
        var out: [(Data, PDFObject)] = []
        TreeWalk.leaves(root, "/Names") { k, v in if let b = k.bytes { out.append((b, v)) } }
        return out
    }
    /// A one-level tree. Readers need the names sorted.
    static func build(_ entries: [(Data, PDFObject)], in doc: QPDFDocument) -> PDFObject {
        let sorted = entries.sorted { $0.0.lexicographicallyPrecedes($1.0) }
        let list = doc.newArray()
        for (k, v) in sorted { list.append(doc.newBytes(k)); list.append(v) }
        return doc.makeIndirect(doc.newDictionary(["/Names": list]))
    }
}
enum NumberTree {
    static func entries(_ root: PDFObject?) -> [(Int, PDFObject)] {
        var out: [(Int, PDFObject)] = []
        TreeWalk.leaves(root, "/Nums") { k, v in if let n = k.int { out.append((n, v)) } }
        return out
    }
}
private enum TreeWalk {
    static func leaves(_ root: PDFObject?, _ key: String, _ body: (PDFObject, PDFObject) -> Void) {
        var stack = root.map { [$0] } ?? [], seen: Set<Int> = []
        while let node = stack.popLast() {
            guard node.isDictionary, node.objectID == 0 || seen.insert(node.objectID).inserted else { continue }
            if let list = node[key] { for i in stride(from: 0, to: list.count - 1, by: 2) { body(list[i], list[i + 1]) } }
            if let kids = node["/Kids"]?.array { stack.append(contentsOf: kids.reversed()) }
        }
    }
}
