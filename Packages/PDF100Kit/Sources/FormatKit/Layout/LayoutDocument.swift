import Foundation

extension LayoutResult {
    public struct Detail: Sendable {
        /// Keep font names, sizes and colors, not only bold, italic and links.
        public var styled = false
        /// Start a new page where the PDF clearly did.
        public var pageBreaks = false
        /// Keep every color as it is, for text that goes back over the page picture.
        var exactColors = false
        public init(styled: Bool = false, pageBreaks: Bool = false) { self.styled = styled; self.pageBreaks = pageBreaks }
    }

    /// The document as flowing content. Pictures without data are left out.
    public func document(title: String = "", author: String = "", language: String = "en", images: [String: Data] = [:], detail: Detail = Detail()) -> RichDocument {
        let composer = LayoutComposer(words: vocabulary, detail: detail)
        var blocks: [RichDocument.Block] = []
        var used: [String: Data] = [:]
        /// The last block with text, which a later column or page may continue.
        var open: Int?
        var previous: LayoutPageResult?
        for page in pages {
            if detail.pageBreaks, let p = previous, !blocks.isEmpty, let first = page.blocks.first, !first.continues {
                let bottom = p.blocks.map(\.rect.maxY).max() ?? 0
                if opensChapter(page) || bottom < 0.7 * p.height { blocks.append(.pageBreak); open = nil }
            }
            for b in page.blocks {
                switch b.kind {
                case .heading, .paragraph, .listItem:
                    if b.lines.allSatisfy({ $0.words.allSatisfy { $0.text.allSatisfy { $0 == "\u{FFFD}" } } }) { continue }
                default: break
                }
                switch b.kind {
                case let .heading(level):
                    open = blocks.count
                    blocks.append(.heading(level: level, composer.runs(b.lines, heading: true)))
                case let .paragraph(alignment):
                    if b.continues, let o = open {
                        switch blocks[o] {
                        case let .paragraph(runs, a): blocks[o] = .paragraph(composer.join(runs, composer.runs(b.lines)), a); continue
                        case let .listItem(runs, ordered, level): blocks[o] = .listItem(composer.join(runs, composer.runs(b.lines)), ordered: ordered, level: level); continue
                        default: break
                        }
                    }
                    if detail.pageBreaks, let length = b.signatureLine, let size = b.lines.first?.size {
                        // An underscore is about half as wide as the letters are tall.
                        blocks.append(.paragraph([RichDocument.Run(String(repeating: "_", count: Int(length / (0.56 * size))), size: size)], alignment))
                    }
                    open = blocks.count
                    blocks.append(.paragraph(composer.runs(b.lines, keepsLines: b.keepsLines), alignment))
                case let .listItem(ordered, level):
                    open = blocks.count
                    blocks.append(.listItem(composer.runs(b.lines), ordered: ordered, level: level))
                case let .table(t):
                    var rows = t.rows.map { $0.map { $0.covered ? [] : composer.runs($0.lines) } }
                    if b.continues, let o = open, case let .table(old, header) = blocks[o] {
                        if t.repeatsHeading(header, rows.first == old.first) { rows.removeFirst() }
                        blocks[o] = .table(old + rows, header: header)
                        continue
                    }
                    open = blocks.count
                    blocks.append(.table(rows, header: t.header))
                case let .image(id):
                    guard let data = images[id] else { continue }
                    used[id] = data
                    blocks.append(.image(id: id, width: b.rect.width, height: b.rect.height))
                }
            }
            previous = page
        }
        // Columns came in from left to right.
        for n in blocks.indices { if case let .table(rows, header) = blocks[n], RichDocument.isRightToLeft(rows) { blocks[n] = .table(rows.map { $0.reversed() }, header: header) } }
        return RichDocument(title: title, author: author, language: language, blocks: blocks, images: used)
    }

    /// Whether a page starts with a title, or with one in large letters under a short line such as "Chapter 1".
    private func opensChapter(_ page: LayoutPageResult) -> Bool {
        for (n, b) in page.blocks.prefix(2).enumerated() {
            if case let .heading(level) = b.kind { return n == 0 && level == 1 || b.lines.first?.size ?? 0 >= 1.8 * bodySize }
            guard case .paragraph = b.kind, b.lines.count == 1 else { return false }
        }
        return false
    }

    /// Tables as plain cells, with parts on following pages joined. `page` is where each one starts.
    public func tableCells() -> [(page: Int, rows: [[String]])] {
        let composer = LayoutComposer(words: vocabulary, detail: Detail())
        var out: [(page: Int, rows: [[String]])] = []
        var header = false
        for p in pages {
            for b in p.blocks {
                guard case let .table(t) = b.kind else { continue }
                var rows = t.rows.map { $0.map { composer.runs($0.lines).map(\.text).joined() } }
                if b.continues, let last = out.last {
                    if t.repeatsHeading(header, rows.first == last.rows.first) { rows.removeFirst() }
                    out[out.count - 1].rows += rows
                } else { out.append((p.index, rows)); header = t.header }
            }
        }
        for n in out.indices where RichDocument.isRightToLeft(out[n].rows.map { $0.map { [RichDocument.Run($0)] } }) { out[n].rows = out[n].rows.map { $0.reversed() } }
        return out
    }

    /// Words seen in the middle of lines, used to tell a broken word from a compound one.
    var vocabulary: Set<String> {
        var out: Set<String> = []
        for p in pages {
            for b in p.blocks {
                for l in b.lines {
                    for w in l.words where w.text.count > 3 { out.insert(w.text.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
                }
            }
        }
        return out
    }
}

/// Turns lines of words into styled runs.
public struct LayoutComposer: Sendable {
    let words: Set<String>
    let detail: LayoutResult.Detail
    public init(words: Set<String> = [], detail: LayoutResult.Detail = .init()) { self.words = words; self.detail = detail }

    public func runs(_ lines: [LayoutLine], heading: Bool = false, keepsLines: Bool = false) -> [RichDocument.Run] {
        var out: [RichDocument.Run] = []
        for l in lines {
            var line: [RichDocument.Run] = []
            // Words the file gives no letters for would only show as question marks.
            for (n, w) in l.words.filter({ !$0.text.allSatisfy { $0 == "\u{FFFD}" } }).enumerated() {
                var run = style(w, heading: heading)
                if n > 0, w.spaceBefore {
                    // The space goes with the plainer of its two neighbors, so underlines and links don't trail.
                    let last = line[line.count - 1]
                    let fancy = last.link != run.link && last.link != nil || last.underline && !run.underline || last.bold && !run.bold || last.italic && !run.italic
                    if fancy { run.text = " " + run.text } else { line[line.count - 1].text += " " }
                }
                add(run, to: &line)
            }
            if keepsLines, !out.isEmpty, !line.isEmpty {
                out[out.count - 1].text += "\n"
                for r in line { add(r, to: &out) }
            } else { out = join(out, line) }
        }
        return out.filter { !$0.text.isEmpty }
    }

    /// Joins two lines, repairing words split by a hyphen.
    public func join(_ a: [RichDocument.Run], _ b: [RichDocument.Run]) -> [RichDocument.Run] {
        guard let last = a.last, let first = b.first else { return a + b }
        var out = a
        let left = last.text, right = first.text
        func finish(_ text: String) -> [RichDocument.Run] {
            out[out.count - 1].text = text
            for r in b { add(r, to: &out) }
            return out
        }
        if let end = left.last, "-\u{2010}\u{AD}".contains(end) {
            let stem = left.dropLast()
            guard let before = stem.last, before.isLetter || before.isNumber else { return finish(left + " ") }
            if end == "\u{AD}" { return finish(String(stem)) }
            guard before.isLetter, right.first?.isLowercase == true else { return finish(left) }
            let head = tail(a).lowercased(), rest = right.prefix { $0.isLetter }.lowercased()
            if words.contains(head + "-" + rest), !words.contains(head + rest) { return finish(left) }
            // "interpreter-" and "to-trace" make one long compound.
            if right.dropFirst(rest.count).first == "-" { return finish(left) }
            return finish(String(stem))
        }
        if let x = left.last, let y = right.first, LayoutLines.isIdeographic(String(x)), LayoutLines.isIdeographic(String(y)) { return finish(left) }
        return finish(left + " ")
    }
    /// The letters before the closing hyphen.
    private func tail(_ runs: [RichDocument.Run]) -> String {
        let text = runs.suffix(3).map(\.text).joined().dropLast()
        return String(text.reversed().prefix { $0.isLetter }.reversed())
    }
    private func add(_ run: RichDocument.Run, to out: inout [RichDocument.Run]) {
        guard !run.text.isEmpty else { return }
        if var last = out.last {
            let text = last.text + run.text
            last.text = run.text
            if last == run { out[out.count - 1].text = text; return }
        }
        out.append(run)
    }

    private func style(_ w: LayoutWord, heading: Bool) -> RichDocument.Run {
        var text = w.text.replacingOccurrences(of: "\u{AD}", with: "")
        if w.script != .none, text.allSatisfy({ $0.isASCII && ($0.isNumber || "+-=()".contains($0)) }) {
            let from = Array("0123456789+-=()"), to = Array(w.script == .raised ? "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾" : "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎")
            text = String(text.map { c in from.firstIndex(of: c).map { to[$0] } ?? c })
        }
        var run = RichDocument.Run(text, bold: w.style.bold, italic: w.style.italic, underline: w.underline && w.link == nil, link: w.link)
        if detail.styled {
            run.size = (w.style.size * 2).rounded() / 2
            if w.script != .none, text != w.text { run.size = nil }
            run.font = w.style.font.isEmpty ? nil : w.style.font
            run.color = detail.exactColors ? w.style.color : w.style.color.flatMap(Self.visible)
        } else if heading { run.bold = false }
        return run
    }
    /// White text on a dark shape would vanish on a white page, and near black is just black.
    static func visible(_ hex: String) -> String? {
        guard let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let r = Double(v >> 16 & 255), g = Double(v >> 8 & 255), b = Double(v & 255)
        let light = (0.299 * r + 0.587 * g + 0.114 * b) / 255
        return light > 0.82 || max(r, g, b) < 60 ? nil : hex
    }
}

// MARK: Text as it stands on the page

public enum LayoutText {
    /// Plain text that keeps columns and gaps with spaces.
    public static func grid(_ page: LayoutPageResult) -> String {
        struct Row { var baseline: Double; var size: Double; var words: [LayoutWord]; var rect: LayoutRect; var lines: [LayoutLine] }
        var rows: [Row] = []
        for l in page.allLines.filter({ $0.words.first?.angle == 0 }).sorted(by: { $0.baseline < $1.baseline }) {
            if let r = rows.last, l.baseline - r.baseline < 0.45 * min(l.size, r.size),
               !r.words.contains(where: { w in l.words.contains { $0.rect.x < w.rect.maxX && w.rect.x < $0.rect.maxX } }) {
                rows[rows.count - 1].words += placed(l)
                rows[rows.count - 1].lines.append(l)
                rows[rows.count - 1].rect = r.rect.union(l.rect)
            } else { rows.append(Row(baseline: l.baseline, size: l.size, words: placed(l), rect: l.rect, lines: [l])) }
        }
        var out: [String] = []
        if !rows.isEmpty {
            var widths: [Double] = []
            for r in rows { for w in r.words where w.text.count > 1 { widths.append(w.rect.width / Double(w.text.count)) } }
            let char = max(2, widths.isEmpty ? 6 : widths.sorted()[widths.count / 2])
            let left = rows.map(\.rect.x).min() ?? 0
            var steps: [Double] = []
            for n in rows.indices.dropFirst() { steps.append(rows[n].baseline - rows[n - 1].baseline) }
            let usual = max(6, steps.isEmpty ? 14 : steps.sorted()[steps.count / 4])
            for (n, r) in rows.enumerated() {
                if n > 0 { for _ in 0..<min(3, max(0, Int((steps[n - 1] / usual).rounded()) - 1)) { out.append("") } }
                if r.lines.contains(where: \.rightToLeft), !r.lines.contains(where: { !$0.rightToLeft && LayoutBidi.isLTR($0.text) }) {
                    out.append(r.lines.sorted { $0.rect.x > $1.rect.x }.map(\.text).joined(separator: " "))
                    continue
                }
                var line = "", count = 0
                for w in r.words.sorted(by: { $0.rect.x < $1.rect.x }) {
                    let column = Int(((w.rect.x - left) / char).rounded())
                    var pad = max(0, column - count)
                    if w.spaceBefore { if !line.isEmpty { pad = max(1, pad) } } else { pad = 0 }
                    // Small drifts inside a sentence shouldn't open extra gaps.
                    if !line.isEmpty, w.spaceBefore, let p = r.words.filter({ $0.rect.maxX <= w.rect.x + 1 }).map(\.rect.maxX).max(), w.rect.x - p < 0.9 * r.size { pad = 1 }
                    line += String(repeating: " ", count: pad) + w.text
                    count += pad + w.text.count
                }
                out.append(line)
            }
        }
        for l in page.allLines where l.words.first?.angle != 0 { out += ["", l.text] }
        return out.joined(separator: "\n")
    }

    /// Right-to-left words inside a left-to-right line stand the other way round than they are read. They change places, so
    /// that going from left to right gives the reading order.
    private static func placed(_ l: LayoutLine) -> [LayoutWord] {
        var out = l.words
        guard !l.rightToLeft, out.contains(where: { LayoutBidi.isRTL($0.text) }) else { return out }
        let order = out.indices.sorted { out[$0].rect.x < out[$1].rect.x }
        var start = 0, last = 0
        for n in order.indices {
            last = max(last, order[n])
            guard last == n else { continue }
            let all = LayoutRect.union(out[start...n].map(\.rect))
            let gap = max(0, all.width - out[start...n].reduce(0) { $0 + $1.rect.width }) / Double(max(1, n - start))
            var x = all.x
            for k in start...n { out[k].rect.x = x; x += out[k].rect.width + gap }
            start = n + 1
        }
        return out
    }
}

// MARK: XML

public enum LayoutXML {
    public static func escape(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                let v = u.value
                // Characters XML 1.0 can't hold.
                if (v < 0x20 && v != 9 && v != 10 && v != 13) || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(u)
            }
        }
        return out
    }
    static func number(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    public static func write(_ result: LayoutResult, title: String, pageCount: Int) -> Data {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<document title=\"\(escape(title))\" pages=\"\(pageCount)\" unit=\"pt\" origin=\"top-left\">\n"
        func box(_ r: LayoutRect) -> String { "x=\"\(number(r.x))\" y=\"\(number(r.y))\" width=\"\(number(r.width))\" height=\"\(number(r.height))\"" }
        func word(_ w: LayoutWord) -> String {
            var a = box(w.rect) + " font=\"\(escape(w.style.font))\" size=\"\(number(w.style.size))\""
            if w.style.bold { a += " bold=\"true\"" }
            if w.style.italic { a += " italic=\"true\"" }
            if w.underline { a += " underline=\"true\"" }
            if let c = w.style.color { a += " color=\"\(escape(c))\"" }
            if w.angle != 0 { a += " angle=\"\(number(w.angle))\"" }
            if let l = w.link { a += " link=\"\(escape(l))\"" }
            if !w.spaceBefore { a += " joined=\"true\"" }
            return "<word \(a)>\(escape(w.text))</word>"
        }
        func lines(_ l: [LayoutLine], _ pad: String) {
            for line in l {
                x += "\(pad)<line \(box(line.rect)) baseline=\"\(number(line.baseline))\"\(line.rightToLeft ? " direction=\"rtl\"" : "")>\n"
                for w in line.words { x += "\(pad)  \(word(w))\n" }
                x += "\(pad)</line>\n"
            }
        }
        for p in result.pages {
            x += "  <page number=\"\(p.index + 1)\" width=\"\(number(p.width))\" height=\"\(number(p.height))\">\n"
            for b in p.blocks {
                switch b.kind {
                case let .heading(n): x += "    <block type=\"heading\" level=\"\(n)\" \(box(b.rect))>\n"; lines(b.lines, "      "); x += "    </block>\n"
                case let .paragraph(a): x += "    <block type=\"paragraph\" align=\"\(a.rawValue)\" \(box(b.rect))>\n"; lines(b.lines, "      "); x += "    </block>\n"
                case let .listItem(ordered, level):
                    x += "    <block type=\"listItem\" ordered=\"\(ordered)\" level=\"\(level + 1)\" marker=\"\(escape(b.marker.map(\.text).joined()))\" \(box(b.rect))>\n"; lines(b.lines, "      "); x += "    </block>\n"
                case let .image(id): x += "    <block type=\"image\" name=\"\(escape(id))\" \(box(b.rect))/>\n"
                case let .table(t):
                    x += "    <block type=\"table\" columns=\"\(t.columnCount)\" \(box(b.rect))>\n"
                    for (n, row) in t.rows.enumerated() {
                        x += "      <row\(n == 0 && t.header ? " header=\"true\"" : "")>\n"
                        for c in row where !c.covered {
                            let span = (c.columns > 1 ? " columns=\"\(c.columns)\"" : "") + (c.rows > 1 ? " rows=\"\(c.rows)\"" : "")
                            if c.lines.isEmpty { x += "        <cell\(span)/>\n" } else { x += "        <cell\(span)>\n"; lines(c.lines, "          "); x += "        </cell>\n" }
                        }
                        x += "      </row>\n"
                    }
                    x += "    </block>\n"
                }
            }
            for l in p.furniture { x += "    <block type=\"headerOrFooter\" \(box(l.rect))>\n"; lines([l], "      "); x += "    </block>\n" }
            x += "  </page>\n"
        }
        x += "</document>\n"
        return Data(x.utf8)
    }
}

// MARK: Web page that looks like the original

/// Each page as its picture with invisible, selectable text on top.
public enum ExactHTML {
    public static func head(title: String, language: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="\(LayoutXML.escape(language))">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(LayoutXML.escape(title))</title>
        <style>
        body{margin:0;padding:16px;background:#e9e7e4}
        .page{display:block;width:100%;height:auto;margin:0 auto 16px;background:#fff;box-shadow:0 1px 4px rgba(0,0,0,.25)}
        .page text{fill:transparent;font-family:Helvetica,Arial,sans-serif;white-space:pre;cursor:text}
        .page text::selection{fill:transparent;background:rgba(30,110,240,.35)}
        @media print{body{padding:0;background:none}.page{box-shadow:none;margin:0;break-after:page}}
        </style>
        </head>
        <body>

        """
    }
    public static let tail = "</body>\n</html>\n"

    /// `picture` is JPEG or PNG data of the whole page.
    public static func page(_ page: LayoutPageResult, picture: Data, mime: String, links: [LayoutLink] = []) -> String {
        let n = LayoutXML.number
        var out = "<svg class=\"page\" style=\"max-width:\(n(page.width * 4 / 3))px\" viewBox=\"0 0 \(n(page.width)) \(n(page.height))\" xmlns=\"http://www.w3.org/2000/svg\" role=\"group\" aria-label=\"Page \(page.index + 1)\">\n"
        out += "<image width=\"\(n(page.width))\" height=\"\(n(page.height))\" href=\"data:\(mime);base64,\(picture.base64EncodedString())\"/>\n"
        for l in page.readingLines {
            for (i, w) in l.words.enumerated() {
                let next = i + 1 < l.words.count ? l.words[i + 1] : nil
                let spaced = next?.spaceBefore ?? true
                var x = w.rect.x, y = w.baseline, length = w.rect.width, turn = "", joined = false
                switch w.angle {
                case 0:
                    // The space between two words belongs to the first, so selected text reads well. Gaps between columns don't.
                    if let r = next?.rect, spaced, r.x > w.rect.maxX, r.x - w.rect.maxX < w.style.size { length = r.x - w.rect.x; joined = true }
                case 90: x = page.width - w.baseline; y = w.rect.y; length = w.rect.height
                case 180: x = w.rect.maxX; y = page.height - w.baseline
                case 270: x = w.baseline; y = w.rect.maxY; length = w.rect.height
                default: length = (w.rect.width * w.rect.width + w.rect.height * w.rect.height).squareRoot()
                }
                if w.angle != 0 { turn = " transform=\"rotate(\(n(w.angle)) \(n(x)) \(n(y)))\"" }
                let stretch = length > 0.5 ? " textLength=\"\(n(length))\" lengthAdjust=\"spacingAndGlyphs\"" : ""
                let trail = joined ? " " : ""
                out += "<text x=\"\(n(x))\" y=\"\(n(y))\" font-size=\"\(n(w.style.size))\"\(stretch)\(turn)\(l.rightToLeft ? " direction=\"rtl\" text-anchor=\"end\"" : "")>\(LayoutXML.escape(w.text))\(trail)</text>\n"
            }
        }
        for l in links {
            out += "<a href=\"\(LayoutXML.escape(l.url))\"><rect x=\"\(n(l.rect.x))\" y=\"\(n(l.rect.y))\" width=\"\(n(l.rect.width))\" height=\"\(n(l.rect.height))\" fill=\"transparent\"/></a>\n"
        }
        return out + "</svg>\n"
    }
}
