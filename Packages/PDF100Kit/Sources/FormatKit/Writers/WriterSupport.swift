import Foundation

/// Text safe for any XML file, with characters XML forbids removed.
func xml(_ s: String) -> String {
    let e = HTML.escape(s)
    guard e.unicodeScalars.contains(where: { $0.value == 0xFFFE || $0.value == 0xFFFF }) else { return e }
    return String(String.UnicodeScalarView(e.unicodeScalars.filter { $0.value != 0xFFFE && $0.value != 0xFFFF }))
}

extension RichDocument.Run {
    /// "RRGGBB", or nil when there is none or it isn't valid.
    var hexColor: String? {
        guard let color, let c = RGBA(hex: color) else { return nil }
        return String(c.hex.dropFirst()).uppercased()
    }
    var isMono: Bool { font.map { HTML.font($0).hasSuffix("monospace") } ?? false }
    /// A web address that can be written to a file, or nil.
    var target: String? {
        guard let link, let l = HTML.link(link), !l.hasPrefix("#") else { return nil }
        return l.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "!#$%&'()*+,-./0123456789:;=?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]_abcdefghijklmnopqrstuvwxyz~"))
    }
    func hasSameStyle(as o: Self) -> Bool { var a = self; a.text = o.text; return a == o }
}

extension Array where Element == RichDocument.Run {
    /// Joins neighbours that look the same and drops empty ones.
    var merged: [RichDocument.Run] {
        var out: [RichDocument.Run] = []
        for r in self where !r.text.isEmpty {
            if let last = out.last, last.hasSameStyle(as: r) { out[out.count - 1].text += r.text } else { out.append(r) }
        }
        return out
    }
    var plainText: String { map(\.text).joined() }
}

// MARK: Right to left

extension RichDocument {
    /// Whether text reads from right to left: it opens with such a word, or has more of them than of others.
    static func isRightToLeft(_ text: String) -> Bool {
        guard LayoutBidi.isRTL(text) else { return false }
        var right = 0, left = 0, opens: Bool?
        for word in text.split(whereSeparator: \.isWhitespace) {
            let w = String(word), rtl = LayoutBidi.isRTL(w)
            guard rtl || LayoutBidi.isLTR(w) else { continue }
            if opens == nil { opens = rtl }
            if rtl { right += 1 } else { left += 1 }
        }
        // "Name: John Smith" in Hebrew has more Latin words than Hebrew ones.
        return opens == true ? 4 * right >= left : right > left
    }
    static func isRightToLeft(_ runs: [Run]) -> Bool { isRightToLeft(runs.plainText) }
    /// Whether the first column of a table belongs on the right.
    static func isRightToLeft(_ rows: [[[Run]]]) -> Bool {
        var right = 0, left = 0
        for row in rows { for cell in row { let t = cell.plainText; if isRightToLeft(t) { right += 1 } else if LayoutBidi.isLTR(t) { left += 1 } } }
        return right > left
    }
    /// Whether most of the document reads from right to left.
    var isRightToLeft: Bool {
        var right = 0, left = 0
        for b in blocks {
            switch b {
            case .heading(_, let r), .paragraph(let r, _), .listItem(let r, _, _): if Self.isRightToLeft(r) { right += 1 } else if LayoutBidi.isLTR(r.plainText) { left += 1 }
            case .table(let rows, _): if Self.isRightToLeft(rows) { right += 1 } else { left += 1 }
            case .image, .pageBreak: break
            }
        }
        return right > left
    }
    /// Cuts text where its direction changes. `base` is the direction of the paragraph, which marks and numbers follow.
    static func directions(_ text: String, base: Bool) -> [(text: String, rightToLeft: Bool)] {
        guard base || LayoutBidi.isRTL(text) else { return [(text, false)] }
        var out: [(text: String, rightToLeft: Bool)] = [], open = "", last = base
        func add(_ s: String, _ rtl: Bool) {
            guard !s.isEmpty else { return }
            if let l = out.last, l.rightToLeft == rtl { out[out.count - 1].text += s } else { out.append((s, rtl)) }
        }
        for c in text {
            let s = String(c)
            // A number after a Latin word reads on with it: "Windows 11".
            let rtl = LayoutBidi.isRTL(s), strong = rtl || LayoutBidi.isLTR(s) || c.isNumber && !last
            guard strong else { open.append(c); continue }
            add(open, last == rtl ? rtl : base); open = ""
            add(s, rtl); last = rtl
        }
        add(open, base)
        return out
    }
}

extension RichDocument {
    struct ListEntry { var runs: [Run]; var ordered: Bool; var level: Int }
    enum Part { case block(Block), list([ListEntry]) }
    /// Blocks with neighbouring list items gathered into lists.
    var parts: [Part] { RichDocument.parts(blocks[...]) }
    static func parts(_ blocks: ArraySlice<Block>) -> [Part] {
        var out: [Part] = []
        for b in blocks {
            guard case .listItem(let runs, let ordered, let level) = b else { out.append(.block(b)); continue }
            let item = ListEntry(runs: runs, ordered: ordered, level: Swift.min(Swift.max(level, 0), 8))
            if case .list(let items)? = out.last { out[out.count - 1] = .list(items + [item]) } else { out.append(.list([item])) }
        }
        return out
    }
    /// The size most of the text uses.
    var bodySize: Double {
        var counts: [Double: Int] = [:]
        for case .paragraph(let runs, _) in blocks { for r in runs { if let s = r.size { counts[(s * 2).rounded() / 2, default: 0] += r.text.count } } }
        return counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? 11
    }
    /// Names the title falls back to when there is none.
    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        for case .heading(_, let runs) in blocks { let h = runs.plainText.trimmingCharacters(in: .whitespacesAndNewlines); if !h.isEmpty { return h } }
        return "Document"
    }
    static func columns(_ rows: [[[Run]]]) -> Int { rows.map(\.count).max() ?? 0 }
    /// Share of the width each column needs, from the text in it.
    static func columnShares(_ rows: [[[Run]]]) -> [Double] {
        let n = columns(rows)
        guard n > 0 else { return [] }
        let weights = (0..<n).map { c in
            rows.reduce(4.0) { best, row in c < row.count ? Swift.max(best, Double(Swift.min(row[c].plainText.count, 36)) + 3) : best }
        }
        let sum = weights.reduce(0, +)
        return weights.map { $0 / sum }
    }
    /// Picture size in points, made to fit the given area.
    static func fit(_ width: Double, _ height: Double, data: Data, maxWidth: Double, maxHeight: Double) -> (width: Double, height: Double) {
        var w = width, h = height
        if !(w > 0 && h > 0 && w.isFinite && h.isFinite) {
            let p = Picture.size(data) ?? (300, 200)
            w = Double(Swift.max(p.width, 1)) * 0.75; h = Double(Swift.max(p.height, 1)) * 0.75
        }
        let k = Swift.min(1, maxWidth / w, maxHeight / h)
        return (Swift.max(w * k, 1), Swift.max(h * k, 1))
    }
}

/// Shared HTML for the web page and the ebook. Output is also valid XHTML.
struct FlowHTML {
    let bodySize: Double
    /// The page reads from right to left, so parts that don't have to say so.
    let rightToLeft: Bool
    /// Address for a picture, or nil to leave it out.
    let image: (String) -> String?

    func runs(_ runs: [RichDocument.Run], plainSizes: Bool = false) -> String {
        runs.merged.map { r in
            var s = xml(r.text).replacingOccurrences(of: "\n", with: "<br/>")
            if r.isMono { s = "<code>\(s)</code>" }
            if r.underline, r.target == nil { s = "<u>\(s)</u>" }
            if r.italic { s = "<em>\(s)</em>" }
            if r.bold, !plainSizes { s = "<strong>\(s)</strong>" }
            var css = CSS()
            // Near black text keeps the reader's own color, so dark mode works.
            if let c = r.hexColor.flatMap({ RGBA(hex: $0) }), max(c.r, c.g, c.b) > 0.25, r.target == nil { css["color"] = c.hex }
            if !plainSizes, let size = r.size, bodySize > 0, abs(size / bodySize - 1) > 0.12 { css["font-size"] = HTML.n(min(max(size / bodySize, 0.6), 4)) + "em" }
            if !css.isEmpty { s = "<span\(css.attribute)>\(s)</span>" }
            if let t = r.target { s = "<a href=\"\(xml(t))\">\(s)</a>" }
            return s
        }.joined()
    }

    private func direction(_ rtl: Bool) -> String { rtl ? " dir=\"rtl\"" : rightToLeft ? " dir=\"ltr\"" : "" }
    private func direction(_ runs: [RichDocument.Run]) -> String {
        // Figures alone go the way of the page.
        let text = runs.plainText
        return LayoutBidi.isRTL(text) || LayoutBidi.isLTR(text) ? direction(RichDocument.isRightToLeft(text)) : ""
    }

    func list(_ items: [RichDocument.ListEntry]) -> String {
        // The markers stand on the side of the list, so all of it has one direction.
        let dir = direction(2 * items.filter { RichDocument.isRightToLeft($0.runs) }.count > items.count)
        var out = "", open: [(level: Int, tag: String)] = []
        for item in items {
            let tag = item.ordered ? "ol" : "ul"
            while open.count > 1, let top = open.last, top.level > item.level { out += "</li></\(top.tag)>"; open.removeLast() }
            if let top = open.last, item.level <= top.level {
                out += "</li>"
                if top.tag != tag { out += "</\(top.tag)>\n<\(tag)\(dir)>" }
                open[open.count - 1] = (item.level, tag)
            } else { out += "<\(tag)\(dir)>"; open.append((item.level, tag)) }
            out += "<li>" + runs(item.runs)
        }
        for o in open.reversed() { out += "</li></\(o.tag)>" }
        return out
    }

    func table(_ rows: [[[RichDocument.Run]]], header: Bool) -> String {
        let n = RichDocument.columns(rows)
        guard n > 0 else { return "" }
        func line(_ row: [[RichDocument.Run]], _ tag: String) -> String {
            "<tr>" + (0..<n).map { "<\(tag)>" + ($0 < row.count ? runs(row[$0]) : "") + "</\(tag)>" }.joined() + "</tr>\n"
        }
        var out = "<table\(direction(RichDocument.isRightToLeft(rows)))>\n"
        if header, let first = rows.first { out += "<thead>" + line(first, "th") + "</thead>\n" }
        let body = header ? rows.dropFirst() : rows[...]
        if !body.isEmpty { out += "<tbody>\n" + body.map { line($0, "td") }.joined() + "</tbody>\n" }
        return out + "</table>"
    }

    /// `anchor` gives each heading an id.
    func body(_ parts: [RichDocument.Part], anchor: (Int, [RichDocument.Run]) -> String?) -> String {
        var out: [String] = []
        for p in parts {
            switch p {
            case .list(let items): out.append(list(items))
            case .block(.heading(let level, let r)):
                let l = min(max(level, 1), 6), id = anchor(l, r).map { " id=\"\($0)\"" } ?? ""
                out.append("<h\(l)\(id)\(direction(r))>\(runs(r, plainSizes: true))</h\(l)>")
            case .block(.paragraph(let r, let alignment)):
                let text = runs(r)
                if text.isEmpty { continue }
                let dir = direction(r)
                // Text from right to left begins at the right without being told to.
                let usual = alignment == .left || alignment == .right && RichDocument.isRightToLeft(r)
                out.append("<p\(dir)\(usual ? "" : " style=\"text-align:\(alignment.rawValue)\"")>\(text)</p>")
            case .block(.table(let rows, let header)): out.append(table(rows, header: header))
            case .block(.image(let id, let width, let height)):
                guard let src = image(id) else { continue }
                let size = width > 0 && height > 0 ? " style=\"width:\(HTML.pt(width))\"" : ""
                out.append("<figure><img src=\"\(src)\" alt=\"Picture\"\(size)/></figure>")
            case .block(.listItem), .block(.pageBreak): continue
            }
        }
        return out.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum Paper {
    /// US Letter where people use it, otherwise A4. Points.
    static let size: (width: Double, height: Double) = {
        let letter: Set<String> = ["US", "CA", "MX", "PH", "CL", "CO", "VE"]
        return letter.contains(Locale.current.region?.identifier ?? "US") ? (612, 792) : (595.3, 841.9)
    }()
}
