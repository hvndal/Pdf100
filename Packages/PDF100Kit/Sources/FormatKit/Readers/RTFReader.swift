import Foundation

/// Rich Text Format, as word processors, mail programs and TextEdit write it.
public enum RTFReader {
    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        var start = data.startIndex
        while start < data.endIndex, start < data.startIndex + 64, data[start] != 0x7B { start += 1 }
        guard data[start...].hasPrefix([0x7B, 0x5C, 0x72, 0x74, 0x66]) else { throw FormatError.damaged(name) }
        return try RTFPage(name: name).page([UInt8](data[start...]))
    }
}

/// Splits RTF into groups, control words and text.
struct RTFScanner {
    enum Token { case open, close, word(String, Int?), byte(UInt8), text(ArraySlice<UInt8>), binary(ArraySlice<UInt8>) }
    let bytes: [UInt8]
    private(set) var at = 0
    init(_ b: [UInt8]) { bytes = b }

    mutating func next() -> Token? {
        while at < bytes.count {
            let c = bytes[at]
            switch c {
            case 0x7B: at += 1; return .open
            case 0x7D: at += 1; return .close
            case 0x0D, 0x0A, 0: at += 1
            case 0x5C:
                at += 1
                guard at < bytes.count else { return nil }
                let d = bytes[at]
                guard (d | 0x20) >= 0x61, (d | 0x20) <= 0x7A else {
                    at += 1
                    if d == 0x27 {
                        guard at + 1 < bytes.count, let h = RTFScanner.hex(bytes[at]), let l = RTFScanner.hex(bytes[at + 1]) else { continue }
                        at += 2
                        return .byte(h << 4 | l)
                    }
                    if d == 0x0A || d == 0x0D { return .word("par", nil) }
                    return .word(String(UnicodeScalar(d)), nil)
                }
                let from = at
                while at < bytes.count, at - from < 40, (bytes[at] | 0x20) >= 0x61, (bytes[at] | 0x20) <= 0x7A { at += 1 }
                let word = String(decoding: bytes[from..<at], as: UTF8.self)
                var number: Int?
                let negative = at < bytes.count && bytes[at] == 0x2D
                if at + (negative ? 1 : 0) < bytes.count, (0x30...0x39).contains(bytes[at + (negative ? 1 : 0)]) {
                    if negative { at += 1 }
                    var v = 0
                    while at < bytes.count, (0x30...0x39).contains(bytes[at]) { v = min(v * 10 + Int(bytes[at] - 0x30), 1 << 40); at += 1 }
                    number = negative ? -v : v
                }
                if at < bytes.count, bytes[at] == 0x20 { at += 1 }
                if word == "bin", let n = number, n > 0 {
                    let end = min(at + n, bytes.count), data = bytes[at..<end]
                    at = end
                    return .binary(data)
                }
                return .word(word, number)
            default:
                let from = at
                while at < bytes.count, ![0x7B, 0x7D, 0x5C, 0x0D, 0x0A, 0].contains(bytes[at]) { at += 1 }
                return .text(bytes[from..<at])
            }
        }
        return nil
    }
    static func charset(_ n: Int) -> Int? {
        [0: 1252, 77: 10000, 128: 932, 129: 949, 130: 1361, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250, 254: 437, 255: 850][n]
    }
    static func hex(_ b: UInt8) -> UInt8? {
        switch b { case 0x30...0x39: return b - 0x30; case 0x41...0x46: return b - 0x37; case 0x61...0x66: return b - 0x57; default: return nil }
    }
}

private final class RTFPage {
    private struct Border { var width = 0.75, style = "solid", color: Int?; var on = false }
    private struct Text: Equatable {
        var font = -1, size = 12.0, color = 0, back = 0
        var bold = false, italic = false, strike = false, caps = false, small = false, hidden = false
        var underline = "", raised = 0, spacing = 0.0
        var link: String?
    }
    private struct Paragraph {
        var align = "", left = 0.0, right = 0.0, first = 0.0, before = 0.0, after = 0.0
        var line = 0.0, isMultiple = false, back = 0, level = 0, style = 0, rtl = false, tight = false, keep = false, breakBefore = false
        var stops: [TabLayout.Stop] = [], borders: [String: Border] = [:]
        var inTable = false, depth = 0
    }
    private enum Place { case body, skip, fonts, colors, styles, title, picture, instruction, label, info }
    private struct State {
        var text = Text(), paragraph = Paragraph(), place = Place.body, skip = 1, page: Int?
        /// Waits for the word after \*, which marks groups that may be ignored.
        var optional = false
        var fresh = true
        /// A shape can hold its picture in a property that is skipped otherwise.
        var inProperty = false
    }
    private struct Cell { var right = 0.0, back = 0, borders: [String: Border] = [:], down = "", across = "", vertical = "" }
    private struct Row { var cells: [(html: String, def: Cell)]; var left = 0.0, height = 0.0, align = "", header = false }
    private struct Table { var rows: [Row] = [], cells: [String] = [], html = "", def: [Cell] = [], next = Cell(), left = 0.0, height = 0.0, align = "", header = false, frame = "", last: (style: Int, tight: Bool)?, start = 0
        /// Takes the space after the last paragraph out again.
        mutating func dropGap() {
            guard start < html.utf8.count else { return }
            let from = html.utf8.index(html.startIndex, offsetBy: start)
            if let r = html.range(of: "margin-bottom:[0-9.]+pt;?", options: .regularExpression, range: from..<html.endIndex) { html.removeSubrange(r) }
        }
    }
    private struct Shot { var data: [UInt8] = [], half: UInt8?; var width = 0.0, height = 0.0, scaleX = 100.0, scaleY = 100.0, crop = [0.0, 0.0, 0.0, 0.0], isMeta = false, px = 0.0 }

    private let name: String
    private var state = State(), stack: [State] = []
    private var fonts: [Int: (name: String, page: Int?)] = [:], colors: [String?] = [], levels: [Int: Int] = [:]
    private var fontID = 0, fontName: [UInt8] = [], color = (r: 0, g: 0, b: 0, on: false), styleID = 0, styleName: [UInt8] = [], defaultFont = 0
    private var page = 1252
    /// The body is level 0, a table level 1, a table within its cells level 2.
    private var tables = [Table()]
    private var segments: [[(text: Text, html: String, count: Int)]] = [[]], label = "", hasContent = false
    private var pending: [UInt8] = [], pendingPage: Int?, surrogate: UInt16?, toSkip = 0
    private var shot = Shot(), files = Resources(), pictures = 0
    private var title = "", instruction = "", shapeWidth = 0.0, shapeHeight = 0.0
    private var notes: [String] = [], outer: [(tables: [Table], segments: [[(text: Text, html: String, count: Int)]], label: String, hasContent: Bool, depth: Int, kind: String, breakNext: Bool)] = []
    private var margins = PageMargins(), marginTexts: [String: String] = [:], hasTitlePage = false, isFirstSection = true, isPageField = false
    private var inMargin: Bool { outer.contains { $0.kind != "footnote" } }
    private var width = 468.0, paper = (w: 612.0, left: 90.0, right: 90.0), columns = 1, gap = 36.0, sectionStart = 0, breakNext = false, any = false

    init(name: String) { self.name = name }

    func page(_ bytes: [UInt8]) throws -> HTMLBundle {
        var scanner = RTFScanner(bytes), count = 0
        while let token = scanner.next() {
            count += 1
            switch token {
            case .open:
                flush()
                guard stack.count < 2000 else { throw FormatError.damaged(name) }
                stack.append(state)
                state.fresh = true; state.optional = false; toSkip = 0
            case .close: flush(); toSkip = 0; close(); if stack.isEmpty { return finish() }
            case .word(let w, let n): word(w, n)
            case .byte(let b):
                if toSkip > 0 { toSkip -= 1 } else { add(b) }
                state.fresh = false
            case .text(let t):
                var t = t
                if toSkip > 0 { let k = min(toSkip, t.count); t = t.dropFirst(k); toSkip -= k }
                // Text after a symbol word is only text.
                state.fresh = false
                add(t)
            case .binary(let d): if state.place == .picture { shot.data.append(contentsOf: d); shot.half = nil }
            }
            guard files.size < 1 << 30 else { throw FormatError(.tooLarge, "\(name.isEmpty ? "The file" : name) has too many pictures to open.") }
        }
        flush()
        // A file that was cut off still shows what is there.
        while !outer.isEmpty { endNote() }
        guard any || hasContent else { throw FormatError.damaged(name) }
        return finish()
    }

    private func finish() -> HTMLBundle {
        flush()
        if hasContent || !segments[0].isEmpty { endParagraph() }
        settle(0)
        endSection()
        closeFrame(&tables[0])
        var html = tables[0].html
        if !notes.isEmpty {
            html += "<div style=\"margin-top:18pt;border-top:.75pt solid #808080;width:144pt\"></div>\n"
            html += notes.enumerated().map { "<div style=\"display:flex\"><div style=\"flex:none;min-width:14pt;padding-right:4pt\"><sup>\($0.offset + 1)</sup></div><div style=\"flex:1\">\($0.element)</div></div>\n" }.joined()
        }
        func version(_ kind: String) -> String { PageMargins.first((hasTitlePage ? ["f"] : []) + ["", "r"]) { marginTexts[kind + $0] ?? "" } }
        margins.header = version("header"); margins.footer = version("footer")
        html = margins.around(html)
        func letters(_ html: String) -> String { Entities.plain(html).filter(\.isLetter) }
        let used = [letters(margins.header), letters(margins.footer)]
        if marginTexts.values.contains(where: { let t = letters($0); return t.count > 12 && !used.contains(t) }) { margins.hasOthers = true }
        let shown = title.trimmingCharacters(in: .whitespacesAndNewlines), title = shown.isEmpty ? (name as NSString).deletingPathExtension : shown
        let font = fonts[defaultFont].map { HTML.font($0.name) } ?? HTML.font("Times New Roman")
        let css = "body{font-family:\(font);font-size:12pt;line-height:1.2}\nh1,h2,h3,h4,h5,h6{font:inherit;margin:0;break-after:avoid;page-break-after:avoid}\np,.p{margin:0;white-space:pre-wrap;tab-size:36pt;orphans:2;widows:2}\ntable{border-collapse:collapse;border-spacing:0}\ntd{padding:0 5.4pt;vertical-align:top;overflow-wrap:break-word}\na{color:inherit;text-decoration:inherit}\nsup,sub{line-height:0;font-size:65%}\nimg{vertical-align:bottom}\n"
        return HTMLBundle(html: HTML.document(title: title, css: css, body: html), resources: files.files, title: title, notes: margins.notes)
    }

    // MARK: Groups

    private func close() {
        guard let old = stack.popLast() else { return }
        let ended = state
        state = old
        guard ended.place != old.place else { return endedSame(ended) }
        switch ended.place {
        case .picture: endPicture(ended)
        case .fonts: endFont()
        case .styles: endStyle()
        case .instruction:
            // The link is set for the result, which comes in the next group of the field.
            let parts = instruction.trimmingCharacters(in: .whitespaces)
            if inMargin, ["PAGE", "NUMPAGES", "SECTIONPAGES"].contains(parts.split(separator: " ").first?.uppercased() ?? "") { isPageField = true; add(String(PageMargins.number), 1) }
            if parts.uppercased().hasPrefix("HYPERLINK"), !parts.contains("\\l ") || parts.contains("http"), let q = parts.firstIndex(of: "\"") ?? parts.firstIndex(of: " ") {
                state.text.link = HTML.link(String(parts[parts.index(after: q)...].prefix { $0 != "\"" }).trimmingCharacters(in: .whitespaces))
            }
        default: break
        }
    }
    private func endedSame(_ ended: State) {
        if ended.place == .fonts { endFont() } else if ended.place == .styles { endStyle() }
        if let last = outer.last, stack.count < last.depth { endNote() }
    }
    private func endFont() {
        guard !fontName.isEmpty else { return }
        let page = fonts[fontID]?.page
        var n = TextDecoding.string(Data(fontName), codePage: page ?? self.page)
        n = String(n.prefix { $0 != ";" }).trimmingCharacters(in: .whitespaces)
        fonts[fontID] = (n, page); fontName = []
    }
    private func endStyle() {
        guard !styleName.isEmpty else { return }
        let n = String(TextDecoding.string(Data(styleName), codePage: page).prefix { $0 != ";" }).trimmingCharacters(in: .whitespaces).lowercased()
        styleName = []
        if n.hasPrefix("heading "), let l = Int(n.dropFirst(8).prefix(1)), l > 0 { levels[styleID] = l } else if n == "title" { levels[styleID] = 1 }
    }
    private func endNote() {
        guard let o = outer.popLast() else { return }
        if hasContent || !segments[0].isEmpty { endParagraph() }
        settle(0); closeFrame(&tables[0])
        let html = tables[0].html
        (tables, segments, label, hasContent, breakNext) = (o.tables, o.segments, o.label, o.hasContent, o.breakNext)
        if o.kind != "footnote" {
            // Later sections can have others.
            if let first = marginTexts[o.kind] { if first != html, Entities.plain(html).filter(\.isLetter).count > 12 { margins.hasOthers = true } } else { marginTexts[o.kind] = html }
            return
        }
        if notes.count < 50_000 { notes.append(html) }
        // Lies between two pieces of text, so its number goes where the note is anchored.
        add("<sup>\(notes.count)</sup>", 2)
    }

    // MARK: Text

    private func add(_ b: UInt8) {
        switch state.place {
        case .body, .label:
            // Bytes above 127 can come in pairs, so they wait for each other.
            let font = fonts[state.text.font], page = font?.page ?? self.page
            if pendingPage != page { flush(); pendingPage = page }
            pending.append(b)
        case .fonts: fontName.append(b)
        case .styles: styleName.append(b)
        case .title, .instruction: add([b][...])
        default: break
        }
    }
    private func add(_ t: ArraySlice<UInt8>) {
        switch state.place {
        case .body, .label:
            guard !t.isEmpty else { return }
            let page = fonts[state.text.font]?.page ?? self.page
            if pendingPage != page { flush(); pendingPage = page }
            pending.append(contentsOf: t)
        case .fonts: fontName.append(contentsOf: t)
        case .styles: styleName.append(contentsOf: t)
        case .title: if title.utf8.count < 2000 { title += TextDecoding.string(Data(t), codePage: page) }
        case .instruction: if instruction.utf8.count < 1 << 16 { instruction += TextDecoding.string(Data(t), codePage: page) }
        case .colors:
            for b in t where b == 0x3B { colors.append(color.on ? String(format: "#%02x%02x%02x", color.r, color.g, color.b) : nil); color = (0, 0, 0, false) }
        case .picture:
            for b in t { guard let h = RTFScanner.hex(b) else { continue }; if let first = shot.half { shot.data.append(first << 4 | h); shot.half = nil } else { shot.half = h } }
        case .skip, .info: break
        }
    }
    private func flush() {
        guard !pending.isEmpty else { return }
        let bytes = pending
        pending = []
        write(TextDecoding.string(Data(bytes), codePage: pendingPage ?? page))
    }
    private func write(_ s: String) {
        guard state.place == .body || state.place == .label, !state.text.hidden else { return }
        let font = fonts[state.text.font]?.name ?? "", t = SymbolFont.text(s, font: font)
        if state.place == .label { label += t; return }
        add(HTML.escape(t), t.count)
    }
    private func add(_ html: String, _ count: Int) {
        if !html.isEmpty { hasContent = true }
        if let last = segments[segments.count - 1].last, last.text == state.text { segments[segments.count - 1][segments[segments.count - 1].count - 1].html += html; segments[segments.count - 1][segments[segments.count - 1].count - 1].count += count } else { segments[segments.count - 1].append((state.text, html, count)) }
    }
    private func special(_ s: String) { flush(); if toSkip > 0 { toSkip -= 1; return }; switch state.place {
        case .body, .label: write(s)
        case .title: title += s
        case .instruction: instruction += s
        default: break
        } }

    private func color(_ i: Int) -> String? { colors.indices.contains(i) ? colors[i] : nil }
    private func css(_ t: Text) -> CSS {
        var css = CSS()
        if let f = fonts[t.font], !f.name.isEmpty, t.font != defaultFont, !SymbolFont.isSymbol(f.name) { css["font-family"] = HTML.font(f.name) }
        if t.size != 12 { css["font-size"] = HTML.pt(t.size) }
        if t.bold { css["font-weight"] = "bold" }
        if t.italic { css["font-style"] = "italic" }
        if let c = color(t.color), c != "#000000" { css["color"] = c }
        if let c = color(t.back) { css["background"] = c }
        let lines = [t.underline.isEmpty ? nil : "underline", t.strike ? "line-through" : nil, ["", "solid"].contains(t.underline) ? nil : t.underline].compactMap { $0 }
        if !lines.isEmpty { css["text-decoration"] = lines.joined(separator: " ") }
        if t.caps { css["text-transform"] = "uppercase" }
        if t.small { css["font-variant"] = "small-caps" }
        if t.spacing != 0 { css["letter-spacing"] = HTML.pt(t.spacing) }
        return css
    }
    private func border(_ b: Border?) -> String? { b.flatMap { $0.on ? "\(HTML.pt(max($0.width, $0.style == "double" ? 2.25 : 0.5))) \($0.style) \($0.color.flatMap(color) ?? "#000000")" : nil } }

    // MARK: Paragraphs and tables

    /// Closes tables until the given level is the innermost, or opens new ones.
    private func settle(_ level: Int) {
        while tables.count - 1 > level, let t = tables.popLast() {
            var t = t
            closeFrame(&t)
            var html = render(t.rows)
            // Cells that never got to the end of their row.
            html += t.cells.joined() + t.html
            tables[tables.count - 1].html += html
        }
        while tables.count - 1 < level { closeFrame(&tables[tables.count - 1]); tables.append(Table()) }
    }
    private func closeFrame(_ t: inout Table) { if !t.frame.isEmpty { t.html += "</div>\n"; t.frame = "" } }
    private var level: Int { let p = state.paragraph; return min(p.depth > 0 ? p.depth : p.inTable ? 1 : 0, 30) }

    private func endParagraph(inCell: Bool = false) {
        flush()
        let p = state.paragraph
        settle(level)
        any = true
        defer { segments = [[]]; label = ""; hasContent = false; breakNext = false }
        // An empty line before the end of a cell isn't one.
        let sizes = Set(segments.flatMap { $0 }.filter { !$0.html.isEmpty }.map(\.text.size)), size = sizes.min() ?? state.text.size
        var css = CSS()
        if size != 12 { css["font-size"] = HTML.pt(size) }
        if !p.align.isEmpty { css["text-align"] = p.align }
        if p.rtl { css["direction"] = "rtl"; if p.align.isEmpty { css["text-align"] = "right" } }
        let last = tables[tables.count - 1].last, closeUp = p.tight && last?.style == p.style
        if closeUp, last?.tight == true { tables[tables.count - 1].dropGap() }
        tables[tables.count - 1].last = (p.style, p.tight)
        if p.before > 0, !closeUp { css["margin-top"] = HTML.pt(p.before) }
        if p.after > 0 { css["margin-bottom"] = HTML.pt(p.after) }
        if p.left != 0 { css["margin-left"] = HTML.pt(p.left) }
        if p.right > 0 { css["margin-right"] = HTML.pt(p.right) }
        if p.first != 0 { css["text-indent"] = HTML.pt(p.first) }
        if p.line != 0 { if p.isMultiple { css["line-height"] = HTML.n(max(p.line / 12 * 1.2, 0.5)) } else if p.line < 0 || p.line > size * 1.2 { css["line-height"] = HTML.pt(abs(p.line)) } }
        if p.keep { css["break-after"] = "avoid" }
        if breakNext || p.breakBefore, tables.count == 1, outer.isEmpty, !(tables[0].html.isEmpty) { css["break-before"] = "page"; css["page-break-before"] = "always" }
        var parts = segments.map { s -> TabLayout.Segment in
            let html = s.map { r -> String in
                guard !r.html.isEmpty else { return "" }
                var look = self.css(r.text), html = r.html
                if r.text.size == size { look["font-size"] = nil } else if look["font-size"] == nil { look["font-size"] = "12pt" }
                if r.text.raised != 0 { html = r.text.raised > 0 ? "<sup>\(html)</sup>" : "<sub>\(html)</sub>" }
                if let l = r.text.link { return "<a href=\"\(HTML.escape(l))\"\(look.attribute)>\(html)</a>" }
                return look.isEmpty ? html : "<span\(look.attribute)>\(html)</span>"
            }.joined()
            // An empty piece at the end holds the look of an underlined tab.
            return .init(html: html, width: Double(s.reduce(0) { $0 + $1.count }) * size * 0.45, tab: s.last.map { $0.html.isEmpty ? self.css($0.text) : CSS() } ?? CSS())
        }
        if inMargin {
            let hadText = parts.contains { !$0.html.isEmpty }
            for i in parts.indices { parts[i].html = margins.clean(parts[i].html) }
            // A line that only had the page number
            if hadText, parts.allSatisfy(\.html.isEmpty) { return }
        }
        var html = TabLayout.arrange(parts, p.stops, first: min(p.first, 0), width: width - p.left)
        let mark = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mark.isEmpty { html = "<span style=\"display:inline-block;text-indent:0;white-space:pre;\(p.first < 0 ? "min-width:\(HTML.pt(-p.first));box-sizing:border-box" : "padding-right:8pt")\">\(HTML.escape(mark))</span>" + html }
        var frame = CSS()
        for side in ["top", "bottom", "left", "right"] { if let b = border(p.borders[side]) { frame["border-\(side)"] = b; frame["padding-\(side)"] = side == "top" || side == "bottom" ? "1pt" : "4pt" } }
        if let c = color(p.back) { frame["background"] = c }
        let gap = closeUp ? 0 : max(p.before, p.after)
        if !frame.isEmpty { for side in ["left", "right", "top", "bottom"] { frame["margin-\(side)"] = css["margin-\(side)"]; css["margin-\(side)"] = nil } }
        let i = tables.count - 1
        if frame.text != tables[i].frame { closeFrame(&tables[i]); if !frame.isEmpty { tables[i].html += "<div\(frame.attribute)>"; tables[i].frame = frame.text } } else if !frame.isEmpty, gap > 0 { tables[i].html += "<div style=\"height:\(HTML.pt(gap))\"></div>" }
        tables[i].start = tables[i].html.utf8.count
        let heading = levels[p.style] ?? (p.level > 0 ? p.level : 0), isBlock = html.contains("<div"), tag = heading > 0 && !html.isEmpty ? "h\(min(heading, 6))" : isBlock ? "div" : "p"
        tables[i].html += "<\(tag)\(tag == "p" ? "" : " class=\"p\"")\(css.attribute)>\(html.isEmpty ? "<br>" : html)</\(tag)>" + (inCell ? "" : "\n")
    }
    private func endCell(_ depth: Int) {
        flush()
        state.paragraph.inTable = true
        if state.paragraph.depth < depth || depth == 1 { state.paragraph.depth = depth }
        settle(depth)
        if hasContent || tables[depth].html.isEmpty { endParagraph(inCell: true) } else { segments = [[]]; label = "" }
        closeFrame(&tables[depth])
        if tables[depth].cells.count < 200 { tables[depth].cells.append(tables[depth].html) }
        tables[depth].html = ""
    }
    private func endRow(_ depth: Int) {
        flush()
        guard tables.count > depth else { return }
        settle(depth)
        let t = tables[depth]
        guard !t.cells.isEmpty else { return }
        any = true
        var def = t.def
        while def.count < t.cells.count { var c = Cell(); c.right = (def.last?.right ?? t.left) + 72; def.append(c) }
        tables[depth].rows.append(Row(cells: zip(t.cells, def).map { ($0, $1) }, left: t.left, height: t.height, align: t.align, header: t.header))
        tables[depth].cells = []
    }
    private func render(_ rows: [Row]) -> String {
        guard !rows.isEmpty else { return "" }
        // Every row has edges of its own. Together they make the columns.
        var edges = Set<Int>()
        for r in rows { edges.insert(Int((r.left * 20).rounded())); for c in r.cells { edges.insert(Int((c.def.right * 20).rounded())) } }
        var grid: [Int] = []
        for e in edges.sorted() where grid.last.map({ e - $0 > 8 }) ?? true { grid.append(e) }
        func column(_ v: Double) -> Int { let e = Int((v * 20).rounded()); return grid.lastIndex { $0 <= e + 8 } ?? 0 }
        guard grid.count > 1, grid.count < 2000 else { return rows.map { $0.cells.map(\.html).joined() }.joined() }
        let total = Double(grid[grid.count - 1] - grid[0]) / 20
        var css = CSS()
        css["table-layout"] = "fixed"; css["width"] = HTML.pt(total)
        let left = Double(grid[0]) / 20
        switch rows[0].align { case "center": css["margin-left"] = "auto"; css["margin-right"] = "auto"; case "right": css["margin-left"] = "auto"; default: if abs(left) > 0.5 { css["margin-left"] = HTML.pt(left) } }
        var out = "<table\(css.attribute)><colgroup>" + (1..<grid.count).map { "<col style=\"width:\(HTML.pt(Double(grid[$0] - grid[$0 - 1]) / 20))\">" }.joined() + "</colgroup>"
        let headers = rows.prefix { $0.header }.count
        for (r, row) in rows.enumerated() {
            if r == 0, headers > 0, headers < rows.count { out += "<thead>" }
            if r == headers, headers > 0 { out += "</thead><tbody>" }
            out += row.height > 0 ? "<tr style=\"height:\(HTML.pt(row.height))\">" : "<tr>"
            var at = 0, start = row.left
            if column(start) > 0 { out += "<td colspan=\"\(column(start))\" style=\"border:0\"></td>"; at = column(start) }
            var i = 0
            while i < row.cells.count {
                let c = row.cells[i], from = start
                var right = c.def.right, html = c.html
                i += 1
                if c.def.across == "first" { while i < row.cells.count, row.cells[i].def.across == "more" { right = row.cells[i].def.right; html += row.cells[i].html == "<p><br></p>" ? "" : row.cells[i].html; i += 1 } }
                start = right
                let end = max(column(right), at + 1), span = end - at
                at = end
                if c.def.down == "more" { continue }
                var down = 1
                if c.def.down == "first" {
                    // The cell goes on for as long as the rows below have a part of it at the same place.
                    while r + down < rows.count {
                        let next = rows[r + down]
                        var edge = next.left, found = false
                        for d in next.cells { if column(edge) == column(from), d.def.down == "more" { found = true; break }; edge = d.def.right }
                        if !found { break }
                        down += 1
                    }
                }
                var look = CSS()
                for side in ["top", "bottom", "left", "right"] { if let b = border(c.def.borders[side]) { look["border-\(side)"] = b } }
                if let b = color(c.def.back) { look["background"] = b }
                if !c.def.vertical.isEmpty { look["vertical-align"] = c.def.vertical }
                out += "<td\(span > 1 ? " colspan=\"\(span)\"" : "")\(down > 1 ? " rowspan=\"\(down)\"" : "")\(look.attribute)>\(html)</td>"
            }
            out += "</tr>"
        }
        return out + (headers > 0 ? headers < rows.count ? "</tbody>" : "</thead>" : "") + "</table>\n"
    }
    private func endSection() {
        guard outer.isEmpty else { return }
        if columns > 1, columns < 10, sectionStart < tables[0].html.utf8.count {
            closeFrame(&tables[0])
            let all = tables[0].html, cut = all.utf8.index(all.startIndex, offsetBy: sectionStart)
            tables[0].html = String(all[..<cut]) + "<div style=\"column-count:\(columns);column-gap:\(HTML.pt(gap))\">" + String(all[cut...]) + "</div>\n"
        }
        sectionStart = tables[0].html.utf8.count
    }

    // MARK: Pictures

    private func endPicture(_ s: State) {
        let p = shot
        shot = Shot()
        guard !p.data.isEmpty, state.place == .body || state.place == .skip, !s.text.hidden else { return }
        pictures += 1
        guard let path = files.add("picture \(pictures)", { Data(p.data) }) else { add("<span style=\"color:#808080\">[Picture that can't be shown]</span>", 20); return }
        var w = p.width * p.scaleX / 100, h = p.height * p.scaleY / 100
        if w <= 0 || h <= 0, let s = files.files[path].flatMap({ Picture.size($0) }) { w = Double(s.width) * 0.75; h = Double(s.height) * 0.75 }
        if w <= 0 || h <= 0 { w = shapeWidth; h = shapeHeight }
        guard w > 0, h > 0, w < 10_000, h < 10_000 else { add("<img src=\"\(HTML.escape(HTML.path(path)))\" alt=\"\">", 20); return }
        if p.crop.contains(where: { $0 > 0.5 }), p.width > 0, p.height > 0 {
            let l = p.crop[0] * p.scaleX / 100, t = p.crop[1] * p.scaleY / 100, r = p.crop[2] * p.scaleX / 100, b = p.crop[3] * p.scaleY / 100, vw = max(w - l - r, 1), vh = max(h - t - b, 1)
            add("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(HTML.pt(vw))\" height=\"\(HTML.pt(vh))\" viewBox=\"0 0 \(HTML.n(vw)) \(HTML.n(vh))\"><image href=\"\(HTML.escape(HTML.path(path)))\" x=\"\(HTML.n(-l))\" y=\"\(HTML.n(-t))\" width=\"\(HTML.n(w))\" height=\"\(HTML.n(h))\" preserveAspectRatio=\"none\"/></svg>", Int(vw / 5))
            return
        }
        add("<img src=\"\(HTML.escape(HTML.path(path)))\" alt=\"\" style=\"width:\(HTML.pt(w));height:auto;aspect-ratio:\(HTML.n(w)) / \(HTML.n(h))\">", Int(w / 5))
    }

    // MARK: Control words

    private static let ignored: Set<String> = ["ftnsep", "ftnsepc", "aftnsep", "aftnsepc", "nonshppict", "shprslt", "themedata", "colorschememapping", "datastore", "latentstyles", "listtable", "listoverridetable", "rsidtbl", "generator", "xmlnstbl", "wgrffmtfilter", "pgdsctbl", "comment", "atnid", "atnauthor", "annotation", "atnref", "atndate", "atnicn", "bkmkstart", "bkmkend", "objdata", "objclass", "objname", "template", "filetbl", "revtbl", "mmathPr", "xe", "tc", "tcn", "rxe", "pnseclvl", "private", "do", "falt", "panose", "blipuid", "picprop", "background", "ud1", "userprops", "docvar", "protusertbl", "formfield", "datafield", "ffdeftext", "wptab"]
    private static let known: Set<String> = ["shppict", "shpinst", "shptxt", "fldinst", "listtext", "pntext", "ud", "footnote", "pn", "nesttableprops", "sv", "sp", "sn", "cs", "ds", "ts", "shpgrp", "hl", "hlsrc", "hlloc", "hlfr", "expandedcolortbl"]

    private func word(_ w: String, _ n: Int?) {
        if toSkip > 0, w != "u", w.count > 0 { toSkip -= 1; return }
        let on = n != 0, points = Double(n ?? 0) / 20, optional = state.optional
        if w != "*" { state.optional = false }
        if w == "*" { state.optional = true; return }
        let isStart = state.fresh
        state.fresh = false
        if state.place == .skip, w != "pict" || !state.inProperty { return }

        // Words that say what a group holds.
        if isStart || optional {
            switch w {
            case "fonttbl": state.place = .fonts; return
            case "colortbl": state.place = .colors; colors = []; return
            case "stylesheet": state.place = .styles; styleID = 0; return
            case "info": state.place = .info; return
            case "title" where state.place == .info: state.place = .title; title = ""; return
            case "pict": flush(); state.place = .picture; shot = Shot(); return
            case "fldinst": flush(); state.place = .instruction; instruction = ""; return
            case "listtext", "pntext": flush(); state.place = .label; label = ""; return
            case "fldrslt" where isPageField: isPageField = false; state.place = .skip; return
            case "footnote", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr", "footerf":
                flush()
                outer.append((tables, segments, label, hasContent, stack.count, w, breakNext))
                (tables, segments, label, hasContent) = ([Table()], [[]], "", false)
                state.paragraph = Paragraph(); state.place = .body; return
            case "upr": return
            case "sn", "sv": state.place = .skip; state.inProperty = w == "sv"; return
            case "shpinst", "shppict", "shptxt", "nesttableprops", "sp", "ud", "pn", "shpgrp": if w == "shptxt" { flush(); state.place = .body; state.paragraph = Paragraph(); if hasContent { add("<br>", 0) } }; return
            case "pntxtb", "pntxta": state.place = .skip; return
            default:
                if RTFPage.ignored.contains(w) || optional && !RTFPage.known.contains(w) { state.place = .skip; return }
            }
        }

        switch state.place {
        case .fonts:
            switch w {
            case "f": endFont(); fontID = n ?? 0; if fonts[fontID] == nil { fonts[fontID] = ("", nil) }
            case "fcharset": let p = RTFScanner.charset(n ?? 0); if let p { fonts[fontID] = (fonts[fontID]?.name ?? "", p) }
            case "cpg": if let n, n > 0 { fonts[fontID] = (fonts[fontID]?.name ?? "", n) }
            default: break
            }
            return
        case .colors:
            switch w { case "red": color.r = min(max(n ?? 0, 0), 255); color.on = true; case "green": color.g = min(max(n ?? 0, 0), 255); color.on = true; case "blue": color.b = min(max(n ?? 0, 0), 255); color.on = true; default: break }
            return
        case .styles: if w == "s" { styleID = n ?? 0 } else if w == "outlinelevel", let n, n < 9 { levels[styleID] = n + 1 }; return
        case .picture:
            switch w {
            case "picwgoal": shot.width = points; case "pichgoal": shot.height = points
            case "picscalex": shot.scaleX = Double(min(max(n ?? 100, 1), 10_000)); case "picscaley": shot.scaleY = Double(min(max(n ?? 100, 1), 10_000))
            case "piccropl": shot.crop[0] = points; case "piccropt": shot.crop[1] = points; case "piccropr": shot.crop[2] = points; case "piccropb": shot.crop[3] = points
            default: break
            }
            return
        case .info, .skip: return
        case .title, .instruction: guard ["u", "uc", "\\", "{", "}", "~", "_"].contains(w) else { return }
        default: break
        }

        switch w {
        // Characters
        case "u":
            flush()
            guard let n else { return }
            let unit = UInt16(truncatingIfNeeded: n)
            if (0xD800...0xDBFF).contains(unit) { surrogate = unit } else if (0xDC00...0xDFFF).contains(unit) { if let s = surrogate { special(String(decoding: [s, unit], as: UTF16.self)) }; surrogate = nil } else { surrogate = nil; let keep = toSkip; toSkip = 0; if let u = UnicodeScalar(unit) { special(String(u)) }; toSkip = keep }
            toSkip = state.skip
        case "uc": state.skip = min(max(n ?? 1, 0), 100)
        case "\\", "{", "}": add(w.utf8.first ?? 0x20)
        case "~": special("\u{A0}"); case "_": special("\u{2011}"); case "-": special("\u{AD}")
        case "emdash": special("—"); case "endash": special("–"); case "bullet": special("•")
        case "lquote": special("‘"); case "rquote": special("’"); case "ldblquote": special("“"); case "rdblquote": special("”")
        case "emspace": special("\u{2003}"); case "enspace": special("\u{2002}"); case "qmspace": special("\u{2005}"); case "zwj": special("\u{200D}"); case "zwnj": special("\u{200C}")
        case "tab": flush(); if state.place == .label { label += "\t" } else if state.place == .body, !state.text.hidden { if segments.count < 500 { if !state.text.underline.isEmpty { segments[segments.count - 1].append((state.text, "", 0)) }; segments.append([]) } else { add("\t", 1) }; hasContent = true }
        case "line", "lbr": flush(); if state.place == .body { add("<br>", 0) }
        case "chdate", "chtime", "sectnum", "chftn", "chatn": break
        case "chpgn": flush(); if inMargin, state.place == .body { add(String(PageMargins.number), 1) }
        case "titlepg": if isFirstSection { hasTitlePage = true }
        case "ftnalt": break

        // Paragraphs and sections
        case "par": flush(); if state.place == .body { endParagraph() }
        case "pard": flush(); state.paragraph = Paragraph()
        case "sect":
            if hasContent { endParagraph() } else { flush() }
            settle(0); endSection(); if sectionBreaks { breakNext = true }
            isFirstSection = false
        case "page": flush(); if state.place == .body { if hasContent { endParagraph() }; settle(0); breakNext = true }
        case "column": flush(); if hasContent { endParagraph() }
        case "sectd": columns = 1; gap = 36; sectionBreaks = true; settle(0); sectionStart = tables[0].html.utf8.count
        case "sbknone", "sbkcol": sectionBreaks = false; breakNext = false
        case "sbkpage", "sbkodd", "sbkeven": sectionBreaks = true
        case "cols": columns = n ?? 1
        case "colsx": gap = points
        case "paperw": paper.w = points; measure(); case "margl": paper.left = points; measure(); case "margr": paper.right = points; measure()
        case "ql": state.paragraph.align = ""; case "qc": state.paragraph.align = "center"; case "qr": state.paragraph.align = "right"; case "qj": state.paragraph.align = "justify"
        case "li", "lin": state.paragraph.left = min(max(points, -500), 2000); case "ri", "rin": state.paragraph.right = min(max(points, -500), 2000); case "fi": state.paragraph.first = min(max(points, -2000), 2000)
        case "sb": state.paragraph.before = min(max(points, 0), 1000); case "sa": state.paragraph.after = min(max(points, 0), 1000)
        case "sbauto" where n == 1: state.paragraph.before = 14; case "saauto" where n == 1: state.paragraph.after = 14
        case "sl": state.paragraph.line = min(max(points, -1000), 1000); case "slmult": state.paragraph.isMultiple = on && n != nil
        case "rtlpar": state.paragraph.rtl = true; case "ltrpar": state.paragraph.rtl = false
        case "contextualspace": state.paragraph.tight = on
        case "keepn": state.paragraph.keep = on; case "pagebb": state.paragraph.breakBefore = on
        case "s": state.paragraph.style = n ?? 0
        case "outlinelevel": if let n, n < 9 { state.paragraph.level = n + 1 }
        case "cbpat": state.paragraph.back = n ?? 0
        case "tqr": stop.kind = "right"; case "tqc": stop.kind = "center"; case "tqdec": stop.kind = "decimal"
        case "tldot", "tlmdot": stop.leader = "dot"; case "tlhyph": stop.leader = "hyphen"; case "tlul", "tlth": stop.leader = "underscore"
        case "tx": stop.at = points - state.paragraph.left; if state.paragraph.stops.count < 100 { state.paragraph.stops.append(stop) }; stop = .init(at: 0)
        case "intbl": state.paragraph.inTable = true
        case "itap": state.paragraph.depth = min(max(n ?? 0, 0), 30)

        // Borders
        case "brdrt": side = (0, "top"); case "brdrb": side = (0, "bottom"); case "brdrl": side = (0, "left"); case "brdrr": side = (0, "right"); case "box": side = (0, "all"); case "brdrbtw", "brdrbar": side = (2, "")
        case "clbrdrt": side = (1, "top"); case "clbrdrb": side = (1, "bottom"); case "clbrdrl": side = (1, "left"); case "clbrdrr": side = (1, "right"); case "cldglu", "cldgll": side = (2, "")
        case "trbrdrt", "trbrdrb", "trbrdrl", "trbrdrr", "trbrdrh", "trbrdrv", "chbrdr", "pgbrdrt", "pgbrdrb", "pgbrdrl", "pgbrdrr": side = (2, "")
        case "brdrs", "brdrth", "brdrsh", "brdrhair", "brdrinset", "brdroutset", "brdrtriple", "brdrwavy", "brdremboss", "brdrengrave", "brdrframe", "brdrtnthsg", "brdrthtnsg": edit { $0.on = true; $0.style = "solid" }
        case "brdrdb", "brdrwavydb": edit { $0.on = true; $0.style = "double" }
        case "brdrdot": edit { $0.on = true; $0.style = "dotted" }
        case "brdrdash", "brdrdashsm", "brdrdashd", "brdrdashdd", "brdrdashdotstr": edit { $0.on = true; $0.style = "dashed" }
        case "brdrnil", "brdrnone", "brdrtbl": edit { $0.on = false }
        case "brdrw": edit { $0.width = min(max(points, 0), 20) }
        case "brdrcf": edit { $0.color = n }

        // Tables
        case "trowd":
            let d = rowLevel
            while tables.count <= d { tables.append(Table()) }
            tables[d].def = []; tables[d].next = Cell(); tables[d].left = 0; tables[d].height = 0; tables[d].align = ""; tables[d].header = false
        case "cellx": change { t in t.next.right = min(max(points, -2000), 20_000); if t.def.count < 200 { t.def.append(t.next) }; t.next = Cell() }
        case "trleft": change { $0.left = min(max(points, -2000), 5000) }
        case "trrh": change { $0.height = min(abs(points), 2000) }
        case "trqc": change { $0.align = "center" }; case "trqr": change { $0.align = "right" }
        case "trhdr": change { $0.header = true }
        case "clvmgf": change { $0.next.down = "first" }; case "clvmrg": change { $0.next.down = "more" }
        case "clmgf": change { $0.next.across = "first" }; case "clmrg": change { $0.next.across = "more" }
        case "clcbpat": change { $0.next.back = n ?? 0 }
        case "clvertalc": change { $0.next.vertical = "middle" }; case "clvertalb": change { $0.next.vertical = "bottom" }
        case "cell": if state.place == .body { endCell(1) }
        case "nestcell": if state.place == .body { endCell(max(state.paragraph.depth, 2)) }
        case "row": if state.place == .body { endRow(1) }
        case "nestrow": endRow(rowLevel)

        // Looks
        case "plain": flush(); let link = state.text.link; state.text = Text(); state.text.font = defaultFont; state.text.link = link
        case "f": flush(); state.text.font = n ?? 0
        case "deff": defaultFont = n ?? 0; state.text.font = defaultFont
        case "fs": flush(); state.text.size = min(max(Double(n ?? 24) / 2, 1), 1000)
        case "b": flush(); state.text.bold = on; case "i": flush(); state.text.italic = on
        case "strike", "striked": flush(); state.text.strike = on
        case "ul": flush(); state.text.underline = on ? "solid" : ""; case "ulnone": flush(); state.text.underline = ""
        case "uld", "uldash", "uldashd", "uldashdd", "ulth", "ulthd", "ulthdash", "ulw", "uldb", "ulwave", "ulhwave", "ululdbwave", "ulldash": flush(); state.text.underline = !on ? "" : w == "uldb" ? "double" : w.contains("wave") ? "wavy" : w.contains("dash") ? "dashed" : w == "uld" || w == "ulthd" ? "dotted" : "solid"
        case "cf": flush(); state.text.color = n ?? 0
        case "highlight", "cb", "chcbpat": flush(); state.text.back = n ?? 0
        case "super": flush(); state.text.raised = 1; case "sub": flush(); state.text.raised = -1; case "nosupersub": flush(); state.text.raised = 0
        case "up": flush(); state.text.raised = (n ?? 6) > 0 ? 1 : 0; case "dn": flush(); state.text.raised = (n ?? 6) > 0 ? -1 : 0
        case "caps": flush(); state.text.caps = on; case "scaps": flush(); state.text.small = on
        case "v", "deleted": flush(); state.text.hidden = on
        case "expndtw": flush(); state.text.spacing = min(max(points, -20), 100)

        case "ansicpg": page = n ?? 1252; case "mac": page = 10000; case "pc": page = 437; case "pca": page = 850
        case "shpleft": shape.0 = points; case "shptop": shape.1 = points; case "shpright": shapeWidth = max(points - shape.0, 0); case "shpbottom": shapeHeight = max(points - shape.1, 0)
        default: break
        }
    }
    private var stop = TabLayout.Stop(at: 0), side: (target: Int, name: String) = (2, ""), shape = (0.0, 0.0), sectionBreaks = true
    private var rowLevel: Int { max(state.paragraph.depth, 1) }
    private func measure() { width = max(paper.w - paper.left - paper.right, 72) }
    private func change(_ body: (inout Table) -> Void) { let d = rowLevel; while tables.count <= d { closeFrame(&tables[tables.count - 1]); tables.append(Table()) }; body(&tables[d]) }
    private func edit(_ body: (inout Border) -> Void) {
        if side.target == 1 { change { body(&$0.next.borders[side.name, default: Border()]) } } else if side.target == 0 {
            for s in side.name == "all" ? ["top", "bottom", "left", "right"] : [side.name] { body(&state.paragraph.borders[s, default: Border()]) }
        }
    }
}
