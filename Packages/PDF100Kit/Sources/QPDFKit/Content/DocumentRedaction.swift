import Foundation

/// Finds copies of removed text in the parts of a file that no page shows.
public struct RemovedText {
    /// Text as letters and digits only, with the places where words start and end.
    private struct Piece {
        var letters: [Character] = []
        var edges: [Bool] = [true]
        /// Words that say something on their own, such as numbers.
        var telling: [Range<Int>] = []
        /// True for Chinese, Japanese and others that don't put spaces between words.
        var isUnspaced = false
        /// Something a person searched for. It counts as a whole, however short.
        var isExact = false

        init(_ s: String) {
            var last: Character?, word = 0, number = 0
            func endWord(_ p: inout Piece) {
                if p.letters.count - word >= 4, p.letters[word...].contains(where: \.isNumber) { p.telling.append(word..<p.letters.count) }
            }
            func endNumber(_ p: inout Piece) { if p.letters.count - number >= 4, p.letters[number...].allSatisfy(\.isNumber) { p.telling.append(number..<p.letters.count) } }
            for c in RemovedText.plain(s) {
                guard c.isLetter || c.isNumber else {
                    if last != nil { endNumber(&self); endWord(&self) }
                    last = nil
                    continue
                }
                let free = RemovedText.isUnspaced(c)
                if let l = last {
                    let turns = l.isNumber != c.isNumber
                    if turns { endNumber(&self); number = letters.count }
                    edges.append(turns || free || RemovedText.isUnspaced(l))
                } else { word = letters.count; number = word; if !letters.isEmpty { edges.append(true) } }
                if free { isUnspaced = true }
                letters.append(c)
                last = c
            }
            if last != nil { endNumber(&self); endWord(&self) }
            if !letters.isEmpty { edges.append(true) }
        }
        var least: Int { isUnspaced ? 2 : 4 }
    }
    private struct Place { let piece, at: Int }
    private var pieces: [Piece] = []
    /// Where each pair of letters starts a word, so long texts are searched quickly.
    private var starts: [[Character]: [Place]] = [:]

    /// - Parameters:
    ///   - removed: Text that was taken out, one string per piece of a line.
    ///   - exact: Text that was searched for, which counts wherever it stands as whole words.
    public init(_ removed: [String], exact: [String] = []) {
        var seen: Set<[Character]> = []
        for (s, isExact) in removed.flatMap(RemovedText.parts).map({ ($0, $0.contains("@") && !$0.contains(where: \.isWhitespace)) }) + exact.flatMap({ $0.split(whereSeparator: \.isNewline) }).map({ (String($0), true) }) {
            var p = Piece(s)
            p.isExact = isExact
            guard p.letters.count >= (p.isUnspaced || isExact ? 2 : 3), seen.insert(p.letters).inserted else { continue }
            for i in 0..<(p.letters.count - 1) where p.edges[i] { starts[[p.letters[i], p.letters[i + 1]], default: []].append(Place(piece: pieces.count, at: i)) }
            pieces.append(p)
        }
    }
    public var isEmpty: Bool { pieces.isEmpty }

    /// Korean is here too: it has spaces, but attaches endings to names.
    static func isUnspaced(_ c: Character) -> Bool {
        switch c.unicodeScalars.first?.value ?? 0 {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x2E80...0x2FD5, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
        default: false
        }
    }
    private static func plain(_ s: String) -> String { CJKRadicals.key(s).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased() }
    /// A line as a whole, and what matters most in it: what follows a label such as "Name:", addresses, and names.
    private static func parts(_ text: String) -> [String] {
        // Addresses count on their own, because half of one is only the company it belongs to.
        let s = text.split(whereSeparator: \.isWhitespace).filter { !$0.contains("@") }.joined(separator: " ")
        var out = [s]
        let value = s.lastIndex { $0 == ":" || $0 == "：" }.map { String(s[s.index(after: $0)...]) } ?? s
        out.append(value)
        let words = value.split(whereSeparator: \.isWhitespace).map(String.init)
        for address in text.split(whereSeparator: \.isWhitespace) {
            guard let at = address.firstIndex(of: "@") else { continue }
            out.append(String(address))
            // The part in front is often a person's name.
            if address[..<at].count > 4 { out.append(String(address[..<at]) + "@") }
        }
        var name: [String] = []
        for w in words + [""] {
            if w.first(where: \.isLetter)?.isUppercase == true { name.append(w); continue }
            if name.count > 1 { out.append(name.joined(separator: " ")) }
            name = []
        }
        return out
    }

    /// True if `text` quotes what was removed: all or at least half of a piece, or one telling word such as a number. Only whole words count.
    public func isQuoted(in text: String) -> Bool {
        guard !isEmpty else { return false }
        let t = Piece(text)
        guard t.letters.count > 1 else { return false }
        for i in 0..<(t.letters.count - 1) where t.edges[i] {
            for place in starts[[t.letters[i], t.letters[i + 1]]] ?? [] {
                let p = pieces[place.piece]
                var n = 0, same = 0
                while i + n < t.letters.count, place.at + n < p.letters.count, t.letters[i + n] == p.letters[place.at + n] {
                    n += 1
                    if t.edges[i + n], p.edges[place.at + n] { same = n }
                }
                guard same > 0 else { continue }
                if same == p.letters.count { return true }
                if p.isExact { continue }
                if (same >= p.least && same * 2 >= p.letters.count) || p.telling.contains(where: { $0.lowerBound >= place.at && $0.upperBound <= place.at + same }) { return true }
            }
        }
        return false
    }
}

/// Removes what a file says about redacted places outside the page content.
public enum DocumentRedaction {
    public struct Counts: Equatable, Sendable { public var annotations = 0, fields = 0, links = 0, bookmarks = 0, properties = 0, descriptions = 0; public init() {} }

    static func box(_ a: PDFObject) -> ContentRect? { ContentRect(a["/Rect"]?.numbers) }

    // MARK: Reading

    /// Everything an annotation or form field says: its words, author, choices, link target, attached names and the letters it draws.
    /// - Parameter names: Whether a field's own name and tooltip count too.
    public static func texts(of a: PDFObject, names: Bool = false) -> [String] {
        let isField = a["/Subtype"]?.name == "/Widget" || a["/FT"] != nil || (a["/T"] != nil && a["/Subtype"] == nil)
        var out = strings(in: a, without: isField && !names ? ["/T", "/TU", "/TM", "/Opt"] : [])
        for x in ResourceTrimmer.appearances(a) {
            if let c = try? PageContent(document: a.document, form: x) { out += c.lines().map(\.text) }
        }
        return out.filter { !$0.isEmpty }
    }
    /// Links to other objects, styles, dates and numbers that no one reads as text.
    private static let silent: Set<String> = ["/P", "/Parent", "/Popup", "/IRT", "/AP", "/Kids", "/DA", "/DS", "/M", "/CreationDate", "/ModDate", "/LastModified", "/NM", "/Params", "/EF", "/Lang", "/SD", "/Prev"]
    private static let documents: Set<String> = ["/Page", "/Pages", "/Catalog", "/Annot", "/StructElem", "/Font", "/XObject"]
    private static func strings(in root: PDFObject, without: Set<String> = []) -> [String] {
        var out: [String] = [], seen: Set<Int> = [], budget = 20_000
        func walk(_ o: PDFObject, _ key: String, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < 24, !o.isIndirect || seen.insert(o.objectID).inserted else { return }
            if let s = o.string {
                let t = ["/URI", "/F", "/UF"].contains(key) ? s.removingPercentEncoding ?? s : s
                out.append(["/RC", "/RV"].contains(key) ? untagged(t) : t)
            } else if o.isStream {
                guard ["/RC", "/RV", "/V", "/DV", "/JS"].contains(key), let d = o.streamData() else { return }
                let t = decoded(d)
                out.append(["/RC", "/RV"].contains(key) ? untagged(t) : t)
            } else if o.isDictionary {
                if depth > 0, isPart(o) { return }
                for k in o.keys where !silent.contains(k) && !(depth == 0 && without.contains(k)) { if let v = o[k] { walk(v, k, depth + 1) } }
            } else if let list = o.array { for x in list { walk(x, key, depth + 1) } } else if let n = o.name, key == "/V" || key == "/DV" { out.append(String(n.dropFirst())) }
        }
        walk(root, "", 0)
        return out
    }
    /// Pages, annotations and other things with words of their own. Many files leave out the type.
    private static func isPart(_ o: PDFObject) -> Bool {
        if let type = o["/Type"]?.name, documents.contains(type) { return true }
        return o["/MediaBox"] != nil || (o["/Rect"] != nil && o["/Subtype"] != nil)
    }
    static func decoded(_ d: Data) -> String {
        if d.starts(with: [0xFE, 0xFF]) || d.starts(with: [0xFF, 0xFE]) { return String(data: d, encoding: .utf16) ?? "" }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }
    private static func untagged(_ s: String) -> String { s.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression) }

    /// Text that no page shows: values and tooltips of all form fields, descriptions for screen readers, scripts, layer names and the file's metadata.
    public static func hiddenTexts(_ doc: QPDFDocument) -> [String] {
        var out: [String] = []
        for f in fields(doc) { out += texts(of: f, names: true) }
        for n in structure(doc) { for key in described { if let s = n.object[key]?.string { out.append(s) } }; if let a = n.object["/A"] { out += strings(in: a) } }
        for (_, tree) in nameTrees(doc) { for (key, value) in pairs(tree) { out.append(key.string ?? ""); if value.isDictionary { out += strings(in: value) } } }
        for key in doc.root.keys where !ownRules.contains(key) { if let v = doc.root[key] { out += strings(in: v) } }
        for key in ["/OpenAction", "/AA"] { if let v = doc.root[key] { out += strings(in: v) } }
        if let m = doc.root["/Metadata"], let d = m.streamData() { out += metadata(decoded(d)) }
        return out.filter { !$0.isEmpty }
    }
    /// The words in XMP metadata, without the dates and numbers that programs put there themselves.
    static func metadata(_ xml: String) -> [String] {
        func isOurs(_ name: String) -> Bool {
            let n = name.lowercased()
            return !n.hasPrefix("xmpmm:") && !n.hasPrefix("stevt:") && !n.hasPrefix("stref:") && !n.hasPrefix("xmlns") && !n.contains("date") && n != "rdf:about" && !n.hasSuffix("id")
        }
        func clean(_ s: Substring) -> String {
            var t = String(s)
            for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#64;", "@"), ("&amp;", "&")] { t = t.replacingOccurrences(of: a, with: b) }
            return t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out: [String] = [], open: [String] = [], rest = xml[...]
        while let lt = rest.firstIndex(of: "<") {
            if open.allSatisfy(isOurs) { out.append(clean(rest[..<lt])) }
            guard let gt = rest[lt...].firstIndex(of: ">") else { break }
            var tag = rest[rest.index(after: lt)..<gt]
            rest = rest[rest.index(after: gt)...]
            if tag.hasPrefix("/") { _ = open.popLast(); continue }
            if tag.hasPrefix("?") || tag.hasPrefix("!") { continue }
            let closed = tag.hasSuffix("/")
            if closed { tag = tag.dropLast() }
            let name = String(tag.prefix { !$0.isWhitespace })
            var attributes = tag.dropFirst(name.count)
            while let equal = attributes.firstIndex(of: "="), let from = attributes[equal...].firstIndex(where: { $0 == "\"" || $0 == "'" }) {
                let start = attributes.index(after: from)
                guard let to = attributes[start...].firstIndex(of: attributes[from]) else { break }
                if isOurs(attributes[..<equal].trimmingCharacters(in: .whitespacesAndNewlines)), (open + [name]).allSatisfy(isOurs) { out.append(clean(attributes[start..<to])) }
                attributes = attributes[attributes.index(after: to)...]
            }
            if !closed { open.append(name) }
        }
        return out.filter { !$0.isEmpty }
    }

    /// True if other files are stored inside this one, wherever they hang.
    public static func hasAttachments(_ doc: QPDFDocument) -> Bool {
        if doc.root["/Names"]?["/EmbeddedFiles"] != nil || doc.root["/AF"] != nil { return true }
        for i in 0..<doc.pageCount {
            let page = doc.page(i)
            if page["/AF"] != nil { return true }
            for a in page["/Annots"]?.array ?? [] where a["/Subtype"]?.name == "/FileAttachment" || a["/AF"] != nil || a["/FS"]?["/EF"] != nil { return true }
            for x in page.inherited("/Resources")?["/XObject"].map({ g in g.keys.compactMap { g[$0] } }) ?? [] where x["/AF"] != nil { return true }
        }
        return structure(doc).contains { $0.object["/AF"] != nil }
    }

    // MARK: Under the boxes

    /// Annotations, form fields and links under the boxes, with their replies and pop-ups.
    /// - Returns: What was removed, and its words, so other places that repeat them can be found.
    public static func annotations(_ doc: QPDFDocument, page index: Int, boxes: [ContentRect]) -> (counts: Counts, text: [String]) {
        var counts = Counts(), text: [String] = []
        let page = doc.page(index)
        guard let list = page["/Annots"]?.array else { return (counts, text) }
        var gone: Set<Int> = []
        for (i, a) in list.enumerated() {
            guard let r = box(a) else { continue }
            let hit = boxes.contains { b in r.area > 0 ? b.inset(0.5).overlaps(r) : b.contains(ContentPoint(r.midX, r.midY)) || b.overlaps(r.inset(-0.5)) }
            if hit { gone.insert(i) }
        }
        remove(gone, of: list, from: page, doc, &counts, &text)
        return (counts, text)
    }
    private static func remove(_ first: Set<Int>, of list: [PDFObject], from page: PDFObject, _ doc: QPDFDocument, _ counts: inout Counts, _ text: inout [String]) {
        var gone = first, grown = !first.isEmpty
        let ids = list.map(\.objectID)
        while grown {
            grown = false
            for (i, a) in list.enumerated() where !gone.contains(i) {
                for key in ["/IRT", "/Parent"] where key == "/IRT" || a["/Subtype"]?.name == "/Popup" {
                    if let id = a[key]?.objectID, id != 0, let k = ids.firstIndex(of: id), gone.contains(k) { gone.insert(i); grown = true }
                }
            }
        }
        for i in gone.sorted() { text += words(of: list[i]) }
        for i in gone.sorted() {
            let a = list[i]
            switch a["/Subtype"]?.name {
            case "/Widget": counts.fields += 1; clearField(doc, widget: a)
            case "/Link": counts.links += 1
            case "/Popup": break
            default: counts.annotations += 1
            }
        }
        for i in gone { erase(list[i]) }
        if !gone.isEmpty { setAnnotations(doc, page, list.indices.filter { !gone.contains($0) }.map { list[$0] }) }
    }
    /// The words that made up a removed annotation. Its author and its look are left out, because others can share those.
    private static func words(of a: PDFObject) -> [String] {
        let d = a.document.newDictionary()
        for key in ["/Contents", "/RC", "/V", "/DV", "/RV"] { d[key] = key == "/V" && a["/Subtype"]?.name == "/Widget" ? a.inherited(key) : a[key] }
        var out = strings(in: d)
        if let uri = a["/A"]?["/URI"]?.string {
            // Links to other pages of the same website are not copies of this one.
            var rest = Substring(uri.removingPercentEncoding ?? uri)
            if let r = rest.range(of: "://") {
                rest = rest[r.upperBound...]
                if let slash = rest.firstIndex(of: "/"), rest[slash...].count > 3 { rest = rest[rest.index(after: slash)...] }
            } else if let c = rest.firstIndex(of: ":") { rest = rest[rest.index(after: c)...] }
            out.append(String(rest))
        }
        // "Yes" or "2" says nothing.
        return out.filter { $0.filter { $0.isLetter || $0.isNumber }.count > 3 || $0.contains(where: RemovedText.isUnspaced) }
    }
    /// Empties an annotation. The reading order of tagged files, scripts and other pages can still point at it.
    public static func erase(_ a: PDFObject) { for key in a.keys { a[key] = nil } }
    static func setAnnotations(_ doc: QPDFDocument, _ page: PDFObject, _ list: [PDFObject]) {
        guard !list.isEmpty else { page["/Annots"] = nil; return }
        let a = doc.newArray()
        for x in list { a.append(x) }
        page["/Annots"] = a
    }
    /// Takes a field's value away everywhere, and removes this place where it is shown.
    static func clearField(_ doc: QPDFDocument, widget: PDFObject) {
        var hasValue = widget["/V"] != nil
        for key in ["/V", "/DV", "/RV", "/TU", "/MK", "/AP", "/AA"] { widget[key] = nil }
        // The field that owns the name also owns the value.
        var owner = widget, depth = 0
        while owner["/T"] == nil, let up = owner["/Parent"], depth < 32 {
            owner = up; depth += 1
            if owner["/V"] != nil { hasValue = true }
            for key in ["/V", "/DV", "/RV", "/AA"] { owner[key] = nil }
        }
        // Or it comes from a group further up.
        var above = owner["/Parent"]
        while !hasValue, let up = above, depth < 64 {
            if up["/V"] != nil { hasValue = true }
            for key in ["/V", "/DV", "/RV"] { up[key] = nil }
            above = up["/Parent"]; depth += 1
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
    }

    // MARK: Everywhere else

    /// Every other place that quotes the removed text.
    /// - Parameter pages: The redacted pages.
    public static func document(_ doc: QPDFDocument, pages: Set<Int>, removed: RemovedText) -> Counts {
        var counts = Counts(), more: [String] = []
        let all = (0..<doc.pageCount).map(doc.page), ids = Set(pages.map { all[$0].objectID })
        // Pages deleted by simple programs stay in the file, where a link can still hold on to them.
        hidden(doc, except: Set(all.map(\.objectID)))
        for (i, page) in all.enumerated() {
            for key in ["/Thumb", "/PieceInfo", "/Metadata"] { page[key] = nil }
            if pages.contains(i) { page["/B"] = nil; page["/AA"] = nil }
            if let a = page["/AA"], strings(in: a).contains(where: removed.isQuoted) { page["/AA"] = nil }
            guard let found = page["/Annots"]?.array else { continue }
            let list = found.filter { !$0.keys.isEmpty }
            if list.count != found.count { setAnnotations(doc, page, list) }
            guard !removed.isEmpty else { continue }
            remove(Set(list.indices.filter { texts(of: list[$0]).contains(where: removed.isQuoted) }), of: list, from: page, doc, &counts, &more)
        }
        // This holds a second copy of every value of the form.
        if let form = doc.root["/AcroForm"] {
            form["/XFA"] = nil
            if let order = form["/CO"]?.array, order.contains(where: \.keys.isEmpty) { form["/CO"] = doc.newArray(order.filter { !$0.keys.isEmpty }) }
        }
        // These belong to signatures, which name people and don't survive a change anyway.
        for key in ["/Perms", "/DSS"] { doc.root[key] = nil }
        // Metadata can hold earlier titles, subjects and even whole edit histories.
        doc.root["/Metadata"] = nil
        doc.root["/PieceInfo"] = nil
        if let info = doc.trailer["/Info"] {
            for key in info.keys { if let v = info[key]?.string, removed.isQuoted(in: v) { info[key] = nil; counts.properties += 1 } }
        }
        if !removed.isEmpty {
            counts.bookmarks = outlines(doc, removed)
            counts.fields += values(doc, removed)
            counts.descriptions += labels(doc, removed)
            counts.properties += scripts(doc, removed)
            for key in doc.root.keys where !ownRules.contains(key) { if let v = doc.root[key] { counts.properties += scrub(v, removed) } }
        }
        counts.descriptions += descriptions(doc, pages: ids, removed)
        return counts
    }
    /// Parts of the catalog that are cleaned one by one, or that hold nothing to read.
    private static let ownRules: Set<String> = ["/Pages", "/StructTreeRoot", "/AcroForm", "/Outlines", "/Names", "/Dests", "/OpenAction", "/AA", "/Metadata", "/PieceInfo", "/Perms", "/DSS", "/OutputIntents", "/Extensions", "/AF", "/Version", "/Lang"]

    private static func hidden(_ doc: QPDFDocument, except pages: Set<Int>) {
        doc.root["/Names"]?["/Templates"] = nil
        // Follows what will be written, rather than counting up to the file's own number of objects, which can be wrong.
        var stack = [doc.root], seen: Set<Int> = []
        while let o = stack.popLast() {
            if o.isIndirect, !seen.insert(o.objectID).inserted { continue }
            if let list = o.array { stack += list.filter { $0.isDictionary || $0.isStream || $0.array != nil }; continue }
            guard o.isDictionary || o.isStream else { continue }
            let type = o["/Type"]?.name, drawing = o["/Contents"]
            let isPage = type == "/Page" || (type == nil && o["/Subtype"] == nil && (drawing?.isStream == true || drawing?.array != nil))
            if o.isDictionary, isPage, !pages.contains(o.objectID) { for key in o.keys where key != "/Type" { o[key] = nil }; continue }
            for key in o.keys { if let v = o[key], v.isDictionary || v.isStream || v.array != nil { stack.append(v) } }
        }
    }

    private static func outlines(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        guard let first = doc.root["/Outlines"]?["/First"] else { return 0 }
        var stack = [first], seen: Set<Int> = [], n = 0
        while let item = stack.popLast(), seen.count < 100_000 {
            guard item.isDictionary, seen.insert(item.objectID).inserted else { continue }
            if let t = item["/Title"]?.string, removed.isQuoted(in: t) { item["/Title"] = doc.newString("Redacted"); n += 1 }
            for key in ["/A", "/Dest"] { if let v = item[key], strings(in: v).contains(where: removed.isQuoted) { item[key] = nil } }
            if let x = item["/Next"] { stack.append(x) }
            if let x = item["/First"] { stack.append(x) }
        }
        return n
    }

    private static func fields(_ doc: QPDFDocument) -> [PDFObject] {
        var stack = doc.root["/AcroForm"]?["/Fields"]?.array ?? [], seen: Set<Int> = [], out: [PDFObject] = []
        while let f = stack.popLast(), out.count < 100_000 {
            guard f.isDictionary, !f.isIndirect || seen.insert(f.objectID).inserted else { continue }
            out.append(f)
            stack += f["/Kids"]?.array ?? []
        }
        return out
    }
    /// Values of fields that have no visible place.
    private static func values(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        var n = 0
        for f in fields(doc) where texts(of: f).contains(where: removed.isQuoted) {
            for key in ["/V", "/DV", "/RV", "/AP", "/MK", "/AA", "/A"] { f[key] = nil }
            for k in f["/Kids"]?.array ?? [] { k["/AP"] = nil }
            n += 1
        }
        return n
    }
    /// Names, tooltips and choices of fields. Those go without the field, because a form often repeats a label that was under a box.
    private static func labels(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        var n = 0
        for f in fields(doc) {
            for key in ["/TU", "/TM"] { if let s = f[key]?.string, removed.isQuoted(in: s) { f[key] = nil; n += 1 } }
            if let s = f["/T"]?.string, removed.isQuoted(in: s) { n += 1; f["/T"] = doc.newString("Field \(n)-\(f.objectID)") }
            if let list = f["/Opt"]?.array {
                let kept = list.filter { !strings(in: $0).contains(where: removed.isQuoted) }
                if kept.count != list.count { f["/Opt"] = doc.newArray(kept); f["/I"] = nil; f["/TI"] = nil; f["/AP"] = nil; n += 1 }
            }
        }
        return n
    }

    /// Lists of names, such as places to jump to and scripts. Attached files are not touched here, but people are told about them.
    private static func nameTrees(_ doc: QPDFDocument) -> [(String, PDFObject)] {
        guard let names = doc.root["/Names"] else { return [] }
        return names.keys.filter { $0 != "/EmbeddedFiles" }.compactMap { k in names[k].map { (k, $0) } }
    }
    private static func pairs(_ tree: PDFObject) -> [(PDFObject, PDFObject)] {
        var stack = [tree], seen: Set<Int> = [], out: [(PDFObject, PDFObject)] = []
        while let node = stack.popLast(), seen.count < 100_000 {
            guard node.isDictionary, !node.isIndirect || seen.insert(node.objectID).inserted else { continue }
            if let list = node["/Names"], list.isArray { for i in stride(from: 0, to: list.count - 1, by: 2) { out.append((list[i], list[i + 1])) } }
            stack += (node["/Kids"]?.array ?? []).reversed()
        }
        return out
    }
    private static func scripts(_ doc: QPDFDocument, _ removed: RemovedText) -> Int {
        var n = 0
        func isQuoted(_ v: PDFObject) -> Bool { strings(in: v).contains(where: removed.isQuoted) }
        for (key, tree) in nameTrees(doc) {
            let all = pairs(tree), kept = all.filter { !isQuoted($0.0) && !isQuoted($0.1) }
            guard kept.count != all.count else { continue }
            n += all.count - kept.count
            // The names in between would repeat the text too, so the list is built anew.
            doc.root["/Names"]?[key] = doc.newDictionary(["/Names": doc.newArray(kept.flatMap { [$0.0, $0.1] })])
        }
        if let old = doc.root["/Dests"] { for key in old.keys where removed.isQuoted(in: String(key.dropFirst())) { old[key] = nil; n += 1 } }
        for key in ["/OpenAction", "/AA"] { if let v = doc.root[key], isQuoted(v) { doc.root[key] = nil; n += 1 } }
        return n
    }
    /// Replaces words in small parts such as layer names and page labels, which have to keep their shape.
    private static func scrub(_ root: PDFObject, _ removed: RemovedText) -> Int {
        var seen: Set<Int> = [], budget = 200_000, n = 0
        func walk(_ o: PDFObject, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < 24, !o.isIndirect || seen.insert(o.objectID).inserted else { return }
            if let list = o.array {
                for (i, v) in list.enumerated() { if let s = v.string { if removed.isQuoted(in: s) { o.set(o.document.newString("Redacted"), at: i); n += 1 } } else { walk(v, depth + 1) } }
            } else if o.isDictionary {
                if isPart(o) { return }
                for key in o.keys {
                    guard let v = o[key] else { continue }
                    if let s = v.string { if removed.isQuoted(in: s) { o[key] = o.document.newString("Redacted"); n += 1 } } else { walk(v, depth + 1) }
                }
            }
        }
        walk(root, 0)
        return n
    }

    // MARK: Tagged files

    private static let described = ["/ActualText", "/Alt", "/E", "/T"]
    private struct Node { let object: PDFObject; let parent: Int; let page: Int }
    /// Every part of the reading order, parents first, each with the page it says it is on, or 0.
    private static func structure(_ doc: QPDFDocument) -> [Node] {
        guard let tree = doc.root["/StructTreeRoot"] else { return [] }
        var stack: [(object: PDFObject, parent: Int, page: Int)] = [(tree, -1, 0)], seen: Set<Int> = [], out: [Node] = []
        while let next = stack.popLast(), out.count < 2_000_000 {
            let e = next.object
            if let list = e.array { for x in list where x.isDictionary || x.isArray { stack.append((x, next.parent, next.page)) }; continue }
            guard e.isDictionary, !e.isIndirect || seen.insert(e.objectID).inserted else { continue }
            let page = e["/Pg"]?.objectID ?? next.page
            out.append(Node(object: e, parent: next.parent, page: page))
            // Taken last to first, so parts that only these lists still know come after the tree itself.
            for key in ["/IDTree", "/ParentTree", "/Names", "/Nums", "/Kids"] { if let k = e[key] { stack.append((k, -1, 0)) } }
            if let k = e["/K"] { stack.append((k, out.count - 1, page)) }
        }
        return out
    }
    /// Reading aids for tagged files: text stored next to the page that says what a picture or passage shows.
    private static func descriptions(_ doc: QPDFDocument, pages: Set<Int>, _ removed: RemovedText) -> Int {
        let nodes = structure(doc)
        var n = 0, isTouched = nodes.map { pages.contains($0.page) }, isKnown = nodes.map { $0.page != 0 }
        // A part can leave out its page and only name it further down, or lie on several.
        for i in nodes.indices.reversed() where nodes[i].parent >= 0 {
            if isTouched[i] { isTouched[nodes[i].parent] = true }
            if isKnown[i] { isKnown[nodes[i].parent] = true }
        }
        for (i, node) in nodes.enumerated() {
            let e = node.object, goes = isTouched[i] || (!pages.isEmpty && !isKnown[i])
            for key in described { if let v = e[key]?.string, goes || removed.isQuoted(in: v) { e[key] = nil; n += 1 } }
            if let a = e["/A"] {
                if strings(in: a).contains(where: removed.isQuoted) { e["/A"] = nil; n += 1 } else if goes { for x in a.array ?? [a] where x["/Summary"] != nil { x["/Summary"] = nil; n += 1 } }
            }
            // These point at the drawing or picture as it was before.
            if goes { for key in ["/Obj", "/Stm", "/StmOwn"] where e[key]?.isStream == true { e[key] = nil } }
        }
        return n
    }

    /// Leaves each page only what it shows, so nothing holds on to a picture or drawing that was changed. Call this last, before writing.
    public static func separatePages(_ doc: QPDFDocument) throws { try ResourceTrimmer(doc).run() }
}
