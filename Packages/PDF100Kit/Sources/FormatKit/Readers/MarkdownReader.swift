import Foundation

/// Markdown with the additions of GitHub: tables, task lists, strikethrough and footnotes. HTML in the text is shown as text.
public enum MarkdownReader {
    public static func read(_ data: Data, name: String) throws -> HTMLBundle { try DeepStack.run { try open(data, name: name) } }
    private static func open(_ data: Data, name: String) throws -> HTMLBundle {
        guard data.count <= 64 << 20 else { throw FormatError(.tooLarge, "\(name.isEmpty ? "The file" : name) is too long to lay out.") }
        let page = MarkdownPage()
        var lines = TextDecoding.string(data).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { MarkdownPage.untabbed(String($0)) }
        var title = ""
        // Settings at the top, between two lines of dashes.
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().prefix(500).firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }), lines[1..<end].contains(where: { $0.contains(":") }), !lines[1].isEmpty {
            for l in lines[1..<end] where l.lowercased().hasPrefix("title:") { title = l.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            lines.removeSubrange(0...end)
        }
        let body = page.page(lines)
        if title.isEmpty { title = page.firstHeading.isEmpty ? (name as NSString).deletingPathExtension : page.firstHeading }
        let css = "li.t{list-style:none;margin-inline-start:-1.4em}.t>span:first-child,.t>p>span.k{display:inline-block;width:1.4em}\ntd,th{overflow-wrap:break-word}\n.f{font-size:.85em;border-top:1px solid #d5d5da;margin-top:2em;padding-top:.6em}\n"
        return HTMLBundle(html: HTML.document(title: title, direction: HTML.direction(lines.joined(separator: " ")), css: HTML.reading + css, body: body), resources: page.files.files, title: title, notes: [TextDecoding.note(data)].compactMap { $0 })
    }
}

final class MarkdownPage {
    private(set) var firstHeading = "", files = Resources()
    private var references: [String: (url: String, title: String)] = [:], notes: [String: [String]] = [:], used: [String] = []

    /// Tabs count up to the next multiple of four.
    static func untabbed(_ s: String) -> String {
        guard s.contains("\t") else { return s }
        var out = "", n = 0
        for c in s { if c == "\t" { let k = 4 - n % 4; out += String(repeating: " ", count: k); n += k } else { out.append(c); n += 1 } }
        return out
    }
    private static func indent(_ s: String) -> Int { s.utf8.prefix { $0 == 32 }.count }
    private static func isBlank(_ s: String) -> Bool { s.utf8.allSatisfy { $0 == 32 || $0 == 9 } }
    private static func drop(_ s: String, _ n: Int) -> String { String(s.dropFirst(min(n, indent(s)))) }

    func page(_ lines: [String]) -> String {
        var body = blocks(define(lines), 0, tight: false)
        if !used.isEmpty {
            body += "<div class=\"f\"><ol>"
            var i = 0
            while i < used.count, i < 10_000 { body += "<li>" + blocks(notes[used[i]] ?? [], 1, tight: true) + "</li>"; i += 1 }
            body += "</ol></div>"
        }
        return body
    }

    private static func key(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
    /// Takes link targets and footnotes out of the text.
    private func define(_ lines: [String]) -> [String] {
        var out: [String] = [], fence = "", i = 0, free = true
        while i < lines.count {
            let l = lines[i], t = l.trimmingCharacters(in: .whitespaces)
            if !fence.isEmpty { if t.hasPrefix(fence), t.allSatisfy({ $0 == fence.first }) { fence = ""; free = true }; out.append(l); i += 1; continue }
            if t.hasPrefix("```") || t.hasPrefix("~~~"), MarkdownPage.indent(l) < 4 { fence = String(t.prefix { $0 == t.first }); out.append(l); i += 1; continue }
            if MarkdownPage.indent(l) < 4, t.hasPrefix("["), let close = t.range(of: "]:"), !t[..<close.lowerBound].dropFirst().contains("["), t[..<close.lowerBound].last != "\\" {
                let key = MarkdownPage.key(String(t[t.index(after: t.startIndex)..<close.lowerBound]))
                var rest = t[close.upperBound...].trimmingCharacters(in: .whitespaces)
                if key.hasPrefix("^"), key.count > 1 {
                    var body = [rest]
                    i += 1
                    while i < lines.count, MarkdownPage.indent(lines[i]) >= 2 || MarkdownPage.isBlank(lines[i]) && i + 1 < lines.count && MarkdownPage.indent(lines[i + 1]) >= 4 { body.append(MarkdownPage.drop(lines[i], 4)); i += 1 }
                    notes[String(key.dropFirst())] = body
                    continue
                }
                var next = i + 1
                // The address and the title can each have a line of their own.
                if rest.isEmpty, next < lines.count { rest = lines[next].trimmingCharacters(in: .whitespaces); next += 1 }
                if free, !key.isEmpty, !rest.isEmpty, var parts = MarkdownPage.target(rest) {
                    if parts.title.isEmpty, next < lines.count {
                        let more = lines[next].trimmingCharacters(in: .whitespaces)
                        if let q = more.first, "\"'(".contains(q), let both = MarkdownPage.target(rest + " " + more) { parts = both; next += 1 }
                    }
                    if references[key] == nil { references[key] = parts }
                    i = next
                    continue
                }
            }
            out.append(l); i += 1
            free = MarkdownPage.isBlank(l) || MarkdownPage.heading(l) != nil || MarkdownPage.isRule(l)
        }
        return out
    }
    /// An address and the title that may follow. Nil if there is anything else.
    private static func target(_ s: String) -> (url: String, title: String)? {
        let c = Array(s)
        var i = 0, url = ""
        if c.first == "<" {
            i = 1
            while i < c.count, c[i] != ">" { if c[i] == "\n" || c[i] == "<" { return nil }; if c[i] == "\\", i + 1 < c.count { i += 1 }; url.append(c[i]); i += 1 }
            guard i < c.count else { return nil }
            i += 1
        } else {
            var level = 0
            while i < c.count, !c[i].isWhitespace {
                if c[i] == "\\", i + 1 < c.count, c[i + 1].isASCII, c[i + 1].isPunctuation || c[i + 1].isSymbol { i += 1 } else if c[i] == "(" { level += 1 } else if c[i] == ")" { level -= 1; if level < 0 { return nil } }
                url.append(c[i]); i += 1
            }
            guard level == 0 else { return nil }
        }
        let rest = String(c[i...])
        let title = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return (Entities.decode(url), "") }
        guard rest.first?.isWhitespace == true, title.count > 1, let a = title.first, let z = title.last, a == "\"" && z == a || a == "'" && z == a || a == "(" && z == ")" else { return nil }
        var escaped = false
        for ch in title.dropFirst().dropLast() { if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == z { return nil } }
        return escaped ? nil : (Entities.decode(url), String(title.dropFirst().dropLast()))
    }

    // MARK: Blocks

    private struct Marker { var width: Int, ordered: Bool, sign: Character, start: Int, rest: String }
    private static func marker(_ l: String) -> Marker? {
        let n = indent(l), s = l.dropFirst(n)
        guard n < 4, let c = s.first else { return nil }
        var length = 1, start = 1, sign = c, ordered = false
        if !"-+*".contains(c) {
            let digits = s.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, digits.count < 10, let v = Int(digits), let e = s.dropFirst(digits.count).first, e == "." || e == ")" else { return nil }
            length = digits.count + 1; start = v; sign = e; ordered = true
        }
        let after = String(s.dropFirst(length)), gap = indent(after)
        guard after.isEmpty || gap > 0 else { return nil }
        // More than four spaces belong to code within the item.
        let inner = after.isEmpty || isBlank(after) || gap > 4 ? 1 : gap
        return Marker(width: n + length + inner, ordered: ordered, sign: sign, start: start, rest: String(after.dropFirst(inner)))
    }
    private static func isRule(_ l: String) -> Bool {
        let t = l.filter { $0 != " " }
        return indent(l) < 4 && t.count > 2 && ["*", "-", "_"].contains(t.first) && t.allSatisfy { $0 == t.first }
    }
    private static func heading(_ l: String) -> (Int, String)? {
        guard indent(l) < 4 else { return nil }
        let s = l.trimmingCharacters(in: .whitespaces), n = s.prefix { $0 == "#" }.count
        guard n > 0, n < 7, s.count == n || s.dropFirst(n).first == " " else { return nil }
        var t = s.dropFirst(n).trimmingCharacters(in: .whitespaces)
        let tail = t.reversed().prefix { $0 == "#" }.count
        if tail > 0, tail == t.count || t.dropLast(tail).last == " " { t = t.dropLast(tail).trimmingCharacters(in: .whitespaces) }
        return (n, t)
    }
    private static func fence(_ l: String) -> (sign: Character, count: Int, info: String, indent: Int)? {
        let n = indent(l), s = l.dropFirst(n)
        guard n < 4, let c = s.first, c == "`" || c == "~" else { return nil }
        let count = s.prefix { $0 == c }.count, info = s.dropFirst(count).trimmingCharacters(in: .whitespaces)
        return count > 2 && !(c == "`" && info.contains("`")) ? (c, count, info, n) : nil
    }
    private static func cells(_ l: String) -> [String] {
        var out: [String] = [], now = "", escaped = false, code = false
        for c in l.trimmingCharacters(in: .whitespaces) {
            if escaped { if c != "|" { now.append("\\") }; now.append(c); escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if c == "`" { code.toggle() }
            if c == "|", !code { out.append(now); now = "" } else { now.append(c) }
        }
        if escaped { now.append("\\") }
        out.append(now)
        if out.count > 1, isBlank(out[0]) { out.removeFirst() }
        if out.count > 1, let l = out.last, isBlank(l) { out.removeLast() }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    private static func aligns(_ l: String) -> [String]? {
        guard l.contains("-"), l.contains("|") || l.contains(":"), indent(l) < 4 else { return nil }
        let c = cells(l)
        guard c.allSatisfy({ s in let core = s.drop { $0 == ":" }; let bar = core.last == ":" ? core.dropLast() : core; return !bar.isEmpty && bar.allSatisfy { $0 == "-" } && s.filter { $0 == ":" }.count < 3 }) else { return nil }
        return c.map { $0.hasPrefix(":") && $0.hasSuffix(":") ? "center" : $0.hasSuffix(":") ? "right" : $0.hasPrefix(":") ? "left" : "" }
    }
    private static func interrupts(_ l: String) -> Bool {
        if isBlank(l) || isRule(l) || heading(l) != nil || fence(l) != nil { return true }
        if indent(l) < 4, l.dropFirst(indent(l)).first == ">" { return true }
        if let m = marker(l) { return !m.rest.isEmpty && (!m.ordered || m.start == 1) }
        return false
    }

    /// Whether a line leaves a paragraph open, so that the next one can go on without the signs in front.
    private static func opensText(_ line: String, _ before: Bool) -> Bool {
        var l = line, inside = false
        for _ in 0..<40 {
            let n = indent(l)
            if n < 4, l.dropFirst(n).first == ">" { let t = l.dropFirst(n + 1); l = String(t.first == " " ? t.dropFirst() : t); inside = true; continue }
            if !isRule(l), let m = marker(l) { l = m.rest; inside = true; continue }
            break
        }
        return !isBlank(l) && !interrupts(l) && (indent(l) < 4 || before && !inside)
    }

    private func blocks(_ lines: [String], _ depth: Int, tight: Bool) -> String {
        let p = parse(lines, depth)
        return MarkdownPage.write(p.parts, tight: tight)
    }
    private static func write(_ parts: [(isText: Bool, html: String)], tight: Bool) -> String { parts.map { $0.isText ? tight ? $0.html + "\n" : "<p>\($0.html)</p>\n" : $0.html }.joined() }

    /// The blocks of some lines, and whether an empty line lies between any of them.
    private func parse(_ lines: [String], _ depth: Int) -> (parts: [(isText: Bool, html: String)], loose: Bool) {
        guard depth < 40 else { return ([(true, HTML.escape(lines.joined(separator: " ")))], false) }
        var parts: [(isText: Bool, html: String)] = [], loose = false, i = 0
        var out: String { get { "" } set { parts.append((false, newValue)) } }
        while i < lines.count {
            let l = lines[i], n = MarkdownPage.indent(l)
            if MarkdownPage.isBlank(l) { i += 1; continue }
            if i > 0, !parts.isEmpty, MarkdownPage.isBlank(lines[i - 1]) { loose = true }
            if n >= 4 {
                var code: [String] = []
                while i < lines.count, MarkdownPage.indent(lines[i]) >= 4 || MarkdownPage.isBlank(lines[i]) { code.append(String(lines[i].dropFirst(4))); i += 1 }
                while let last = code.last, MarkdownPage.isBlank(last) { code.removeLast() }
                out += "<pre><code>\(HTML.escape(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }
            if let f = MarkdownPage.fence(l) {
                var code: [String] = []
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if MarkdownPage.indent(lines[i]) < 4, t.count >= f.count, t.allSatisfy({ $0 == f.sign }) { i += 1; break }
                    code.append(MarkdownPage.drop(lines[i], f.indent)); i += 1
                }
                out += "<pre><code>\(HTML.escape(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }
            if let (level, text) = MarkdownPage.heading(l) { out += title(level, text); i += 1; continue }
            if MarkdownPage.isRule(l) { out += "<hr>\n"; i += 1; continue }
            if l.dropFirst(n).first == ">" {
                var inner: [String] = [], isText = false
                while i < lines.count {
                    let k = MarkdownPage.indent(lines[i]), s = lines[i].dropFirst(k)
                    if k < 4, s.first == ">" { let t = s.dropFirst(), line = String(t.first == " " ? t.dropFirst() : t); inner.append(line); isText = MarkdownPage.opensText(line, isText) } else if isText, !MarkdownPage.interrupts(lines[i]) { inner.append("    " + lines[i].trimmingCharacters(in: .whitespaces)) } else { break }
                    i += 1
                }
                out += "<blockquote>\(blocks(inner, depth + 1, tight: false))</blockquote>\n"
                continue
            }
            if let m = MarkdownPage.marker(l) { out += list(lines, &i, m, depth); continue }
            if l.hasPrefix("<!--") {
                // Notes to oneself aren't part of the text.
                while i < lines.count, !lines[i].contains("-->") { i += 1 }
                if i < lines.count, let e = lines[i].range(of: "-->") { let rest = String(lines[i][e.upperBound...]); i += 1; if !MarkdownPage.isBlank(rest) { out += "<p>\(inline(rest, 0))</p>\n" } }
                continue
            }
            if i + 1 < lines.count, l.contains("|"), let a = MarkdownPage.aligns(lines[i + 1]) {
                let head = MarkdownPage.cells(l)
                if head.count == a.count {
                    func style(_ k: Int) -> String { a[k].isEmpty ? "" : " style=\"text-align:\(a[k])\"" }
                    out += "<table><thead><tr>" + head.enumerated().map { "<th\(style($0.offset))>\(inline($0.element, 0))</th>" }.joined() + "</tr></thead><tbody>"
                    i += 2
                    while i < lines.count, !MarkdownPage.isBlank(lines[i]), lines[i].contains("|") || !MarkdownPage.interrupts(lines[i]) {
                        let c = MarkdownPage.cells(lines[i])
                        out += "<tr>" + a.indices.map { "<td\(style($0))>\($0 < c.count ? inline(c[$0], 0) : "")</td>" }.joined() + "</tr>"
                        i += 1
                    }
                    out += "</tbody></table>\n"
                    continue
                }
            }
            var text = [l.trimmingCharacters(in: CharacterSet(charactersIn: " "))], level = 0
            text[0] = String(l.dropFirst(n))
            i += 1
            while i < lines.count {
                let t = lines[i].trimmingCharacters(in: .whitespaces)
                if MarkdownPage.indent(lines[i]) < 4, !t.isEmpty, t.allSatisfy({ $0 == "=" }) || t.allSatisfy({ $0 == "-" }) { level = t.first == "=" ? 1 : 2; i += 1; break }
                if MarkdownPage.interrupts(lines[i]) || i + 1 < lines.count && lines[i].contains("|") && MarkdownPage.aligns(lines[i + 1]).map({ $0.count == MarkdownPage.cells(lines[i]).count }) == true { break }
                text.append(String(lines[i].drop { $0 == " " })); i += 1
            }
            if level > 0 { out += title(level, text.joined(separator: "\n").trimmingCharacters(in: .whitespaces)); continue }
            let body = inline(text.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), 0)
            parts.append((true, body))
        }
        return (parts, loose)
    }
    private func title(_ level: Int, _ text: String) -> String {
        let html = inline(text, 0)
        if firstHeading.isEmpty { firstHeading = Entities.plain(html) }
        return "<h\(level)>\(html)</h\(level)>\n"
    }

    private func list(_ lines: [String], _ i: inout Int, _ first: Marker, _ depth: Int) -> String {
        var items: [[String]] = [], loose = false, blank = false
        while i < lines.count, let m = MarkdownPage.marker(lines[i]), m.ordered == first.ordered, m.sign == first.sign, !MarkdownPage.isRule(lines[i]) {
            if blank { loose = true }
            var item = [m.rest], text = MarkdownPage.opensText(m.rest, false)
            i += 1
            blank = false
            while i < lines.count {
                let l = lines[i]
                if MarkdownPage.isBlank(l) {
                    blank = true; text = false; i += 1
                    // An item can begin with one empty line at most.
                    if item.count == 1, item[0].isEmpty { break }
                    item.append("")
                } else if MarkdownPage.indent(l) >= m.width {
                    let inner = String(l.dropFirst(m.width))
                    item.append(inner); blank = false; text = MarkdownPage.opensText(inner, text); i += 1
                } else if !blank, text, !MarkdownPage.interrupts(l), MarkdownPage.marker(l) == nil { item.append("    " + l.trimmingCharacters(in: .whitespaces)); i += 1 } else { break }
            }
            while item.count > 1, let last = item.last, last.isEmpty { item.removeLast() }
            items.append(item)
        }
        if items.isEmpty { i += 1; return "" }
        var boxes: [String] = []
        let parsed = items.map { item -> [(isText: Bool, html: String)] in
            var item = item
            let t = item[0]
            if t.hasPrefix("[ ] ") || t.lowercased().hasPrefix("[x] ") { boxes.append(t.hasPrefix("[ ]") ? "\u{2610}" : "\u{2611}"); item[0] = String(t.dropFirst(4)) } else { boxes.append("") }
            let p = parse(item, depth + 1)
            if p.loose { loose = true }
            return p.parts
        }
        var out = first.ordered ? first.start == 1 ? "<ol>" : "<ol start=\"\(first.start)\">" : "<ul>"
        for (p, box) in zip(parsed, boxes) {
            var html = MarkdownPage.write(p, tight: !loose)
            if !box.isEmpty { html = html.hasPrefix("<p>") ? "<p><span class=\"k\">\(box)</span>" + html.dropFirst(3) : "<span>\(box)</span>" + html }
            out += "<li\(box.isEmpty ? "" : " class=\"t\"")>\(html.hasSuffix("\n") ? String(html.dropLast()) : html)</li>\n"
        }
        return out + (first.ordered ? "</ol>\n" : "</ul>\n")
    }

    // MARK: Inline

    private struct Mark { var sign: Character, count: Int, opens: Bool, closes: Bool, original: Int; var before = "", after = "" }
    private enum Part { case html(String), mark(Mark) }

    func inline(_ s: String, _ depth: Int) -> String {
        let c = Array(s)
        guard depth < 20 else { return HTML.escape(s) }
        var parts: [Part] = [], text = "", i = 0
        // Brackets that belong together, found once for the whole text.
        var pairs: [Int: Int] = [:], open: [Int] = []
        var ticks: [Int: [Int]] = [:], j = 0
        while j < c.count { if c[j] == "`" { let k = c[j...].prefix { $0 == "`" }.count; ticks[k, default: []].append(j); j += k } else { j += 1 } }
        func codeEnd(_ at: Int, _ k: Int) -> Int? {
            guard let l = ticks[k] else { return nil }
            var a = 0, b = l.count
            while a < b { let m = (a + b) / 2; if l[m] < at { a = m + 1 } else { b = m } }
            return a < l.count ? l[a] : nil
        }
        j = 0
        while j < c.count {
            switch c[j] {
            case "\\": j += 1
            case "`": let k = c[j...].prefix { $0 == "`" }.count; if let e = codeEnd(j + k, k) { j = e + k - 1 } else { j += k - 1 }
            case "[": open.append(j)
            case "]": if let o = open.popLast() { pairs[o] = j }
            default: break
            }
            j += 1
        }
        var found: [Int: (url: String, end: Int)?] = [:]
        // Thousands of brackets that never close would otherwise be searched again and again.
        var budget = 200_000 + 20 * c.count
        func name(_ a: Int, _ b: Int) -> String? { b - a < 1000 ? MarkdownPage.key(String(c[a..<b])) : nil }
        /// Where the brackets at a place lead to, and where the link ends.
        func resolve(_ at: Int) -> (url: String, end: Int)? {
            if let known = found[at] { return known }
            var out: (url: String, end: Int)?
            defer { found[at] = .some(out) }
            guard let e = pairs[at] else { return nil }
            let next = e + 1
            if budget > 0, next < c.count, c[next] == "(" {
                // Up to the matching parenthesis, which quotes and angle brackets can hide.
                var k = next + 1, level = 1, quote: Character?
                while k < c.count, c[k].isWhitespace { k += 1 }
                if k < c.count, c[k] == "<" { while k < c.count, c[k] != ">", c[k] != "\n" { k += c[k] == "\\" ? 2 : 1 } }
                while k < c.count, k - next < 1 << 16 {
                    if c[k] == "\\" { k += 2; continue }
                    if let q = quote { if c[k] == q { quote = nil } } else if c[k] == "\"" || c[k] == "'", c[k - 1].isWhitespace { quote = c[k] } else if c[k] == "(" { level += 1 } else if c[k] == ")" { level -= 1; if level == 0 { break } }
                    k += 1
                }
                budget -= k - next
                if k < c.count, level == 0, let t = MarkdownPage.target(String(c[(next + 1)..<k]).trimmingCharacters(in: .whitespacesAndNewlines)) { out = (t.url, k + 1); return out }
            }
            if next < c.count, c[next] == "[", let e2 = pairs[next], e2 > next + 1 { out = name(next + 1, e2).flatMap { references[$0] }.map { ($0.url, e2 + 1) }; return out }
            let isEmpty = next + 1 < c.count && c[next] == "[" && c[next + 1] == "]"
            out = name(at + 1, e).flatMap { references[$0] }.map { ($0.url, isEmpty ? next + 2 : next) }
            return out
        }
        // How many links start before each place. A link can't hold another one.
        var starts: [Int]?
        func hasLink(_ a: Int, _ b: Int) -> Bool {
            if starts == nil {
                var n = 0, list = [0]
                for k in c.indices { if c[k] == "[", k == 0 || c[k - 1] != "!", resolve(k) != nil { n += 1 }; list.append(n) }
                starts = list
            }
            return starts.map { $0[b] > $0[a] } ?? false
        }
        func flush() { if !text.isEmpty { parts.append(.html(HTML.escape(text))); text = "" } }
        func put(_ h: String) { flush(); parts.append(.html(h)) }
        while i < c.count {
            let ch = c[i]
            switch ch {
            case "\\":
                if i + 1 < c.count, c[i + 1] == "\n" { put("<br>"); i += 2 } else if i + 1 < c.count, c[i + 1].isASCII, c[i + 1].isPunctuation || c[i + 1].isSymbol { text.append(c[i + 1]); i += 2 } else { text.append(ch); i += 1 }
            case "\n":
                if text.hasSuffix("  ") { while text.hasSuffix(" ") { text.removeLast() }; put("<br>") } else { while text.hasSuffix(" ") { text.removeLast() }; text.append("\n") }
                i += 1
            case "`":
                let k = c[i...].prefix { $0 == "`" }.count
                guard let e = codeEnd(i + k, k) else { text += String(c[i..<(i + k)]); i += k; break }
                var code = String(c[(i + k)..<e]).replacingOccurrences(of: "\n", with: " ")
                if code.count > 2, code.hasPrefix(" "), code.hasSuffix(" "), !MarkdownPage.isBlank(code) { code = String(code.dropFirst().dropLast()) }
                put("<code>\(HTML.escape(code))</code>"); i = e + k
            case "&":
                if let e = c[i...].prefix(34).firstIndex(of: ";"), e > i + 1, let u = Entities.character(String(c[(i + 1)..<e])) { text += u; i = e + 1 } else { text.append(ch); i += 1 }
            case "<":
                guard let e = c[i...].prefix(2100).firstIndex(of: ">") else { text.append(ch); i += 1; break }
                let inner = String(c[(i + 1)..<e]), low = inner.lowercased().replacingOccurrences(of: " ", with: "")
                if ["br", "br/"].contains(low) { put("<br>"); i = e + 1; if i < c.count, c[i] == "\n" { i += 1 } } else if inner.hasPrefix("!--") {
                    if let close = String(c[i...]).range(of: "-->") { i += String(c[i...]).distance(from: String(c[i...]).startIndex, to: close.upperBound) } else { text.append(ch); i += 1 }
                } else if !inner.contains(where: { $0.isWhitespace || $0 == "<" }), inner.contains(":") || inner.contains("@"), !inner.contains("\\") || inner.contains(":"), let url = HTML.link(inner.contains(":") ? inner : "mailto:" + inner) { put("<a href=\"\(HTML.escape(url))\">\(HTML.escape(inner))</a>"); i = e + 1 } else if let colon = inner.firstIndex(of: ":"), inner[..<colon].count > 1, inner[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }), !inner.contains(where: { $0.isWhitespace || $0 == "<" }) { put(HTML.escape(inner)); i = e + 1 } else if let f = inner.drop(while: { $0 == "/" }).first, f.isASCII, f.isLetter, !inner.contains("<") {
                    // A tag is shown as it is.
                    put(HTML.escape(String(c[i...e]))); i = e + 1
                } else { text.append(ch); i += 1 }
            case "!" where i + 1 < c.count && c[i + 1] == "[", "[":
                let isImage = ch == "!", at = isImage ? i + 1 : i
                guard let e = pairs[at] else { text.append(ch); i += 1; break }
                if !isImage, c[at + 1] == "^", e - at < 1000, case let label = String(c[(at + 1)..<e]), notes[String(label.dropFirst()).lowercased()] != nil {
                    let key = String(label.dropFirst()).lowercased()
                    if !used.contains(key) { used.append(key) }
                    put("<sup>\((used.firstIndex(of: key) ?? 0) + 1)</sup>"); i = e + 1; break
                }
                guard let t = resolve(at), isImage || !hasLink(at + 1, e) else { text.append(ch); i += 1; break }
                let label = String(c[(at + 1)..<e])
                if isImage { put(image(t.url, Entities.plain(inline(label, depth + 1)))) } else if let safe = HTML.link(t.url) { put("<a href=\"\(HTML.escape(safe))\">\(inline(label, depth + 1))</a>") } else { put(inline(label, depth + 1)) }
                i = t.end
            case "*", "_", "~":
                let k = c[i...].prefix { $0 == ch }.count, before = i > 0 ? c[i - 1] : " ", after = i + k < c.count ? c[i + k] : " "
                if ch == "~", k > 2 { text += String(repeating: ch, count: k); i += k; break }
                func isPunctuation(_ x: Character) -> Bool { x.isPunctuation || x.isSymbol }
                let left = !after.isWhitespace && (!isPunctuation(after) || before.isWhitespace || isPunctuation(before)), right = !before.isWhitespace && (!isPunctuation(before) || after.isWhitespace || isPunctuation(after))
                flush()
                parts.append(.mark(.init(sign: ch, count: k, opens: ch == "_" ? left && (!right || isPunctuation(before)) : left, closes: ch == "_" ? right && (!left || isPunctuation(after)) : right, original: k)))
                i += k
            case "h", "w":
                // Addresses without brackets.
                let rest = c[i...].prefix(8), head = String(rest)
                guard head.hasPrefix("http://") || head.hasPrefix("https://") || head.hasPrefix("www."), i == 0 || !(c[i - 1].isLetter || c[i - 1].isNumber) else { text.append(ch); i += 1; break }
                var url = String(c[i...].prefix(2100).prefix { !$0.isWhitespace && $0 != "<" })
                while let l = url.last, "?!.,:*_~'\"".contains(l) || l == ")" && url.filter({ $0 == ")" }).count > url.filter({ $0 == "(" }).count { url.removeLast() }
                if url.count > 8, let safe = HTML.link(url.hasPrefix("www.") ? "https://" + url : url) { put("<a href=\"\(HTML.escape(safe))\">\(HTML.escape(url))</a>"); i += url.count } else { text.append(ch); i += 1 }
            default: text.append(ch); i += 1
            }
        }
        flush()
        return emphasize(parts)
    }

    /// Pairs up the stars and lines, as CommonMark describes.
    private func emphasize(_ list: [Part]) -> String {
        var parts = list
        var marks = parts.indices.filter { if case .mark = parts[$0] { return true }; return false }
        func get(_ i: Int) -> Mark { if case .mark(let m) = parts[i] { return m }; return Mark(sign: " ", count: 0, opens: false, closes: false, original: 0) }
        var c = 0, bottom: [String: Int] = [:]
        while c < marks.count {
            var m = get(marks[c])
            guard m.closes, m.count > 0 else { c += 1; continue }
            let key = "\(m.sign)\(m.original % 3)\(m.opens)"
            var o = c - 1, found = false
            while o >= bottom[key, default: 0] {
                let p = get(marks[o])
                if p.sign == m.sign, p.opens, p.count > 0, m.sign == "~" ? p.count == m.count : !((p.closes || m.opens) && (p.original + m.original) % 3 == 0 && (p.original % 3 != 0 || m.original % 3 != 0)) { found = true; break }
                o -= 1
            }
            guard found else { bottom[key] = c; c += 1; continue }
            var p = get(marks[o])
            let use = m.sign == "~" ? m.count : p.count > 1 && m.count > 1 ? 2 : 1, tag = m.sign == "~" ? "del" : use == 2 ? "strong" : "em"
            p.count -= use; m.count -= use
            p.after = "<\(tag)>" + p.after; m.before += "</\(tag)>"
            parts[marks[o]] = .mark(p); parts[marks[c]] = .mark(m)
            // What lies between can't pair with anything outside anymore.
            if c - o > 1 { marks.removeSubrange((o + 1)..<c); c = o + 1; bottom = bottom.mapValues { min($0, o + 1) } }
        }
        return parts.map { switch $0 { case .html(let h): return h; case .mark(let m): return m.before + HTML.escape(String(repeating: m.sign, count: m.count)) + m.after } }.joined()
    }

    /// Pictures inside the text can be shown. Others are only an address.
    private func image(_ url: String, _ label: String) -> String {
        if url.hasPrefix("data:"), let comma = url.firstIndex(of: ","), url[..<comma].contains("base64"), let path = files.add(url, { Data(base64Encoded: String(url[url.index(after: comma)...]).removingPercentEncoding ?? "", options: .ignoreUnknownCharacters) }) { return "<img src=\"\(path)\" alt=\"\(HTML.escape(label))\">" }
        let shown = label.isEmpty ? url.hasPrefix("data:") ? "Picture" : url : label
        if let safe = HTML.link(url) { return "<a href=\"\(HTML.escape(safe))\">\(HTML.escape(shown))</a>" }
        return "[\(HTML.escape(shown))]"
    }
}
