import FormatKit
import Foundation
import QPDFKit

/// Adds a structure tree to a PDF, so screen readers know what is a heading, a list or a table and in which order to read.
final class ExportTagger {
    struct Outcome {
        var alreadyTagged = false
        var pagesWithoutText: [Int] = []
        /// Pages where many letters have no known meaning.
        var unreadable: [Int] = []
        var pictures = 0
        var headings = 0, tables = 0, lists = 0
        var openFonts: Set<String> = []
        var failed: [Int] = []
    }

    /// One element of the tree while it is being built.
    private final class Node {
        let type: String
        var children: [Child] = []
        var alt: String?
        var attributes: [(owner: String, entries: [(String, String)])] = []
        /// The page most of it is on.
        var page: Int
        init(_ type: String, page: Int) { self.type = type; self.page = page }
    }
    private enum Child {
        case node(Node)
        /// Content that will be marked on a page. The number identifies it.
        case content(Int)
        case annotation(page: Int, index: Int)
    }
    private struct Slot { var node: Node; var page: Int }
    private struct Mark { var page: Int; var form: PDFObject?; var id: Int; var order: Int }

    private let document: QPDFDocument
    private let language: String
    private var slots: [Slot] = []
    /// Which slot the text or picture drawn by an instruction belongs to, with its place in reading order.
    private var owners: [Int: [LayoutSource: (slot: Int, order: Int)]] = [:]
    private var marks: [Int: [Mark]] = [:]
    private var parents: [(key: Int, items: [Int])] = [] // slots per marked id
    private var nextKey = 0

    init(_ document: QPDFDocument, language: String) { self.document = document; self.language = language }

    static func isTagged(_ d: QPDFDocument) -> Bool {
        guard let tree = d.root["/StructTreeRoot"], tree.isDictionary, let k = tree["/K"], !k.isNull, !(k.isArray && k.count == 0) else { return false }
        return d.root["/MarkInfo"]?["/Marked"]?.bool == true
    }

    func run(progress: (Int, Int) -> Void) throws -> Outcome {
        var outcome = Outcome()
        let count = document.pageCount
        let first = ExportReader(document)
        let analyzer = LayoutAnalyzer()
        var uses: [Int: Int] = [:]
        var pictures: [Int: [(rect: LayoutRect, id: String, source: LayoutSource)]] = [:]
        for n in 0..<count {
            try Task.checkCancellation()
            progress(n, 2 * count)
            var page = try first.read(n)
            for f in page.forms { uses[f, default: 0] += 1 }
            for f in page.fonts where f.visible && !f.font.embedded { outcome.openFonts.insert(f.font.family) }
            if page.unknown * 5 > page.glyphs, page.glyphs > 0 { outcome.unreadable.append(n) }
            let h = page.layout.height
            pictures[n] = page.pictures.map { p in
                let c = [p.matrix.apply(0, 0), p.matrix.apply(1, 0), p.matrix.apply(1, 1), p.matrix.apply(0, 1)]
                let l = c.map(\.x).min() ?? 0, r = c.map(\.x).max() ?? 0, b = c.map(\.y).min() ?? 0, t = c.map(\.y).max() ?? 0
                return (LayoutRect(left: l, top: h - t, right: r, bottom: h - b), p.id, p.source)
            }
            page.layout.links = linkAreas(n)
            analyzer.add(page.layout)
        }
        first.nameLetters()
        let layout = analyzer.finish()
        outcome.pagesWithoutText = layout.pagesWithoutText

        let top = Node("Document", page: 0)
        build(layout, top, pictures, &outcome)
        removeOldTags()

        let second = ExportReader(document, options: .init(keepStreams: true))
        for n in 0..<count {
            try Task.checkCancellation()
            progress(count + n, 2 * count)
            try mark(n, reader: second, uses: uses)
        }
        write(top)
        return outcome
    }

    // MARK: Reading order into elements

    private func linkAreas(_ n: Int) -> [LayoutLink] {
        let g = document.geometry(ofPage: n)
        return (document.page(n)["/Annots"]?.array ?? []).enumerated().compactMap { i, a in
            guard a["/Subtype"]?.name == "/Link", let r = a["/Rect"]?.numbers, r.count == 4 else { return nil }
            let t = g.fromTop(r)
            return LayoutLink(rect: LayoutRect(x: t.left, y: t.top, width: t.width, height: t.height), url: "\(i)")
        }
    }

    private func slot(_ node: Node, page: Int) -> Int {
        slots.append(Slot(node: node, page: page))
        node.children.append(.content(slots.count - 1))
        return slots.count - 1
    }

    private func build(_ layout: LayoutResult, _ top: Node, _ pictures: [Int: [(rect: LayoutRect, id: String, source: LayoutSource)]], _ outcome: inout Outcome) {
        var order = 0
        var linked: Set<String> = []
        var votes: [Int: [LayoutSource: [Int: (count: Int, order: Int)]]] = [:]

        func text(_ lines: [LayoutLine], into node: Node, page: Int) {
            var current: (link: String?, slot: Int)?
            for l in lines {
                for w in l.words {
                    order += 1
                    if current == nil || current?.link != w.link {
                        if let link = w.link, let i = Int(link) {
                            let e = Node("Link", page: page)
                            node.children.append(.node(e))
                            current = (link, slot(e, page: page))
                            if linked.insert("\(page) \(i)").inserted { e.children.append(.annotation(page: page, index: i)) }
                        } else { current = (nil, slot(node, page: page)) }
                    }
                    guard let s = current?.slot else { continue }
                    for source in w.sources {
                        let old = votes[page]?[source]?[s]
                        votes[page, default: [:]][source, default: [:]][s] = ((old?.count ?? 0) + w.text.count, old?.order ?? order)
                    }
                }
            }
        }

        var open: Node?
        var lists: [(level: Int, node: Node)] = []
        var level = 0
        for page in layout.pages {
            let n = page.index
            for b in page.blocks {
                if case .listItem = b.kind {} else if case .image = b.kind {} else if !b.continues { lists = [] }
                switch b.kind {
                case let .heading(l):
                    // Levels may not be skipped on the way down.
                    level = min(l, level + 1)
                    let e = Node("H\(level)", page: n)
                    top.children.append(.node(e)); text(b.lines, into: e, page: n)
                    outcome.headings += 1
                    open = e
                case .paragraph:
                    if b.continues, let o = open { text(b.lines, into: o, page: n); continue }
                    let e = Node("P", page: n)
                    top.children.append(.node(e)); text(b.lines, into: e, page: n)
                    open = e
                case let .listItem(ordered, depth):
                    while let l = lists.last, l.level > depth { lists.removeLast() }
                    if lists.isEmpty || lists[lists.count - 1].level < depth {
                        let list = Node("L", page: n)
                        list.attributes = [("List", [("ListNumbering", ordered ? "/Decimal" : "/Disc")])]
                        if let parent = lists.last?.node, case let .node(item)? = parent.children.last, case let .node(body)? = item.children.last { body.children.append(.node(list)) } else { top.children.append(.node(list)) }
                        lists.append((depth, list))
                        outcome.lists += 1
                    }
                    let item = Node("LI", page: n), label = Node("Lbl", page: n), body = Node("LBody", page: n)
                    text([LayoutLine(words: b.marker)], into: label, page: n)
                    text(b.lines, into: body, page: n)
                    item.children = [.node(label), .node(body)]
                    lists[lists.count - 1].node.children.append(.node(item))
                    open = body
                case let .table(t):
                    var table = Node("Table", page: n)
                    if b.continues, let o = open, o.type == "Table" { table = o } else { top.children.append(.node(table)); outcome.tables += 1 }
                    for (r, row) in t.rows.enumerated() {
                        let tr = Node("TR", page: n)
                        for c in row where !c.covered {
                            let head = r == 0 && t.header
                            let cell = Node(head ? "TH" : "TD", page: n)
                            var a: [(String, String)] = []
                            if c.columns > 1 { a.append(("ColSpan", "\(c.columns)")) }
                            if c.rows > 1 { a.append(("RowSpan", "\(c.rows)")) }
                            if head { a.append(("Scope", "/Column")) }
                            if !a.isEmpty { cell.attributes = [("Table", a)] }
                            text(c.lines, into: cell, page: n)
                            tr.children.append(.node(cell))
                        }
                        table.children.append(.node(tr))
                    }
                    open = table
                case let .image(id):
                    let e = Node("Figure", page: n)
                    outcome.pictures += 1
                    e.alt = "Picture \(outcome.pictures) on page \(n + 1)"
                    top.children.append(.node(e))
                    let s = slot(e, page: n)
                    for p in pictures[n] ?? [] where p.id == id || b.rect.grown(1).contains(p.rect.midX, p.rect.midY) {
                        order += 1
                        votes[n, default: [:]][p.source, default: [:]][s] = (1, order)
                    }
                }
            }
            // Links and other notes that aren't on any text.
            for (i, a) in (document.page(n)["/Annots"]?.array ?? []).enumerated() where !linked.contains("\(n) \(i)") {
                let kind = a["/Subtype"]?.name ?? ""
                if kind == "/Popup" || kind == "/PrinterMark" || kind == "/TrapNet" || (a["/F"]?.int ?? 0) & 2 != 0 { continue }
                let e = Node(kind == "/Link" ? "Link" : kind == "/Widget" ? "Form" : "Annot", page: n)
                e.children.append(.annotation(page: n, index: i))
                top.children.append(.node(e))
            }
        }
        for (page, sources) in votes {
            owners[page] = sources.compactMapValues { v in
                v.max { ($0.value.count, -$0.value.order) < ($1.value.count, -$1.value.order) }.map { ($0.key, $0.value.order) }
            }
        }
    }

    // MARK: Marking the content

    private func removeOldTags() {
        let root = document.root
        root.drop("/StructTreeRoot")
        for n in 0..<document.pageCount {
            let page = document.page(n)
            page.drop("/StructParents")
            for a in page["/Annots"]?.array ?? [] { a.drop("/StructParent") }
        }
    }

    /// Instructions that only set something up, and may stand inside a marked part.
    private static let quiet: Set<String> = ["Tc", "Tw", "Tz", "TL", "Tf", "Tr", "Ts", "Td", "TD", "Tm", "T*", "w", "J", "j", "M", "d", "ri", "i", "gs", "g", "G", "rg", "RG", "k", "K", "cs", "CS", "sc", "scn", "SC", "SCN", "d0", "d1"]
    private static let paths: Set<String> = ["m", "l", "c", "v", "y", "h", "re", "W", "W*"]
    private static let paints: Set<String> = ["S", "s", "f", "F", "f*", "B", "B*", "b", "b*"]

    private func mark(_ n: Int, reader: ExportReader, uses: [Int: Int]) throws {
        let content = try reader.read(n)
        let page = document.page(n)
        let owned = owners[n] ?? [:]
        // Forms used in several places can't hold tags of their own, so each use counts as one piece.
        var whole = [Bool](repeating: false, count: content.streams.count)
        var inside: [Int: [LayoutSource: Int]] = [:] // slot votes for forms marked from outside
        for s in content.streams.indices where s > 0 {
            guard let form = content.streams[s].form, let p = content.streams[s].parent else { continue }
            whole[s] = whole[p.stream] || uses[form.objectID] != 1 || form.objectID == 0
        }
        func outer(_ s: Int) -> LayoutSource? {
            var s = s, at: LayoutSource?
            while s > 0, whole[s], let p = content.streams[s].parent { at = p; s = p.stream }
            return at
        }
        var units: [LayoutSource: (slot: Int, order: Int)] = [:]
        for (source, o) in owned.sorted(by: { $0.value.order < $1.value.order }) where source.stream < whole.count && whole[source.stream] {
            guard let place = outer(source.stream) else { continue }
            inside[o.slot, default: [:]][place, default: 0] += 1
            if units[place] == nil { units[place] = o }
        }
        for s in content.streams.indices where !whole[s] {
            let stream = content.streams[s]
            var edits: [Int: ExportRewriter.Edit] = [:]
            var items: [Int] = []
            var group: (slot: Int?, order: Int, from: Int, to: Int)?
            func close() {
                guard let g = group else { return }
                group = nil
                if let slot = g.slot {
                    let tag = slots[slot].node.type
                    edits[g.from, default: .init()].before = "/\(tag) <</MCID \(items.count)>> BDC"
                    marks[slot, default: []].append(Mark(page: n, form: stream.form, id: items.count, order: g.order))
                    items.append(slot)
                } else { edits[g.from, default: .init()].before = "/Artifact BMC" }
                edits[g.to, default: .init()].after = "EMC"
            }
            func add(_ slot: Int?, order: Int, from: Int, to: Int) {
                if let g = group, g.slot == slot { group?.to = to; group?.order = min(g.order, order) } else { close(); group = (slot, order, from, to) }
            }
            var kept: [Bool] = []
            var path: Int?
            for (i, op) in stream.ops.enumerated() {
                switch op.name {
                case "BMC", "BDC":
                    close()
                    let actual: Bool = { if case let .dictionary(d)? = op.operands.last { return d["ActualText"] != nil }; return false }()
                    let keep = op.name == "BDC" && (op.operands.first?.name == "OC" || (op.operands.first?.name == "Span" && actual))
                    kept.append(keep)
                    if !keep { edits[i] = .init(text: "") } else if actual, case let .dictionary(d)? = op.operands.last, d["MCID"] != nil, let t = d["ActualText"]?.string {
                        edits[i] = .init(text: "/Span <</ActualText \(ExportSyntax.hex(t))>> BDC")
                    }
                case "EMC":
                    close()
                    if kept.popLast() != true { edits[i] = .init(text: "") }
                case "MP", "DP": edits[i] = .init(text: "")
                case "Tj", "TJ", "'", "\"":
                    let o = owned[LayoutSource(stream: s, op: i)]
                    if o == nil, let g = group, Self.isBlank(op) { add(g.slot, order: g.order, from: i, to: i) } else { add(o?.slot, order: o?.order ?? 0, from: i, to: i) }
                case _ where Self.paths.contains(op.name): if path == nil { path = i }
                case _ where Self.paints.contains(op.name): add(nil, order: 0, from: path ?? i, to: i); path = nil
                case "n": path = nil
                case "Do", "BI":
                    let here = LayoutSource(stream: s, op: i)
                    let child = op.name == "Do" ? content.streams.firstIndex { $0.parent == here } : nil
                    if let child, !whole[child] { close(); continue } // tagged inside
                    let o = units[here] ?? owned[here]
                    add(o?.slot, order: o?.order ?? 0, from: i, to: i)
                case "sh": add(nil, order: 0, from: i, to: i)
                case _ where Self.quiet.contains(op.name): break
                default: close()
                }
            }
            close()
            guard !edits.isEmpty else { continue }
            let data = ExportRewriter.data(stream, edits)
            if let form = stream.form {
                form.setStream(data)
                if items.isEmpty { form.drop("/StructParents") } else { form.put("/StructParents", document.newInt(nextKey)); parents.append((nextKey, items)); nextKey += 1 }
            } else {
                page.put("/Contents", document.makeIndirect(document.newStream(data)))
                if !items.isEmpty { page.put("/StructParents", document.newInt(nextKey)); parents.append((nextKey, items)); nextKey += 1 }
            }
        }
        // Old marks inside shared forms would point to a tree that is gone.
        for s in content.streams.indices where whole[s] {
            guard let form = content.streams[s].form, form.objectID == 0 || cleaned.insert(form.objectID).inserted else { continue }
            var edits: [Int: ExportRewriter.Edit] = [:], kept: [Bool] = []
            for (i, op) in content.streams[s].ops.enumerated() {
                switch op.name {
                case "BMC", "BDC": let keep = op.operands.first?.name == "OC"; kept.append(keep); if !keep { edits[i] = .init(text: "") }
                case "EMC": if kept.popLast() != true { edits[i] = .init(text: "") }
                default: break
                }
            }
            if !edits.isEmpty { form.setStream(ExportRewriter.data(content.streams[s], edits)) }
            form.drop("/StructParents")
        }
    }
    private var cleaned: Set<Int> = []

    private static func isBlank(_ op: ExportOp) -> Bool {
        func blank(_ o: ExportOperand) -> Bool { switch o { case let .string(b): b.allSatisfy { $0 == 32 }; case let .array(a): a.allSatisfy(blank); default: true } }
        return op.operands.allSatisfy(blank)
    }

    // MARK: Writing the tree

    private func write(_ top: Node) {
        let root = document.root
        let tree = document.makeIndirect(document.newDictionary(["/Type": document.newName("/StructTreeRoot")]))
        var elements: [ObjectIdentifier: PDFObject] = [:]
        var annotations: [(Int, PDFObject)] = []

        func isEmpty(_ n: Node) -> Bool {
            n.children.allSatisfy { c in
                switch c {
                case let .node(x): isEmpty(x)
                case let .content(s): (marks[s] ?? []).isEmpty
                case .annotation: false
                }
            }
        }
        func make(_ n: Node, parent: PDFObject) -> PDFObject {
            let e = document.makeIndirect(document.newDictionary(["/Type": document.newName("/StructElem"), "/S": document.newName("/" + n.type)]))
            e.put("/P", parent)
            e.put("/Pg", document.page(n.page))
            if let alt = n.alt { e.put("/Alt", document.newString(alt)) }
            if !n.attributes.isEmpty {
                let list = n.attributes.map { a -> PDFObject in
                    let d = document.newDictionary(["/O": document.newName("/" + a.owner)])
                    for (k, v) in a.entries { d.put("/" + k, v.hasPrefix("/") ? document.newName(v) : document.newInt(Int(v) ?? 1)) }
                    return d
                }
                e.put("/A", list.count == 1 ? list[0] : document.newArray(list))
            }
            elements[ObjectIdentifier(n)] = e
            var kids: [PDFObject] = []
            for c in n.children {
                switch c {
                case let .node(x):
                    // Cells keep their place in the row even when empty. Anything else without content is left out.
                    if ["TD", "TH", "TR"].contains(x.type) || !isEmpty(x) { kids.append(make(x, parent: e)) }
                case let .content(s):
                    for m in (marks[s] ?? []).sorted(by: { $0.order < $1.order }) {
                        if m.page == n.page, m.form == nil { kids.append(document.newInt(m.id)); continue }
                        let r = document.newDictionary(["/Type": document.newName("/MCR"), "/MCID": document.newInt(m.id)])
                        r.put("/Pg", document.page(m.page))
                        if let f = m.form { r.put("/Stm", f) }
                        kids.append(r)
                    }
                case let .annotation(page, index):
                    guard let a = document.page(page)["/Annots"]?[index], a.isDictionary, a.isIndirect else { continue }
                    let r = document.newDictionary(["/Type": document.newName("/OBJR"), "/Obj": a])
                    r.put("/Pg", document.page(page))
                    kids.append(r)
                    a.put("/StructParent", document.newInt(nextKey))
                    annotations.append((nextKey, e))
                    nextKey += 1
                }
            }
            e.put("/K", kids.count == 1 ? kids[0] : document.newArray(kids))
            return e
        }
        // Annotations have to be objects of their own to be pointed at.
        for n in 0..<document.pageCount {
            guard let list = document.page(n)["/Annots"], list.isArray else { continue }
            for i in 0..<list.count where !list[i].isIndirect && list[i].isDictionary { list.set(document.makeIndirect(list[i]), at: i) }
        }
        tree.put("/K", make(top, parent: tree))
        var numbers: [(Int, PDFObject)] = annotations
        for p in parents { numbers.append((p.key, document.makeIndirect(document.newArray(p.items.map { elements[ObjectIdentifier(slots[$0].node)] ?? document.newNull() })))) }
        numbers.sort { $0.0 < $1.0 }
        let nums = document.newArray()
        for (k, v) in numbers { nums.append(document.newInt(k)); nums.append(v) }
        let parentTree = document.makeIndirect(document.newDictionary())
        parentTree.put("/Nums", nums)
        tree.put("/ParentTree", parentTree)
        tree.put("/ParentTreeNextKey", document.newInt(nextKey))
        root.put("/StructTreeRoot", tree)
    }

    private static func describe(_ a: PDFObject, in document: QPDFDocument) -> String {
        if let u = a["/A"]?["/URI"]?.string { return "Link to " + u }
        return a["/Subtype"]?.name == "/Link" ? "Link to another place in this document" : "Note"
    }

    /// Fills the gaps that tagged files often have: pictures without a description and links without a text.
    static func complete(_ document: QPDFDocument) throws {
        var pictures = 0
        if let tree = document.root["/StructTreeRoot"] {
            // Follow only the children, because every element also points back to its parent and page.
            var queue = [tree], seen: Set<Int> = []
            while let e = queue.popLast() {
                try Task.checkCancellation()
                if e.isIndirect, !seen.insert(e.objectID).inserted { continue }
                if e["/S"]?.name == "/Figure", e["/Alt"]?.string?.isEmpty ?? true, e["/ActualText"] == nil {
                    pictures += 1
                    e.put("/Alt", document.newString("Picture \(pictures)"))
                }
                if let k = e["/K"] { queue += (k.array ?? [k]).filter(\.isDictionary) }
            }
        }
        for n in 0..<document.pageCount {
            for a in document.page(n)["/Annots"]?.array ?? [] where a["/Subtype"]?.name != "/Widget" && a["/Contents"]?.string?.isEmpty ?? true { a.put("/Contents", document.newString(describe(a, in: document))) }
        }
    }

    /// The settings of the file that go with a tagged document.
    static func finish(_ document: QPDFDocument, language: String) {
        let root = document.root
        let info = document.newDictionary()
        info.put("/Marked", document.newBool(true))
        root.put("/MarkInfo", info)
        if root["/Lang"]?.string?.isEmpty ?? true { root.put("/Lang", document.newString(language)) }
        let view = document.newDictionary()
        if let old = root["/ViewerPreferences"] { for k in old.keys { if let v = old[k] { view.put(k, v) } } }
        view.put("/DisplayDocTitle", document.newBool(true))
        root.put("/ViewerPreferences", view)
        for n in 0..<document.pageCount {
            let page = document.page(n)
            page.put("/Tabs", document.newName("/S"))
        }
        // Screen readers read the tooltip of a form field.
        func fields(_ list: PDFObject?, _ depth: Int) {
            for f in list?.array ?? [] where depth < 40 {
                if let name = f["/T"]?.string, f["/TU"]?.string?.isEmpty ?? true { f.put("/TU", document.newString(name)) }
                fields(f["/Kids"], depth + 1)
            }
        }
        fields(root["/AcroForm"]?["/Fields"], 0)
    }
}
