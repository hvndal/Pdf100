import Foundation

/// The names of pictures, drawings and settings that a content stream really uses.
struct UsedResources {
    /// The kinds that can hold words or pictures. Fonts and colors can be shared without giving anything away.
    static let categories = ["/XObject", "/Properties", "/Pattern", "/ExtGState"]
    private var names: [String: Set<String>] = [:]
    /// Streams that can't be read in full. There, a name counts as used if it appears anywhere.
    private var unclear: [String] = []

    init(_ content: Data) { add(content) }
    mutating func add(_ content: Data) {
        let bytes = [UInt8](content), (ops, damaged) = ContentLexer.operators(in: bytes)
        if damaged { unclear.append(String(decoding: bytes, as: UTF8.self)) }
        add(ops)
    }
    mutating func add(_ ops: [ContentOperator]) {
        for op in ops {
            switch op.name {
            case "Do": note(op.operands.last, "/XObject")
            case "gs": note(op.operands.first, "/ExtGState")
            case "scn", "SCN": note(op.operands.last, "/Pattern")
            case "BDC", "DP": if op.operands.count > 1 { note(op.operands[1], "/Properties") }
            case "Tf": if op.operands.count > 1 { note(op.operands[op.operands.count - 2], "/Font") }
            default: break
            }
        }
    }
    private mutating func note(_ v: ContentValue?, _ category: String) { if let n = v?.name { names[category, default: []].insert(n) } }
    func has(_ name: String, in category: String) -> Bool { names[category]?.contains(name) == true || unclear.contains { $0.contains(name) } }
}

/// Gives every page and drawing resources of its own that name only what it uses.
///
/// Pages often share one list of pictures. After a picture was changed or taken out on one page, the list of another page would still hold the original.
final class ResourceTrimmer {
    private let document: QPDFDocument
    private var done: Set<Int> = [], depth = 0
    init(_ document: QPDFDocument) { self.document = document }

    func run() throws {
        let pages = (0..<document.pageCount).map(document.page)
        for page in pages {
            let old = page.inherited("/Resources"), looks = (page["/Annots"]?.array ?? []).flatMap(ResourceTrimmer.appearances)
            // The looks of notes and fields can borrow from their page.
            page["/Resources"] = trimmed(old, page.pageContent ?? Data(), borrowers: looks.filter { $0["/Resources"] == nil })
            for x in looks { trim(x) }
        }
        for page in pages {
            var node = page["/Parent"], depth = 0
            while let n = node, depth < 64 { n["/Resources"] = nil; node = n["/Parent"]; depth += 1 }
        }
        if let form = document.root["/AcroForm"] {
            var stack = form["/Fields"]?.array ?? [], seen: Set<Int> = []
            while let f = stack.popLast(), seen.count < 100_000 {
                guard f.isDictionary, !f.isIndirect || seen.insert(f.objectID).inserted else { continue }
                for x in ResourceTrimmer.appearances(f) { trim(x) }
                stack += f["/Kids"]?.array ?? []
            }
            if let shared = form["/DR"], shared.isDictionary {
                // Fields only need fonts and colors from here.
                let own = document.newDictionary()
                for key in shared.keys where !UsedResources.categories.contains(key) { own[key] = shared[key] }
                form["/DR"] = own
            }
        }
        try document.check()
    }

    /// All drawings an annotation can show.
    static func appearances(_ a: PDFObject) -> [PDFObject] {
        ["/N", "/R", "/D"].compactMap { a["/AP"]?[$0] }.flatMap { x in x.isStream ? [x] : x.keys.compactMap { x[$0] }.filter(\.isStream) }
    }
    private static func isForm(_ x: PDFObject) -> Bool { x.isStream && (x["/Subtype"]?.name == "/Form" || x["/BBox"] != nil) }

    /// Tidies a drawing, once. It stays the same object, because every place that shows it needs the same things.
    private func trim(_ x: PDFObject) {
        guard !x.isIndirect || done.insert(x.objectID).inserted else { return }
        // Programs keep their own full copy of a drawing here.
        x["/PieceInfo"] = nil; x["/Metadata"] = nil
        depth += 1
        defer { depth -= 1 }
        // No reader follows drawings this deep, so nothing visible is lost.
        guard depth < 48 else { x["/Resources"] = nil; return }
        if let old = x["/Resources"] { x["/Resources"] = trimmed(old, x.streamData() ?? Data(), borrowers: []) }
    }

    private func trimmed(_ old: PDFObject?, _ content: Data, borrowers: [PDFObject]) -> PDFObject {
        let own = document.newDictionary()
        guard let old, old.isDictionary else { return own }
        var used = UsedResources(content)
        for x in borrowers { used.add(x.streamData() ?? Data()) }
        // Old drawings and drawn letters without a list of their own take names from whoever uses them, and may name each other.
        var asked: Set<String> = [], grown = true
        while grown {
            grown = false
            for (category, group) in [("/XObject", old["/XObject"]), ("/Font", old["/Font"])] {
                for name in group?.keys ?? [] where used.has(name, in: category) && !asked.contains(category + name) {
                    asked.insert(category + name); grown = true
                    guard let x = group?[name], x["/Resources"] == nil else { continue }
                    if ResourceTrimmer.isForm(x) { used.add(x.streamData() ?? Data()) }
                    for glyph in letters(x) { used.add(glyph.streamData() ?? Data()) }
                }
            }
        }
        for key in old.keys { own[key] = old[key] }
        for category in UsedResources.categories {
            guard let group = old[category], group.isDictionary else { continue }
            let kept = document.newDictionary()
            for name in group.keys where used.has(name, in: category) { kept[name] = group[name] }
            own[category] = kept
            for name in kept.keys {
                guard let x = kept[name] else { continue }
                switch category {
                case "/ExtGState": if let mask = x["/SMask"]?["/G"], mask.isStream { trim(mask) }
                case "/Properties": break
                default: if x.isStream { trim(x) }; if let mask = x["/ExtGState"]?["/SMask"]?["/G"], mask.isStream { trim(mask) }
                }
            }
        }
        // Letters that are drawings can be whole words cut from a scan.
        if let fonts = old["/Font"], fonts.isDictionary {
            let kept = document.newDictionary()
            for name in fonts.keys {
                guard let f = fonts[name] else { continue }
                let drawn = f["/Subtype"]?.name == "/Type3"
                if !drawn || used.has(name, in: "/Font") { kept[name] = f }
                if drawn, let list = f["/Resources"], !f.isIndirect || done.insert(f.objectID).inserted {
                    f["/Resources"] = trimmed(list, letters(f).reduce(into: Data()) { $0 += ($1.streamData() ?? Data()) + Data("\n".utf8) }, borrowers: [])
                }
            }
            own["/Font"] = kept
        }
        return own
    }
    private func letters(_ font: PDFObject) -> [PDFObject] {
        guard font["/Subtype"]?.name == "/Type3", let list = font["/CharProcs"] else { return [] }
        return list.keys.compactMap { list[$0] }.filter(\.isStream)
    }
}
