import Foundation
import QPDFKit

/// Reads the drawing commands of a page one by one.
struct PageOperators {
    struct Command {
        /// For example "Tj". An inline picture is one command called "BI".
        var name: String
        /// Where each value before the command is. Arrays and dictionaries are one value.
        var values: [Range<Int>]
        /// The whole command with its values.
        var range: Range<Int>
    }
    let bytes: [UInt8]
    init(_ data: Data) { bytes = [UInt8](data) }

    /// A word, number or name. Names come as the resources list them, so "/Im#201" is "/Im 1".
    func text(_ r: Range<Int>) -> String { PDFName.unescaped(bytes[r]) }
    func number(_ r: Range<Int>) -> Double? { Double(text(r)) ?? (text(r).hasPrefix("+") ? Double(text(r).dropFirst()) : nil) }
    func numbers(_ c: Command) -> [Double]? {
        let n = c.values.compactMap(number)
        return n.count == c.values.count ? n : nil
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0 }
    private static func isDelimiter(_ c: UInt8) -> Bool { switch c { case 40, 41, 60, 62, 91, 93, 123, 125, 47, 37: true; default: false } }

    private func skipSpace(_ start: Int) -> Int {
        var i = start
        while i < bytes.count {
            if Self.isSpace(bytes[i]) { i += 1 } else if bytes[i] == 37 { while i < bytes.count, bytes[i] != 10, bytes[i] != 13 { i += 1 } } else { break }
        }
        return i
    }
    /// The end of the value or word that starts at `start`.
    private func end(_ start: Int, _ depth: Int = 0) -> Int {
        let n = bytes.count
        var i = start
        switch bytes[i] {
        case 40: // (string)
            var level = 0
            while i < n {
                if bytes[i] == 92 { i += 2; continue }
                if bytes[i] == 40 { level += 1 } else if bytes[i] == 41 { level -= 1; if level == 0 { return i + 1 } }
                i += 1
            }
            return n
        case 60 where i + 1 < n && bytes[i + 1] == 60, 91: // << >> and [ ]
            let isArray = bytes[i] == 91
            i += isArray ? 1 : 2
            while true {
                i = skipSpace(i)
                guard i < n else { return n }
                if isArray, bytes[i] == 93 { return i + 1 }
                if !isArray, bytes[i] == 62 { return min(n, i + 2) }
                i = depth > 40 ? i + 1 : end(i, depth + 1)
            }
        case 60: // <hex>
            while i < n, bytes[i] != 62 { i += 1 }
            return min(n, i + 1)
        case 47: // /Name
            i += 1
            while i < n, !Self.isSpace(bytes[i]), !Self.isDelimiter(bytes[i]) { i += 1 }
            return i
        case 41, 62, 93, 123, 125: return i + 1
        default:
            while i < n, !Self.isSpace(bytes[i]), !Self.isDelimiter(bytes[i]) { i += 1 }
            return max(i, start + 1)
        }
    }

    func each(_ body: (Command) throws -> Void) rethrows {
        var i = 0, values: [Range<Int>] = [], first: Int?
        while true {
            i = skipSpace(i)
            guard i < bytes.count else { return }
            let stop = end(i), c = bytes[i]
            let isLetter = (65...90).contains(c) || (97...122).contains(c) || c == 39 || c == 34
            if isLetter {
                let word = text(i..<stop)
                if word == "true" || word == "false" || word == "null" { first = first ?? i; values.append(i..<stop); i = stop; continue }
                var close = stop
                if word == "BI" { close = pictureEnd(stop) }
                try body(Command(name: word, values: values, range: (first ?? i)..<close))
                values.removeAll(keepingCapacity: true); first = nil
                i = close
            } else { first = first ?? i; values.append(i..<stop); i = stop }
        }
    }

    /// The end of an inline picture: "EI" on its own, followed by something that reads like commands.
    private func pictureEnd(_ start: Int) -> Int {
        let n = bytes.count
        var i = start
        while i < n { // keys and values up to ID
            i = skipSpace(i)
            guard i < n else { return n }
            let stop = end(i)
            if stop - i == 2, bytes[i] == 73, bytes[i + 1] == 68 { i = stop + 1; break }
            i = stop
        }
        while i + 1 < n {
            if bytes[i] == 69, bytes[i + 1] == 73, i == 0 || Self.isSpace(bytes[i - 1]), i + 2 >= n || Self.isSpace(bytes[i + 2]) {
                let next = bytes[min(n, i + 2)..<min(n, i + 22)]
                if next.allSatisfy({ (32...126).contains($0) || Self.isSpace($0) && $0 != 0 }) { return i + 2 }
            }
            i += 1
        }
        return n
    }

    /// How many states are left open at the end, and how many are closed that were never opened.
    var balance: (open: Int, extra: Int) {
        var depth = 0, extra = 0
        each { c in if c.name == "q" { depth += 1 } else if c.name == "Q" { if depth > 0 { depth -= 1 } else { extra += 1 } } }
        return (depth, extra)
    }
}

extension QPDFDocument {
    /// Wraps a page's drawing so it can be moved and cut, whatever state the old commands leave behind.
    /// `clip` is [left, bottom, right, top] in the old page space.
    func wrapContent(ofPage index: Int, matrix m: PDFMatrix, clip: [Double]?) {
        let page = page(index)
        let old = page["/Contents"].map { $0.array ?? [$0] } ?? []
        guard !old.isEmpty else { return }
        let b = PageOperators(page.pageContent ?? Data()).balance
        var start = "q\n"
        if m != .identity { start += m.operatorText + "\n" }
        if let c = clip { start += "\(PDFNumber.list([c[0], c[1], c[2] - c[0], c[3] - c[1]])) re W n\n" }
        start += String(repeating: "q\n", count: 1 + b.extra)
        let stop = "\n" + String(repeating: "Q\n", count: 2 + b.open)
        page["/Contents"] = newArray([newStream(Data(start.utf8))] + old + [newStream(Data(stop.utf8))])
        if m != .identity { movePatterns(page, m) }
    }
    /// Patterns sit in the page's own space, which `cm` doesn't change, so they have to move by themselves.
    private func movePatterns(_ page: PDFObject, _ m: PDFMatrix) {
        guard let resources = page.inherited("/Resources"), let patterns = resources["/Pattern"], !patterns.keys.isEmpty else { return }
        let moved = newDictionary()
        for k in patterns.keys {
            guard let p = patterns[k] else { continue }
            let old = p["/Matrix"]?.numbers.flatMap { $0.count == 6 ? PDFMatrix($0[0], $0[1], $0[2], $0[3], $0[4], $0[5]) : nil } ?? .identity
            let n = old.then(m), copy: PDFObject
            if p.isStream {
                guard let data = p.streamData(.raw) else { moved[k] = p; continue }
                copy = newStream(data)
                for key in p.keys where key != "/Length" { copy[key] = p[key] }
            } else {
                copy = newDictionary()
                for key in p.keys { copy[key] = p[key] }
            }
            copy["/Matrix"] = newArray([n.a, n.b, n.c, n.d, n.e, n.f].map { newReal($0, places: 6) })
            moved[k] = p.isStream ? copy : makeIndirect(copy)
        }
        let copy = newDictionary()
        for k in resources.keys { copy[k] = resources[k] }
        copy["/Pattern"] = moved
        page["/Resources"] = copy
    }
    /// Sets the whole page to one box and forgets the others. Crop boxes can be inherited, so one is always written.
    func setPageBox(_ page: PDFObject, _ box: [Double]) {
        page["/MediaBox"] = newArray(numbers: box); page["/CropBox"] = newArray(numbers: box)
        for k in ["/TrimBox", "/BleedBox", "/ArtBox", "/UserUnit"] { page[k] = nil }
    }
}

/// Takes the words or the pictures out of a page's drawing.
final class PageStripper {
    enum Keep {
        /// Only text, drawn invisibly, for searching over a picture of the page.
        case text
        /// Everything but text.
        case pictures
    }
    private let doc: QPDFDocument, keep: Keep
    private var forms: [Int: PDFObject] = [:]
    init(_ doc: QPDFDocument, keep: Keep) { self.doc = doc; self.keep = keep }

    private static let textCommands: Set<String> = ["q", "Q", "cm", "BT", "ET", "Tf", "Td", "TD", "Tm", "T*", "Tj", "TJ", "'", "\"", "Tc", "Tw", "Tz", "TL", "Ts", "BMC", "BDC", "EMC", "MP", "DP"]
    private static let showCommands: Set<String> = ["Tj", "TJ", "'", "\""]

    /// New content and resources for a page.
    func strip(_ page: PDFObject) -> (content: Data, resources: PDFObject) {
        run(page.pageContent ?? Data(), page.inherited("/Resources"), 0)
    }
    private func run(_ data: Data, _ resources: PDFObject?, _ depth: Int) -> (content: Data, resources: PDFObject) {
        let ops = PageOperators(data)
        var out = Data(), open = 0, used: [String: PDFObject] = [:]
        if keep == .text { out.append(Data("3 Tr\n".utf8)) }
        func copy(_ c: PageOperators.Command) { out.append(contentsOf: ops.bytes[c.range]); out.append(10) }
        ops.each { c in
            if c.name == "q" { open += 1; copy(c); return }
            if c.name == "Q" { if open > 0 { open -= 1; copy(c) }; return }
            if c.name == "Do", let r = c.values.last {
                let name = ops.text(r)
                guard let x = resources?["/XObject"]?[name], x.isStream else { return }
                if x["/Subtype"]?.name == "/Form" { if depth < 20, let f = form(x, resources, depth) { used[name] = f; copy(c) } } else if keep == .pictures { used[name] = x; copy(c) }
                return
            }
            if keep == .text ? Self.textCommands.contains(c.name) : !Self.showCommands.contains(c.name) { copy(c) }
        }
        out.append(Data(String(repeating: "Q\n", count: open).utf8))
        let kept = doc.newDictionary()
        for k in resources?.keys ?? [] where k != "/XObject" && (keep == .pictures || ["/Font", "/Properties", "/ProcSet"].contains(k)) { kept[k] = resources?[k] }
        if !used.isEmpty {
            let x = doc.newDictionary()
            for (k, v) in used { x[k] = v }
            kept["/XObject"] = x
        }
        return (out, kept)
    }
    private func form(_ x: PDFObject, _ outer: PDFObject?, _ depth: Int) -> PDFObject? {
        if x.objectID != 0, let f = forms[x.objectID] { return f }
        guard let data = x.streamData(.full) else { return nil }
        let inner = run(data, x["/Resources"] ?? outer, depth + 1)
        let new = doc.newStream(inner.content)
        for k in x.keys where !["/Length", "/Filter", "/DecodeParms", "/Resources"].contains(k) && (keep == .pictures || k != "/Group") { new[k] = x[k] }
        new["/Resources"] = inner.resources
        if x.objectID != 0 { forms[x.objectID] = new }
        return new
    }
}
