import Foundation
import QPDFKit

/// Builds a new PDF from pages of other PDFs and carries over what belongs to those pages: links, form fields,
/// bookmarks, page labels, layers and accessibility tags. Pages that aren't taken can't leak into the result,
/// because the engine never follows a reference to a page that wasn't copied.
final class PageAssembler {
    let out = QPDFDocument()
    /// True when the result still stands for the whole input, so its attachments come along.
    private let keepsAttachments: Bool
    private var sources: [AssemblySource] = []
    /// Where each source page went. The matrix takes the source's page space to the target's.
    private struct Place { let page: PDFObject; let matrix: PDFMatrix }
    private var placed: [[Int: [Place]]] = []
    private struct Added {
        let page: PDFObject
        /// Source number and page index, or nil for a blank page.
        let origin: (source: Int, page: Int)?
        /// False for the second and later copies of a page.
        let isFirst: Bool
        /// Annotations of the new page beside the originals they came from, with the source they belong to.
        var annotations: [(new: PDFObject, old: PDFObject, source: Int)]
        let isSheet: Bool
    }
    private var added: [Added] = []
    private var drawings: [String: PDFObject] = [:]
    private var bookmarkWrappers: [Int: String] = [:]
    private(set) var facts = AssemblyFacts()
    var pageCount: Int { added.count }

    init(keepsAttachments: Bool) { self.keepsAttachments = keepsAttachments }

    private func number(_ s: AssemblySource) -> Int {
        if let i = sources.firstIndex(where: { $0 === s }) { return i }
        sources.append(s); placed.append([:])
        return sources.count - 1
    }

    // MARK: Adding pages

    func add(_ source: AssemblySource, page index: Int, rotation: Int = 0) throws {
        let s = number(source)
        let original = source.doc.page(index)
        original["/B"] = nil // article threads run through the whole file
        let isFirst = placed[s][index] == nil
        let page: PDFObject
        if isFirst {
            page = out.copyForeign(original)
            for key in ["/Resources", "/MediaBox", "/CropBox", "/Rotate"] where original[key] == nil {
                if let v = original.inherited(key) { page[key] = bring(v) }
            }
        } else {
            page = shallow(out.copyForeign(original))
        }
        // The engine hands out its first copy again, with whatever turn that one got.
        if !isFirst || rotation % 360 != 0 { page["/Rotate"] = out.newInt((((PageGeometry(page: original).rotation + rotation) % 360) + 360) % 360) }
        page["/Parent"] = nil
        var pairs: [(PDFObject, PDFObject, Int)] = []
        let old = original["/Annots"]?.array ?? []
        if isFirst {
            let new = page["/Annots"]?.array ?? []
            if new.count == old.count { for (n, o) in zip(new, old) where o.isDictionary { pairs.append((n, o, s)) } }
        } else {
            for o in old where o.isDictionary { pairs.append((shallow(o.isIndirect ? out.copyForeign(o) : bring(o)), o, s)) }
        }
        for (n, _, _) in pairs where n["/P"] != nil { n["/P"] = page }
        placed[s][index, default: []].append(Place(page: page, matrix: .identity))
        added.append(Added(page: page, origin: (s, index), isFirst: isFirst, annotations: pairs, isSheet: false))
        try out.check()
    }

    /// A page with vector content of its own and nothing else.
    func addBlank(width: Double, height: Double, content: String) {
        added.append(Added(page: newPage(width, height, Data(content.utf8), xobjects: [:]), origin: nil, isFirst: true, annotations: [], isSheet: false))
    }

    /// One page of a source drawn on a sheet.
    struct Placement {
        var source: AssemblySource
        var page: Int
        /// From the page as people see it (upright, origin bottom left) to the sheet.
        var matrix: PDFMatrix
        /// [left, bottom, right, top] on the sheet. Nothing is drawn outside it.
        var clip: [Double]?
    }
    /// A sheet that shows other pages as reusable drawings, so their text stays text. `before` and `after` are content of the sheet itself.
    func addSheet(width: Double, height: Double, _ placements: [Placement], before: String = "", after: String = "", font: Bool = false) throws {
        var names: [String: PDFObject] = [:], content = before.isEmpty ? "" : "q\n\(before)\nQ\n"
        var pairs: [(PDFObject, PDFObject, Int)] = [], homes: [(Int, Int, PDFMatrix)] = []
        for (k, p) in placements.enumerated() {
            let s = number(p.source)
            let g = p.source.doc.geometry(ofPage: p.page)
            let key = "\(s)-\(p.page)"
            if drawings[key] == nil {
                let x = try out.pageAsXObject(from: p.source.doc, index: p.page)
                // The engine frames a page by its trim box. People see the crop box.
                x["/BBox"] = out.newArray(numbers: [g.x, g.y, g.x + g.width, g.y + g.height])
                let m = g.toDisplay
                x["/Matrix"] = out.newArray(numbers: [m.a, m.b, m.c, m.d, m.e, m.f])
                drawings[key] = x
            }
            names["/Page\(k)"] = drawings[key]
            content += "q\n"
            if let c = p.clip { content += "\(PDFNumber.list([c[0], c[1], c[2] - c[0], c[3] - c[1]])) re W n\n" }
            content += "\(p.matrix.operatorText)\n/Page\(k) Do\nQ\n"
            let full = g.toDisplay.then(p.matrix)
            homes.append((s, p.page, full))
            for o in p.source.doc.page(p.page)["/Annots"]?.array ?? [] where o.isDictionary {
                let n = shallow(o.isIndirect ? out.copyForeign(o) : bring(o))
                PageShift.annotation(n, by: full)
                if let c = p.clip, let r = n["/Rect"]?.numbers, r.count == 4 {
                    let i = [max(c[0], r[0]), max(c[1], r[1]), min(c[2], r[2]), min(c[3], r[3])]
                    if i[2] <= i[0] || i[3] <= i[1] { continue }
                    n["/Rect"] = out.newArray(numbers: i); n["/QuadPoints"] = nil
                }
                pairs.append((n, o, s))
            }
        }
        if !after.isEmpty { content += "q\n\(after)\nQ\n" }
        let page = newPage(width, height, Data(content.utf8), xobjects: names)
        if font, let r = page["/Resources"] {
            r["/Font"] = try out.parse("<< /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >>")
        }
        for (n, _, _) in pairs { n["/P"] = page }
        for (s, i, m) in homes { placed[s][i, default: []].append(Place(page: page, matrix: m)) }
        added.append(Added(page: page, origin: nil, isFirst: true, annotations: pairs, isSheet: true))
        try out.check()
    }
    private func newPage(_ w: Double, _ h: Double, _ content: Data, xobjects: [String: PDFObject]) -> PDFObject {
        let resources = out.newDictionary()
        if !xobjects.isEmpty {
            let x = out.newDictionary()
            for (k, v) in xobjects { x[k] = v }
            resources["/XObject"] = x
        }
        let page = out.newDictionary(["/Type": out.newName("Page"), "/MediaBox": out.newArray(numbers: [0, 0, w, h]), "/Resources": resources, "/Contents": out.newStream(content)])
        return out.makeIndirect(page)
    }

    /// Puts this source's bookmarks under one named after it.
    func nestBookmarks(of source: AssemblySource, under title: String) { bookmarkWrappers[number(source)] = title }

    // MARK: Copying values

    /// A copy of a value from a source, whether it is stored on its own or inline.
    func bring(_ v: PDFObject) -> PDFObject {
        if v.isIndirect { return out.copyForeign(v) }
        if let a = v.array { return out.newArray(a.map(bring)) }
        if v.isDictionary {
            let d = out.newDictionary()
            for k in v.keys { if let x = v[k] { d[k] = bring(x) } }
            return d
        }
        if let b = v.bytes { return out.newBytes(b) }
        if let n = v.name { return out.newName(n) }
        if let b = v.bool { return out.newBool(b) }
        if v.isNumber, let n = try? out.parse(v.syntax) { return n }
        return out.newNull()
    }
    /// A new object with the same entries.
    private func shallow(_ d: PDFObject) -> PDFObject {
        let copy = out.newDictionary()
        for k in d.keys { copy[k] = d[k] }
        return out.makeIndirect(copy)
    }

    // MARK: Finishing

    func finish(_ options: QPDFWriteOptions = QPDFWriteOptions()) throws -> Data {
        facts.signed = sources.contains(where: \.isSigned)
        facts.unlocked = sources.contains(where: \.doc.isEncrypted)
        let root = out.root
        guard let pages = root["/Pages"] else { throw QPDFError(.other, "No page tree.") }
        pages["/Kids"] = out.newArray(added.map(\.page))
        pages["/Count"] = out.newInt(added.count)
        for a in added { a.page["/Parent"] = pages }

        let removed = fixLinks()
        for a in added {
            let list = a.annotations.map(\.new).filter { !removed.contains($0.objectID) || $0.objectID == 0 }
            a.page["/Annots"] = list.isEmpty ? nil : out.newArray(list)
        }
        fixPopups()
        writeForm(root)
        writeCatalog(root)
        writeOutline(root)
        writeLabels(root)
        writeTags(root, without: removed)
        try out.check()
        return try out.write(options)
    }
    private func home(_ source: Int, _ t: PageTarget) -> PDFObject? {
        guard let p = placed[source][t.page]?.first else { return nil }
        return t.moved(by: p.matrix).object(in: out, page: p.page)
    }

    /// Points links at the new pages. Links to pages that weren't taken go, because they would do nothing.
    private func fixLinks() -> Set<Int> {
        var gone: Set<Int> = []
        for a in added {
            for (new, old, s) in a.annotations {
                guard let t = sources[s].target(of: old) else { continue }
                if let d = home(s, t) {
                    if new["/Dest"] != nil { new["/Dest"] = d } else if let action = new["/A"] {
                        let copy = out.newDictionary()
                        for k in action.keys where k != "/SD" { copy[k] = action[k] }
                        copy["/D"] = d
                        new["/A"] = copy
                    }
                } else if old["/Subtype"]?.name == "/Link" {
                    gone.insert(new.objectID); facts.deadLinks += 1
                    if new.objectID == 0 { new["/Dest"] = nil; new["/A"] = nil }
                }
            }
        }
        return gone
    }
    /// Copies of a page have copies of its notes. Their pop-up windows should pair up with each other.
    private func fixPopups() {
        for a in added where !a.isFirst || a.isSheet {
            var twin: [Int: PDFObject] = [:]
            for (new, old, _) in a.annotations where old.objectID != 0 { twin[old.objectID] = new }
            for (new, old, _) in a.annotations {
                for key in ["/Popup", "/IRT"] { if let o = old[key] { new[key] = twin[o.objectID] } }
                if old["/Subtype"]?.name == "/Popup", let p = old["/Parent"] { new["/Parent"] = twin[p.objectID] }
            }
        }
    }

    // MARK: Forms

    private func writeForm(_ root: PDFObject) {
        let form = out.newDictionary(), fields = out.newArray(), order = out.newArray(), resources = out.newDictionary()
        var names: Set<String> = [], first = true, baseStyle: String?, baseAlign = 0
        for (s, source) in sources.enumerated() {
            guard let old = source.doc.root["/AcroForm"], old.isDictionary else { continue }
            if old["/XFA"] != nil { facts.droppedXFA = true }
            // Fields that have a box on a page we took, found from the boxes up.
            var tops: [PDFObject] = [], keep: Set<Int> = []
            func climb(_ widget: PDFObject) -> PDFObject {
                var node = widget, depth = 0
                keep.insert(node.objectID)
                while let up = node["/Parent"], up.isDictionary, depth < 60 { node = up; keep.insert(node.objectID); depth += 1 }
                return node
            }
            var seen: Set<Int> = []
            for a in added where a.origin?.source == s && a.isFirst {
                for (new, old, _) in a.annotations where old["/Subtype"]?.name == "/Widget" {
                    let top = climb(new)
                    if seen.insert(top.objectID).inserted { tops.append(top) }
                }
            }
            if !added.contains(where: { $0.isSheet }), placed[s].count == source.pageCount {
                // Every page is here, so fields without a box (used by calculations) stay too.
                for f in old["/Fields"]?.array ?? [] where f.isIndirect {
                    let new = out.copyForeign(f)
                    if seen.insert(new.objectID).inserted { tops.append(new) }
                }
            } else {
                var done: Set<Int> = []
                func prune(_ f: PDFObject, _ depth: Int) {
                    guard depth < 60, done.insert(f.objectID).inserted, let kids = f["/Kids"]?.array else { return }
                    let left = kids.filter { keep.contains($0.objectID) }
                    f["/Kids"] = out.newArray(left)
                    for k in left { prune(k, depth + 1) }
                }
                for t in tops { prune(t, 0) }
            }
            // Second copies of a page get fields of their own, so each copy can be filled separately.
            for a in added where a.origin?.source == s && !a.isFirst { tops += cloneFields(a) }
            guard !tops.isEmpty else { continue }

            let swaps = mergeResources(old["/DR"], into: resources)
            let style = old["/DA"]?.string, align = old["/Q"]?.int ?? 0
            if first {
                baseStyle = style; baseAlign = align
                if let v = old["/DA"] { form["/DA"] = bring(v) }
                if let v = old["/Q"] { form["/Q"] = bring(v) }
                first = false
            }
            for t in tops {
                if !swaps.isEmpty { restyle(t, swaps, 0) }
                if t["/DA"] == nil, let style, style != baseStyle || !swaps.isEmpty { t["/DA"] = out.newString(Self.renamed(style, swaps)) }
                if t["/Q"] == nil, align != baseAlign { t["/Q"] = out.newInt(align) }
                let name = t["/T"]?.string ?? "Field"
                var free = name, n = 2
                while names.contains(free) { free = "\(name)_\(n)"; n += 1 }
                if free != name { t["/T"] = out.newString(free); facts.renamedFields = facts.renamedFields || sources.count > 1 }
                names.insert(free)
                fields.append(t)
            }
            if old["/NeedAppearances"]?.bool == true { form["/NeedAppearances"] = out.newBool(true) }
            if let f = old["/SigFlags"]?.int { form["/SigFlags"] = out.newInt((form["/SigFlags"]?.int ?? 0) | f) }
            for c in old["/CO"]?.array ?? [] where c.isIndirect {
                let new = out.copyForeign(c)
                if keep.contains(new.objectID) || placed[s].count == source.pageCount { order.append(new) }
            }
        }
        guard fields.count > 0 else { return }
        form["/Fields"] = fields
        if order.count > 0 { form["/CO"] = order }
        if !resources.keys.isEmpty { form["/DR"] = resources }
        root["/AcroForm"] = out.makeIndirect(form)
    }
    private func cloneFields(_ a: Added) -> [PDFObject] {
        var twins: [Int: PDFObject] = [:], tops: [PDFObject] = []
        func parent(_ node: PDFObject) -> PDFObject {
            if let t = twins[node.objectID] { return t }
            let copy = shallow(node)
            copy["/Kids"] = out.newArray(); copy["/Parent"] = nil
            twins[node.objectID] = copy
            attach(copy, under: node["/Parent"])
            return copy
        }
        func attach(_ copy: PDFObject, under old: PDFObject?) {
            if let old, old.isDictionary { let p = parent(old); copy["/Parent"] = p; p["/Kids"]?.append(copy) } else { tops.append(copy) }
        }
        for (new, old, _) in a.annotations where old["/Subtype"]?.name == "/Widget" { let up = new["/Parent"]; new["/Parent"] = nil; attach(new, under: up) }
        return tops
    }
    /// Adds a form's shared fonts. Returns new names for those that clash with a different font of the same name.
    private func mergeResources(_ old: PDFObject?, into all: PDFObject) -> [String: String] {
        guard let old, old.isDictionary else { return [:] }
        var swaps: [String: String] = [:]
        for kind in old.keys {
            guard let group = old[kind] else { continue }
            guard group.isDictionary else { if all[kind] == nil { all[kind] = bring(group) }; continue }
            if all[kind] == nil { all[kind] = out.newDictionary() }
            guard let target = all[kind] else { continue }
            for name in group.keys {
                guard let item = group[name] else { continue }
                let new = bring(item)
                guard let have = target[name] else { target[name] = new; continue }
                if have.objectID == new.objectID && have.objectID != 0 || Self.sameFont(have, new) { continue }
                var n = 2
                while target.has("\(name)_\(n)") { n += 1 }
                target["\(name)_\(n)"] = new
                if kind == "/Font" { swaps[name] = "\(name)_\(n)" }
            }
        }
        return swaps
    }
    private static func sameFont(_ a: PDFObject, _ b: PDFObject) -> Bool {
        guard a.isDictionary, b.isDictionary, a["/FontDescriptor"] == nil, b["/FontDescriptor"] == nil else { return false }
        return ["/Subtype", "/BaseFont"].allSatisfy { a[$0]?.name == b[$0]?.name } && a["/Encoding"]?.syntax == b["/Encoding"]?.syntax
    }
    private func restyle(_ f: PDFObject, _ swaps: [String: String], _ depth: Int) {
        guard depth < 60 else { return }
        if let s = f["/DA"]?.string { f["/DA"] = out.newString(Self.renamed(s, swaps)) }
        for k in f["/Kids"]?.array ?? [] { restyle(k, swaps, depth + 1) }
    }
    private static func renamed(_ style: String, _ swaps: [String: String]) -> String {
        style.split(separator: " ").map { swaps[String($0)] ?? String($0) }.joined(separator: " ")
    }

    // MARK: The rest of the catalog

    private static let handled: Set<String> = ["/Type", "/Pages", "/Outlines", "/AcroForm", "/Names", "/Dests", "/PageLabels", "/StructTreeRoot", "/OpenAction",
                                               "/Threads", "/OCProperties", "/Perms", "/DSS", "/Collection", "/PieceInfo", "/MarkInfo"]
    private func writeCatalog(_ root: PDFObject) {
        guard let main = sources.first else { return }
        let old = main.doc.root, single = sources.count == 1
        let keys = single ? old.keys.filter { !Self.handled.contains($0) } : ["/Lang", "/ViewerPreferences", "/PageLayout", "/PageMode", "/Extensions"]
        for k in keys { if let v = old[k] { root[k] = bring(v) } }
        if single, keepsAttachments, let c = old["/Collection"] { root["/Collection"] = bring(c) }

        if let info = main.doc.trailer["/Info"], info.isDictionary {
            let copy = out.newDictionary()
            for k in info.keys where single || k != "/Title" { if let v = info[k] { copy[k] = bring(v) } }
            out.trailer["/Info"] = out.makeIndirect(copy)
        }
        if let open = old["/OpenAction"] {
            let isDest = open.isArray || open["/S"]?.name == "/GoTo"
            if !isDest { root["/OpenAction"] = bring(open) } else if let t = main.resolve(open.isArray ? open : open["/D"]), let d = home(0, t) { root["/OpenAction"] = d }
        }
        let names = out.newDictionary()
        var files: [(Data, PDFObject)] = [], scripts: [(Data, PDFObject)] = [], usedFiles: Set<Data> = [], usedScripts: Set<Data> = []
        func collect(_ tree: PDFObject?, _ list: inout [(Data, PDFObject)], _ used: inout Set<Data>) {
            for (k, v) in NameTree.entries(tree) {
                var key = k, n = 2
                while used.contains(key) { key = k + Data(" \(n)".utf8); n += 1 }
                used.insert(key); list.append((key, bring(v)))
            }
        }
        for s in sources {
            if s.hasAttachments { if keepsAttachments { collect(s.doc.root["/Names"]?["/EmbeddedFiles"], &files, &usedFiles) } else { facts.leftOutAttachments = true } }
            if root["/AcroForm"] != nil { collect(s.doc.root["/Names"]?["/JavaScript"], &scripts, &usedScripts) }
        }
        if !files.isEmpty { names["/EmbeddedFiles"] = NameTree.build(files, in: out) }
        if !scripts.isEmpty { names["/JavaScript"] = NameTree.build(scripts, in: out) }
        if single {
            // Links in here are explicit now, but other files and web pages may use these names.
            let dests: [(Data, PDFObject)] = main.namedDests.compactMap { n, d in main.resolve(d).flatMap { home(0, $0) }.map { (n, $0) } }
            if !dests.isEmpty { names["/Dests"] = NameTree.build(dests, in: out) }
        }
        if !names.keys.isEmpty { root["/Names"] = names }
        writeLayers(root)
    }

    private func writeLayers(_ root: PDFObject) {
        let olds = sources.compactMap { $0.doc.root["/OCProperties"] }.filter(\.isDictionary)
        guard let only = olds.first else { return }
        if olds.count == 1 { root["/OCProperties"] = bring(only); return }
        let groups = out.newArray(), order = out.newArray(), off = out.newArray(), locked = out.newArray(), radio = out.newArray(), auto = out.newArray()
        for o in olds {
            let all = o["/OCGs"]?.array ?? [], d = o["/D"]
            all.forEach { groups.append(bring($0)) }
            func ids(_ key: String) -> Set<Int> { Set((d?[key]?.array ?? []).map(\.objectID)) }
            let on = ids("/ON"), hidden = ids("/OFF"), startsOff = d?["/BaseState"]?.name == "/OFF"
            for g in all where hidden.contains(g.objectID) || startsOff && !on.contains(g.objectID) { off.append(bring(g)) }
            for (key, list) in [("/Order", order), ("/Locked", locked), ("/RBGroups", radio), ("/AS", auto)] { for x in d?[key]?.array ?? [] { list.append(bring(x)) } }
        }
        let d = out.newDictionary(["/Order": order])
        for (key, list) in [("/OFF", off), ("/Locked", locked), ("/RBGroups", radio), ("/AS", auto)] where list.count > 0 { d[key] = list }
        root["/OCProperties"] = out.newDictionary(["/OCGs": groups, "/D": d])
    }

    // MARK: Bookmarks

    private struct Item { let object: PDFObject; let children: [Item]; let open: Bool }
    private func writeOutline(_ root: PDFObject) {
        var top: [Item] = []
        for (s, source) in sources.enumerated() {
            func copy(_ n: AssemblySource.Node) -> Item? {
                let children = n.children.compactMap(copy)
                let dest = n.target.flatMap { home(s, $0) }
                // A heading whose own page is gone stays while something under it is still here.
                if n.target != nil, dest == nil, children.isEmpty { return nil }
                if n.target == nil, !n.hasAction, children.isEmpty, !n.children.isEmpty { return nil }
                let item = out.newDictionary()
                for k in ["/Title", "/C", "/F"] { if let v = n.object[k] { item[k] = bring(v) } }
                if let dest { item["/Dest"] = dest } else if n.target != nil { item["/Dest"] = children.first?.object["/Dest"] } else if n.hasAction, let a = n.object["/A"] { item["/A"] = bring(a) }
                return Item(object: out.makeIndirect(item), children: children, open: (n.object["/Count"]?.int ?? 0) > 0)
            }
            let items = source.outline.compactMap(copy)
            if let title = bookmarkWrappers[s] {
                let item = out.newDictionary(["/Title": out.newString(title)])
                if let first = added.first(where: { $0.origin?.source == s }) { item["/Dest"] = out.newArray([first.page, out.newName("/Fit")]) }
                top.append(Item(object: out.makeIndirect(item), children: items, open: false))
            } else { top += items }
        }
        guard !top.isEmpty else { return }
        let outline = out.makeIndirect(out.newDictionary(["/Type": out.newName("Outlines")]))
        /// Joins siblings and returns how many of them and theirs show when everything above is open.
        func join(_ items: [Item], _ parent: PDFObject) -> Int {
            var visible = 0
            for (i, item) in items.enumerated() {
                item.object["/Parent"] = parent
                if i > 0 { item.object["/Prev"] = items[i - 1].object }
                if i + 1 < items.count { item.object["/Next"] = items[i + 1].object }
                let below = join(item.children, item.object)
                if below > 0 { item.object["/Count"] = out.newInt(item.open ? below : -below) }
                visible += 1 + (item.open ? below : 0)
            }
            if let a = items.first, let b = items.last { parent["/First"] = a.object; parent["/Last"] = b.object }
            return visible
        }
        outline["/Count"] = out.newInt(join(top, outline))
        root["/Outlines"] = outline
    }

    // MARK: Page labels

    private func writeLabels(_ root: PDFObject) {
        guard sources.contains(where: \.hasLabels), !added.contains(where: \.isSheet) else { return }
        let list = out.newArray()
        var last: AssemblySource.Label?
        for (i, a) in added.enumerated() {
            let label = a.origin.map { sources[$0.source].label(ofPage: $0.page) } ?? AssemblySource.Label(style: nil, prefix: "", number: 1)
            if let l = last, l.style != nil, l.style == label.style, l.prefix == label.prefix, l.number + 1 == label.number { last = label; continue }
            last = label
            let d = out.newDictionary()
            if let s = label.style { d["/S"] = out.newName(s); if label.number != 1 { d["/St"] = out.newInt(label.number) } }
            if !label.prefix.isEmpty { d["/P"] = out.newString(label.prefix) }
            list.append(out.newInt(i)); list.append(d)
        }
        root["/PageLabels"] = out.newDictionary(["/Nums": list])
    }

    // MARK: Accessibility tags

    private func writeTags(_ root: PDFObject, without removed: Set<Int>) {
        guard !added.contains(where: \.isSheet) else { facts.leftOutTags = sources.contains { $0.tagRoot != nil }; return }
        let nums = out.newArray(), top = out.newArray(), roles = out.newDictionary(), classes = out.newDictionary(), spaces = out.newArray()
        var next = 0, ids: [(Data, PDFObject)] = [], usedIDs: Set<Data> = [], drawn: Set<Int> = []
        for (s, source) in sources.enumerated() {
            guard let tree = source.tagRoot else { continue }
            let rootID = tree.objectID
            var renamed: [String: String] = [:]
            if let map = tree["/RoleMap"], map.isDictionary {
                for k in map.keys {
                    guard let v = map[k] else { continue }
                    guard let have = roles[k] else { roles[k] = bring(v); continue }
                    guard have.name != v.name else { continue }
                    var n = 2
                    while roles.has("\(k)_\(n)") { n += 1 }
                    roles["\(k)_\(n)"] = bring(v); renamed[k] = "\(k)_\(n)"
                }
            }
            if let map = tree["/ClassMap"], map.isDictionary { for k in map.keys where !classes.has(k) { if let v = map[k] { classes[k] = bring(v) } } }
            for n in tree["/Namespaces"]?.array ?? [] { spaces.append(bring(n)) }

            // Everything tagged on the pages we took, and the elements above it.
            var wanted: [Int: PDFObject] = [:]
            func climb(_ element: PDFObject?) {
                var node = element
                while let e = node, e.isDictionary, e.objectID != 0, e.objectID != rootID, wanted[e.objectID] == nil { wanted[e.objectID] = e; node = e["/P"] }
            }
            func climbAll(_ key: PDFObject?) { if let k = key?.int, let v = source.parentTree[k] { if let list = v.array { list.forEach(climb) } else { climb(v) } } }
            /// Drawings on a page that carry tags of their own.
            func drawings(_ page: PDFObject) -> [PDFObject] {
                guard let x = page.inherited("/Resources")?["/XObject"], x.isDictionary else { return [] }
                return x.keys.compactMap { x[$0] }.filter { $0.isStream && ($0.has("/StructParents") || $0.has("/StructParent")) }
            }
            let mine = added.filter { $0.origin?.source == s && $0.isFirst }
            for a in mine {
                guard let i = a.origin?.page else { continue }
                let page = source.doc.page(i)
                climbAll(page["/StructParents"])
                for (_, old, _) in a.annotations { climbAll(old["/StructParent"]) }
                for x in drawings(page) { climbAll(x["/StructParents"]); climbAll(x["/StructParent"]) }
            }
            var made: [Int: PDFObject] = [:]
            func pageRef(_ p: PDFObject?) -> PDFObject? { p.flatMap { source.indexOfPage[$0.objectID] }.flatMap { placed[s][$0]?.first?.page } }
            func copy(_ e: PDFObject, under parent: PDFObject, page above: PDFObject?, _ depth: Int) -> PDFObject? {
                guard depth < 300, made[e.objectID] == nil else { return nil }
                let new = out.makeIndirect(out.newDictionary())
                made[e.objectID] = new
                for k in e.keys where !["/K", "/P", "/Pg", "/Ref"].contains(k) { if let v = e[k] { new[k] = bring(v) } }
                if let role = e["/S"]?.name, let r = renamed[role] { new["/S"] = out.newName(r) }
                new["/P"] = parent
                let page = e["/Pg"] ?? above, here = pageRef(page)
                if e["/Pg"] != nil, let here { new["/Pg"] = here }
                let kids = out.newArray()
                for kid in source.kids(e.objectID, of: e) {
                    switch kid {
                    case .element(let id): if let child = wanted[id], let c = copy(child, under: new, page: page, depth + 1) { kids.append(c) }
                    case .content(let n): if here != nil { kids.append(out.newInt(n)) }
                    case .marked(let m):
                        guard let p = m["/Pg"].map({ pageRef($0) }) ?? here, let n = m["/MCID"]?.int else { continue }
                        let d = out.newDictionary(["/Type": out.newName("MCR"), "/Pg": p, "/MCID": out.newInt(n)])
                        if let stream = m["/Stm"], stream.isIndirect { d["/Stm"] = out.copyForeign(stream) }
                        kids.append(d)
                    case .object(let o):
                        guard let p = o["/Pg"].map({ pageRef($0) }) ?? here, let target = o["/Obj"], target.isIndirect else { continue }
                        let t = out.copyForeign(target)
                        if !removed.contains(t.objectID) { kids.append(out.newDictionary(["/Type": out.newName("OBJR"), "/Pg": p, "/Obj": t])) }
                    }
                }
                if kids.count > 0 { new["/K"] = kids }
                if let id = e["/ID"]?.bytes, usedIDs.insert(id).inserted { ids.append((id, new)) }
                return new
            }
            let list = tree["/K"].map { $0.array ?? [$0] } ?? []
            for e in list where wanted[e.objectID] != nil { if let c = copy(e, under: out.newNull(), page: nil, 0) { top.append(c) } }

            /// Gives a page, note or drawing its line in the new lookup table.
            func enter(_ new: PDFObject, _ old: PDFObject, _ key: String) {
                guard let k = old[key]?.int else { return }
                guard let v = source.parentTree[k] else { new[key] = nil; return }
                let entry = v.isArray ? out.newArray((v.array ?? []).map { made[$0.objectID] ?? out.newNull() }) : made[v.objectID] ?? out.newNull()
                nums.append(out.newInt(next)); nums.append(v.isArray ? out.makeIndirect(entry) : entry)
                new[key] = out.newInt(next); next += 1
            }
            for a in mine {
                guard let i = a.origin?.page else { continue }
                let page = source.doc.page(i)
                enter(a.page, page, "/StructParents")
                for (new, old, _) in a.annotations where !removed.contains(new.objectID) { enter(new, old, "/StructParent") }
                for x in drawings(page) where x.isIndirect {
                    let new = out.copyForeign(x)
                    guard drawn.insert(new.objectID).inserted else { continue }
                    enter(new, x, "/StructParents"); enter(new, x, "/StructParent")
                }
            }
            if let info = source.doc.root["/MarkInfo"], root["/MarkInfo"] == nil { root["/MarkInfo"] = bring(info) }
        }
        // Copies of a page and pages from files without tags have nothing to look up.
        for a in added {
            guard let o = a.origin, !a.isFirst || sources[o.source].tagRoot == nil else { continue }
            a.page["/StructParents"] = nil
            for (new, _, _) in a.annotations { new["/StructParent"] = nil }
        }
        guard top.count > 0 else { root["/MarkInfo"] = nil; return }
        let tree = out.makeIndirect(out.newDictionary(["/Type": out.newName("StructTreeRoot"), "/K": top, "/ParentTreeNextKey": out.newInt(next),
                                                       "/ParentTree": out.makeIndirect(out.newDictionary(["/Nums": nums]))]))
        for i in 0..<top.count { top[i]["/P"] = tree }
        if !roles.keys.isEmpty { tree["/RoleMap"] = roles }
        if !classes.keys.isEmpty { tree["/ClassMap"] = classes }
        if spaces.count > 0 { tree["/Namespaces"] = spaces }
        if !ids.isEmpty { tree["/IDTree"] = NameTree.build(ids, in: out) }
        root["/StructTreeRoot"] = tree
    }

    /// Draws notes and filled fields into the pages, so they show when pages are placed on sheets. Links stay links.
    func flatten(_ source: AssemblySource) throws {
        if source.doc.root["/AcroForm"]?["/Fields"]?.array?.isEmpty == false { facts.flattenedForm = true }
        _ = source.isSigned // read now, because flattening removes the form that says so
        facts.missingLetters += try PageFlattener.flatten(source.doc)
    }
}

/// What couldn't come along, gathered over one or more new files.
struct AssemblyFacts {
    var signed = false, unlocked = false, renamedFields = false, droppedXFA = false, leftOutAttachments = false, leftOutTags = false, flattenedForm = false
    var deadLinks = 0
    /// Letters in form fields that no font could show.
    var missingLetters = ""
    mutating func add(_ o: AssemblyFacts) {
        signed = signed || o.signed; unlocked = unlocked || o.unlocked; renamedFields = renamedFields || o.renamedFields; droppedXFA = droppedXFA || o.droppedXFA
        leftOutAttachments = leftOutAttachments || o.leftOutAttachments; leftOutTags = leftOutTags || o.leftOutTags
        flattenedForm = flattenedForm || o.flattenedForm; deadLinks += o.deadLinks; missingLetters += o.missingLetters
    }
    var notes: [String] {
        var n: [String] = []
        if signed { n.append(AssemblySource.signedNote) }
        if unlocked { n.append(EditSupport.unlockedNote) }
        if deadLinks == 1 { n.append("1 link led to a page that isn't in its new file, so it was removed.") }
        if deadLinks > 1 { n.append("\(deadLinks) links led to pages that aren't in their new file, so they were removed.") }
        if renamedFields { n.append("Some form fields had the same name in two files. They were renamed so each keeps its own value.") }
        if droppedXFA { n.append("This form used Adobe's old XFA format. The new file has the standard form fields only.") }
        if leftOutAttachments { n.append("Files attached to the original aren't in the new files.") }
        if flattenedForm { n.append("Form fields became part of the page and can't be filled in any more.") }
        if let letters = EditSupport.missingLetters(missingLetters) { n.append(letters) }
        return n
    }
    /// True, but nothing a person has to check.
    var tips: [String] { leftOutTags ? ["Tags for screen readers don't fit this layout, so the new file has none."] : [] }
}

enum PageFlattener {
    /// Draws visible annotations into the page. Hidden ones are removed first, because the engine would draw them.
    /// Returns letters in form fields that couldn't be drawn.
    @discardableResult static func flatten(_ doc: QPDFDocument) throws -> String {
        for i in 0..<doc.pageCount {
            guard let list = doc.page(i)["/Annots"]?.array else { continue }
            let visible = list.filter { a in a.isDictionary && (a["/F"]?.int ?? 0) & (2 | 32) == 0 && a["/Subtype"]?.name != "/Popup" }
            // A link with a picture of its own would be drawn and stop being a link.
            for a in visible where a["/Subtype"]?.name == "/Link" { a["/AP"] = nil }
            if visible.count != list.count { doc.page(i)["/Annots"] = visible.isEmpty ? nil : doc.newArray(visible) }
        }
        let missing = try EditSupport.drawFields(doc)
        try doc.flattenAnnotations()
        // Fields without a picture have nothing to show and no form to belong to any more.
        for i in 0..<doc.pageCount {
            guard let list = doc.page(i)["/Annots"]?.array else { continue }
            let rest = list.filter { $0["/Subtype"]?.name != "/Widget" }
            if rest.count != list.count { doc.page(i)["/Annots"] = rest.isEmpty ? nil : doc.newArray(rest) }
        }
        return missing
    }
}

extension PDFNumber {
    static func list(_ v: [Double]) -> String { v.map(text).joined(separator: " ") }
}
