import Foundation

/// Rewrites the HTML of books and mails: scripts and anything that would load from outside are gone, every tag is closed,
/// and addresses, names and styles are changed to fit the page they become part of.
struct HTMLCleaner {
    /// Where a picture is stored. Nil leaves it out.
    var picture: (String) -> String? = { _ in nil }
    /// Turns the address of a link into one for the page. Nil keeps only the text.
    var link: (String) -> String? = HTML.link
    /// Put before every name, so that two chapters can use the same one.
    var idPrefix = ""
    /// Names that styles refer to. They are kept as an extra attribute.
    var styledNames: Set<String> = []
    /// Whether `<div/>` is a whole element, as in XHTML.
    var isXML = false

    /// What the head and the style elements say.
    private(set) var styles: [String] = [], styleLinks: [String] = [], title = "", viewport = "", base = ""
    private(set) var bodyAttributes: [(name: String, value: String)] = [], language = ""

    private static let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr", "basefont", "bgsound", "frame", "keygen", "image"]
    /// Left out with everything inside.
    private static let dropped: Set<String> = ["script", "iframe", "applet", "audio", "video", "template", "noembed", "noframes", "canvas", "dialog"]
    /// Only the tag is left out.
    private static let unwrapped: Set<String> = ["html", "head", "body", "object", "embed", "param", "source", "track", "meta", "base", "link", "form", "noscript", "frame", "frameset", "marquee", "blink", "portal", "slot", "keygen", "bgsound", "basefont", "plaintext", "xml", "switch", "case", "default", "foreignobject"]
    private static let raw: Set<String> = ["script", "style", "iframe", "noembed", "noframes", "textarea", "title", "xmp"]
    private static let blocks: Set<String> = ["address", "article", "aside", "blockquote", "center", "details", "div", "dl", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "main", "menu", "nav", "ol", "p", "pre", "section", "table", "ul"]
    /// An end tag that may be missing: what closes it and how far to look.
    private static func implied(_ name: String) -> (closes: Set<String>, until: Set<String>)? {
        switch name {
        case "li": return (["li"], ["ul", "ol", "menu", "table"])
        case "dt", "dd": return (["dt", "dd"], ["dl", "table"])
        case "td", "th": return (["td", "th"], ["tr", "table"])
        case "tr": return (["tr", "td", "th", "caption", "colgroup"], ["table", "tbody", "thead", "tfoot"])
        case "tbody", "thead", "tfoot": return (["tbody", "thead", "tfoot", "tr", "td", "th", "caption", "colgroup"], ["table"])
        case "option", "optgroup": return (["option"], ["select"])
        default: return blocks.contains(name) ? (["p"], ["td", "th", "table", "li", "div", "blockquote", "button", "object", "svg", "figure", "section"]) : nil
        }
    }

    init() {}

    mutating func clean(_ html: String) -> String {
        let b = Array(html.utf8)
        var out: [UInt8] = [], stack: [String] = [], at = 0, skipped = "", skipDepth = 0
        var inHead = false
        out.reserveCapacity(b.count)
        func isSpace(_ x: UInt8) -> Bool { x == 32 || x >= 9 && x <= 13 }
        func pop(to index: Int) { while stack.count > index { out += "</\(stack.removeLast())>".utf8 } }
        func find(_ s: String, from: Int, ignoringCase: Bool = false) -> Int? {
            let p = Array(s.utf8)
            guard let first = p.first else { return nil }
            var i = from
            while i + p.count <= b.count {
                if b[i] == first || ignoringCase {
                    var k = 0
                    while k < p.count, b[i + k] == p[k] || ignoringCase && b[i + k] | 32 == p[k] | 32 { k += 1 }
                    if k == p.count { return i }
                }
                i += 1
            }
            return nil
        }
        func put(_ s: String) { if skipped.isEmpty { out += HTML.escape(s).utf8 } }
        while at < b.count {
            guard b[at] == UInt8(ascii: "<") else {
                let end = b[at...].firstIndex(of: UInt8(ascii: "<")) ?? b.count
                if skipped.isEmpty, !(inHead && b[at..<end].allSatisfy(isSpace)) { put(Entities.decode(String(decoding: b[at..<end], as: UTF8.self))) }
                at = end; continue
            }
            let next = at + 1 < b.count ? b[at + 1] : 0
            if next == UInt8(ascii: "!") {
                if b[at...].starts(with: Array("<![CDATA[".utf8)) {
                    let end = find("]]>", from: at) ?? b.count
                    if isXML { put(String(decoding: b[(at + 9)..<max(at + 9, end)], as: UTF8.self)) }
                    at = min(end + 3, b.count)
                } else if b[at...].starts(with: Array("<!--".utf8)) {
                    // Outlook hides parts that it draws itself behind conditions inside comments.
                    at = find("-->", from: at + 4).map { $0 + 3 } ?? b.count
                } else { at = declarationEnd(b, at) }
                continue
            }
            if next == UInt8(ascii: "?") { at = (b[at...].firstIndex(of: UInt8(ascii: ">")) ?? b.count - 1) + 1; continue }
            let isEnd = next == UInt8(ascii: "/"), start = at + (isEnd ? 2 : 1)
            guard start < b.count, b[start] | 32 >= 97, b[start] | 32 <= 122 else {
                if isEnd { at = (b[at...].firstIndex(of: UInt8(ascii: ">")) ?? b.count - 1) + 1 } else { put("<"); at += 1 }
                continue
            }
            var i = start
            while i < b.count, !isSpace(b[i]), b[i] != UInt8(ascii: ">"), b[i] != UInt8(ascii: "/") { i += 1 }
            var tag = String(decoding: b[start..<i], as: UTF8.self)
            if let colon = tag.firstIndex(of: ":") {
                let p = tag[..<colon].lowercased()
                tag = ["html", "h", "xhtml", "svg", "m", "mml", "math", "ops", "epub"].contains(p) ? String(tag[tag.index(after: colon)...]) : tag
            }
            let name = tag.lowercased()
            var attributes: [(name: String, value: String)] = [], closed = false
            while i < b.count {
                while i < b.count, isSpace(b[i]) { i += 1 }
                guard i < b.count else { break }
                if b[i] == UInt8(ascii: ">") { i += 1; break }
                if b[i] == UInt8(ascii: "/") { i += 1; closed = i < b.count && b[i] == UInt8(ascii: ">"); continue }
                let from = i
                while i < b.count, !isSpace(b[i]), b[i] != UInt8(ascii: "="), b[i] != UInt8(ascii: ">"), b[i] != UInt8(ascii: "/") || i == from { i += 1 }
                let key = String(decoding: b[from..<i], as: UTF8.self)
                while i < b.count, isSpace(b[i]) { i += 1 }
                var value = ""
                if i < b.count, b[i] == UInt8(ascii: "=") {
                    i += 1
                    while i < b.count, isSpace(b[i]) { i += 1 }
                    if i < b.count, b[i] == UInt8(ascii: "\"") || b[i] == UInt8(ascii: "'") {
                        let end = b[(i + 1)...].firstIndex(of: b[i]) ?? b.count
                        value = String(decoding: b[(i + 1)..<max(i + 1, end)], as: UTF8.self); i = min(end + 1, b.count)
                    } else {
                        let from = i
                        while i < b.count, !isSpace(b[i]), b[i] != UInt8(ascii: ">") { i += 1 }
                        value = String(decoding: b[from..<i], as: UTF8.self)
                    }
                } else if i == from { i += 1 }
                if attributes.count < 200 { attributes.append((key, Entities.decode(value))) }
            }
            at = i

            if !skipped.isEmpty {
                if name == skipped, !closed { skipDepth += isEnd ? -1 : 1; if skipDepth == 0 { skipped = "" } }
                continue
            }
            if isEnd {
                if name == "head" { inHead = false }
                if name == "p", !stack.contains("p") { continue }
                // A cell isn't left by an end tag of something around the table.
                let floor = (stack.lastIndex { $0 == "td" || $0 == "th" }).map { ["td", "th", "tr", "tbody", "thead", "tfoot", "table"].contains(name) ? 0 : $0 } ?? 0
                if let k = stack.lastIndex(where: { $0.lowercased() == name }), k >= floor { pop(to: k) }
                continue
            }
            func value(_ key: String) -> String? { attributes.first { $0.name.lowercased() == key }?.value }
            if HTMLCleaner.raw.contains(name), !closed {
                let end = find("</" + name, from: at, ignoringCase: true) ?? b.count
                let inner = String(decoding: b[at..<end], as: UTF8.self)
                at = (b[min(end, b.count)...].firstIndex(of: UInt8(ascii: ">")) ?? b.count - 1) + 1
                switch name {
                case "style": styles.append(inner)
                case "title": if stack.contains("svg") { continue }; if title.isEmpty { title = Entities.decode(inner).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                case "textarea", "xmp": out += "<div style=\"white-space:pre-wrap;border:1px solid #bbb;padding:3pt\">\(HTML.escape(Entities.decode(inner)))</div>".utf8
                default: break
                }
                continue
            }
            switch name {
            case "head": inHead = true
            case "html", "body":
                if let l = value("lang") ?? value("xml:lang"), language.isEmpty { language = l }
                if name == "body" { inHead = false; bodyAttributes = kept(name, attributes) }
            case "base": base = value("href") ?? ""
            case "meta": if value("name")?.lowercased() == "viewport" { viewport = value("content") ?? "" }
            case "link":
                let rel = (value("rel") ?? "").lowercased()
                if rel.contains("stylesheet"), !rel.contains("alternate"), let h = value("href") { styleLinks.append(h) }
            case "object", "embed":
                if let d = value("data") ?? value("src"), let p = picture(d) {
                    out += "<img src=\"\(HTML.escape(p))\"\(text(kept("img", attributes.filter { $0.name != "data" && $0.name != "src" })))>".utf8
                    if name == "object", !closed { skipped = name; skipDepth = 1 }
                }
                continue
            case "video": if let p = value("poster").flatMap(picture) { out += "<img src=\"\(HTML.escape(p))\">".utf8 }
            default: break
            }
            if HTMLCleaner.dropped.contains(name) { if !closed || !isXML { skipped = name; skipDepth = 1 }; continue }
            if HTMLCleaner.unwrapped.contains(name), !(name == "foreignobject" && stack.contains("svg")) { continue }
            // Animations of drawings start themselves and links in them can lead anywhere.
            if name.hasPrefix("animate") || name == "set" { continue }
            guard name.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 || $0 >= 48 && $0 <= 57 || $0 == 45 }) else { continue }
            if !stack.contains("svg"), let (closes, until) = HTMLCleaner.implied(name) {
                var k = stack.count - 1, last: Int?
                while k >= 0, !until.contains(stack[k]) || closes.contains(stack[k]) { if closes.contains(stack[k]) { last = k }; k -= 1 }
                if let last { pop(to: last) }
            }
            if name == "a", !stack.contains("svg"), let k = stack.lastIndex(of: "a") { pop(to: k) }
            if name == "img" || name == "image" && !stack.contains("svg") {
                if let s = value("src"), let p = picture(s) { out += "<img src=\"\(HTML.escape(p))\"\(text(kept("img", attributes.filter { $0.name.lowercased() != "src" })))>".utf8 } else if let alt = value("alt"), !alt.trimmingCharacters(in: .whitespaces).isEmpty { out += "[\(HTML.escape(alt))]".utf8 }
                continue
            }
            if name == "image" || name == "feimage" || name == "use" {
                guard let h = value("xlink:href") ?? value("href") else { continue }
                guard let p = name == "use" ? h.hasPrefix("#") ? "#" + idPrefix + h.dropFirst() : nil : picture(h) else { continue }
                let rest = kept(name, attributes.filter { !["href", "xlink:href"].contains($0.name.lowercased()) })
                out += "<\(tag) xlink:href=\"\(HTML.escape(p))\"\(text(rest))></\(tag)>".utf8
                if !closed, isXML || name == "use" { skipped = name; skipDepth = 1 }
                continue
            }
            if name == "input" {
                let kind = (value("type") ?? "text").lowercased(), isOn = attributes.contains { $0.name.lowercased() == "checked" }
                switch kind {
                case "hidden", "image", "file", "password": break
                case "checkbox": out += (isOn ? "\u{2611}" : "\u{2610}").utf8
                case "radio": out += (isOn ? "\u{25C9}" : "\u{25CB}").utf8
                default: if let v = value("value"), !v.isEmpty { out += "<span style=\"border:1px solid #bbb;padding:1pt 4pt\">\(HTML.escape(v))</span>".utf8 }
                }
                continue
            }
            let shown = kept(name, attributes)
            // Deep nesting could exhaust the web view, and nobody would see it.
            if HTMLCleaner.void.contains(name) { out += "<\(tag)\(text(shown))>".utf8 } else if closed, isXML || stack.contains("svg") || stack.contains("math") { out += "<\(tag)\(text(shown))></\(tag)>".utf8 } else if stack.count < 300 { out += "<\(tag)\(text(shown))>".utf8; stack.append(tag) }
        }
        pop(to: 0)
        return String(decoding: out, as: UTF8.self)
    }

    private func declarationEnd(_ b: [UInt8], _ from: Int) -> Int {
        var depth = 0, i = from
        while i < b.count {
            if b[i] == UInt8(ascii: "[") { depth += 1 } else if b[i] == UInt8(ascii: "]") { depth -= 1 } else if b[i] == UInt8(ascii: ">"), depth <= 0 { return i + 1 }
            i += 1
        }
        return (b[from...].firstIndex(of: UInt8(ascii: ">")) ?? b.count - 1) + 1
    }
    private func text(_ a: [(name: String, value: String)]) -> String { a.map { " \($0.name)=\"\(HTML.escape($0.value))\"" }.joined() }

    private static let skippedAttributes: Set<String> = ["srcset", "sizes", "ping", "action", "formaction", "target", "rel", "download", "tabindex", "accesskey", "contenteditable", "autofocus", "loading", "longdesc", "usemap", "ismap", "srcdoc", "manifest", "profile", "cite", "nonce", "integrity", "crossorigin", "is", "slot", "part", "popover"]
    private func kept(_ tag: String, _ list: [(name: String, value: String)]) -> [(name: String, value: String)] {
        var out: [(name: String, value: String)] = [], seen: Set<String> = []
        for a in list {
            var name = a.name, value = a.value
            let low = name.lowercased()
            guard !low.hasPrefix("on"), !HTMLCleaner.skippedAttributes.contains(low), !low.hasPrefix("xmlns"), !low.hasPrefix("data-"), !low.isEmpty,
                  low.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 || $0 >= 48 && $0 <= 57 || $0 == 45 || $0 == 95 || $0 == 58 }) else { continue }
            switch low {
            case "id", "name":
                guard low == "id" || tag == "a" else { continue }
                if low == "id", styledNames.contains(value) { out.append(("data-i", value)) }
                value = idPrefix + value; name = "id"
            case "href", "xlink:href":
                guard tag == "a" || tag == "area" || value.hasPrefix("#") else { continue }
                if tag == "a" || tag == "area" { guard let l = link(value) else { continue }; value = l } else { value = "#" + idPrefix + value.dropFirst() }
                name = "href"
            case "src", "background", "poster", "data":
                guard let p = picture(value) else { continue }
                value = p
            case "style":
                value = StyleSheet.declarations(value, url: picture, idPrefix: idPrefix)
                if value.isEmpty { continue }
            case "xml:lang": name = "lang"
            case "for", "headers", "aria-labelledby", "aria-describedby": continue
            default:
                if low.contains(":") { guard low.hasPrefix("xlink:") || low == "xml:space" else { continue } }
                if value.contains("url(") { value = StyleSheet.urls(value, picture, idPrefix: idPrefix) }
            }
            if seen.insert(name.lowercased()).inserted { out.append((name, value)) }
        }
        return out
    }
}

/// Rewrites style sheets: rules apply only below one element and addresses lead to stored files.
enum StyleSheet {
    /// - scope: The selector of the element that stands in for the body.
    static func scoped(_ css: String, scope: String, url: (String) -> String?, imported: (String) -> String? = { _ in nil }) -> String {
        rules(ArraySlice(stripped(css)), scope, url, imported, 0).replacingOccurrences(of: "<", with: "\\3c ")
    }
    /// Names used by selectors such as `#cover`.
    static func names(_ css: String) -> Set<String> {
        var out: Set<String> = [], now: String?
        for u in css.unicodeScalars {
            let isName = u == "-" || u == "_" || u.value >= 128 || u.properties.isAlphabetic || ("0"..."9").contains(u)
            if let n = now, isName { now = n + String(Character(u)) } else { if let n = now, !n.isEmpty, out.count < 20_000 { out.insert(n) }; now = u == "#" ? "" : nil }
        }
        return out
    }
    private static func stripped(_ css: String) -> [UInt8] {
        let b = Array(css.utf8)
        var out: [UInt8] = [], i = 0, quote: UInt8 = 0
        out.reserveCapacity(b.count)
        while i < b.count {
            if quote != 0 {
                if b[i] == 92, i + 1 < b.count { out.append(b[i]); i += 1 } else if b[i] == quote || b[i] == 10 { quote = 0 }
            } else if b[i] == 34 || b[i] == 39 { quote = b[i] } else if b[i] == 47, i + 1 < b.count, b[i + 1] == 42 {
                i += 2
                while i + 1 < b.count, !(b[i] == 42 && b[i + 1] == 47) { i += 1 }
                i += 2; out.append(32); continue
            } else if b[i...].starts(with: [60, 33, 45, 45]) { i += 4; continue } else if b[i...].starts(with: [45, 45, 62]) { i += 3; continue }
            out.append(b[i]); i += 1
        }
        return out
    }
    /// The next place where one of the signs stands outside of strings and brackets.
    private static func end(_ b: ArraySlice<UInt8>, _ from: Int, _ signs: [UInt8]) -> Int {
        var i = from, quote: UInt8 = 0, depth = 0
        while i < b.endIndex {
            let c = b[i]
            if c == 92 { i += 2; continue }
            if quote != 0 { if c == quote || c == 10 { quote = 0 } } else if c == 34 || c == 39 { quote = c } else if depth == 0, signs.contains(c) { return i } else if c == 40 { depth += 1 } else if c == 41 { depth = max(0, depth - 1) } else if c == 123 || c == 125, depth > 0 { depth = 0; continue }
            i += 1
        }
        return b.endIndex
    }
    private static func blockEnd(_ b: ArraySlice<UInt8>, _ open: Int) -> Int {
        var i = open, depth = 0
        while i < b.endIndex {
            i = end(b, i, [123, 125])
            guard i < b.endIndex else { break }
            depth += b[i] == 123 ? 1 : -1
            if depth == 0 { return i }
            i += 1
        }
        return b.endIndex
    }
    private static func rules(_ b: ArraySlice<UInt8>, _ scope: String, _ url: (String) -> String?, _ imported: (String) -> String?, _ depth: Int) -> String {
        var out = "", i = b.startIndex
        while i < b.endIndex {
            if b[i] <= 32 || b[i] == 59 || b[i] == 125 { i += 1; continue }
            let stop = end(b, i, [123, 59, 125]), head = String(decoding: b[i..<stop], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard stop < b.endIndex, b[stop] == 123 else {
                i = stop + 1
                if head.lowercased().hasPrefix("@import"), depth < 8 {
                    let rest = head.dropFirst(7).trimmingCharacters(in: .whitespaces)
                    let quote = rest.first { "\"'(".contains($0) }
                    if let quote, let from = rest.firstIndex(of: quote) {
                        let close: Character = quote == "(" ? ")" : quote
                        let inner = rest[rest.index(after: from)...].prefix { $0 != close }.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        if let css = imported(inner) { out += rules(ArraySlice(stripped(css)), scope, url, imported, depth + 1) }
                    }
                }
                continue
            }
            let close = blockEnd(b, stop), body = b[min(stop + 1, close)..<close]
            i = min(close + 1, b.endIndex)
            let low = head.lowercased()
            if low.hasPrefix("@") {
                if low.hasPrefix("@media") || low.hasPrefix("@supports") || low.hasPrefix("@layer") {
                    guard depth < 8, !low.contains("amzn") else { continue }
                    let inner = rules(body, scope, url, { _ in nil }, depth + 1)
                    // A page is a printout and a screen in one.
                    if !inner.isEmpty { out += head.replacingOccurrences(of: "only screen", with: "all").replacingOccurrences(of: "screen", with: "all") + "{" + inner + "}\n" }
                } else if low.hasPrefix("@font-face") { if let face = font(body, url) { out += "@font-face{\(face)}\n" } } else if low.contains("counter-style") { out += head + "{" + declarations(String(decoding: body, as: UTF8.self), url: url) + "}\n" }
                continue
            }
            let list = declarations(String(decoding: body, as: UTF8.self), url: url)
            if !list.isEmpty { out += selectors(head, scope) + "{" + list + "}\n" }
        }
        return out
    }
    private static func font(_ body: ArraySlice<UInt8>, _ url: (String) -> String?) -> String? {
        var out: [String] = [], hasSource = false
        for (key, value) in pairs(String(decoding: body, as: UTF8.self)) {
            if key != "src" { out.append("\(key):\(value)"); continue }
            let b = ArraySlice(Array(value.utf8))
            var i = 0, sources: [String] = []
            while i < b.endIndex {
                let e = end(b, i, [44]), s = String(decoding: b[i..<e], as: UTF8.self)
                if s.lowercased().contains("url(") { var ok = false; let t = urls(s) { let r = url($0); ok = r != nil; return r }; if ok { sources.append(t) } } else if s.lowercased().contains("local(") { sources.append(s) }
                i = e + 1
            }
            if !sources.isEmpty { hasSource = true; out.append("src:" + sources.joined(separator: ",")) }
        }
        return hasSource ? out.joined(separator: ";") : nil
    }
    private static func selectors(_ head: String, _ scope: String) -> String {
        let b = ArraySlice(Array(head.utf8))
        var out: [String] = [], i = 0
        while i < b.endIndex {
            let e = end(b, i, [44])
            out.append(selector(String(decoding: b[i..<e], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), scope)); i = e + 1
        }
        return out.joined(separator: ",")
    }
    private static func selector(_ s: String, _ scope: String) -> String {
        var rest = s[...], out = scope
        func starts(_ word: String) -> Bool {
            guard rest.lowercased().hasPrefix(word) else { return false }
            guard let next = rest.dropFirst(word.count).first else { return true }
            return !(next.isLetter || next.isNumber || next == "-" || next == "_" || next == "|")
        }
        // The element stands in for the root and the body at once.
        for word in ["html", ":root"] where starts(word) {
            let after = rest.dropFirst(word.count).drop { $0.isWhitespace || $0 == ">" }
            rest = after
            if !starts("body"), !after.isEmpty, s.dropFirst(word.count).first.map({ !$0.isWhitespace && $0 != ">" }) == true { return out + names(String(after)) }
        }
        if starts("body") { rest = rest.dropFirst(4); out += names(String(rest)) } else if !rest.isEmpty { out += " " + names(String(rest)) }
        return out
    }
    /// `#cover` keeps its weight but looks at the extra attribute, as names get a prefix.
    private static func names(_ s: String) -> String {
        guard s.contains("#") else { return s }
        var out = "", name: String?
        func close() { if let n = name { out += n.isEmpty ? "#" : ":is(#_,[data-i=\"\(n)\"])" }; name = nil }
        for u in s.unicodeScalars {
            let isName = u == "-" || u == "_" || u.value >= 128 || u.properties.isAlphabetic || ("0"..."9").contains(u)
            if name != nil, isName { name?.unicodeScalars.append(u) } else { close(); if u == "#" { name = "" } else { out.unicodeScalars.append(u) } }
        }
        close()
        return out
    }

    private static func pairs(_ text: String) -> [(String, String)] {
        let b = ArraySlice(Array(text.utf8))
        var out: [(String, String)] = [], i = 0
        while i < b.endIndex {
            let e = end(b, i, [59, 123]), one = b[i..<e]
            if e < b.endIndex, b[e] == 123 { i = blockEnd(b, e) + 1; continue }
            i = e + 1
            guard let colon = one.firstIndex(of: 58) else { continue }
            let key = String(decoding: one[..<colon], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = String(decoding: one[(colon + 1)...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, !key.isEmpty, key.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 || $0 == 45 || $0 >= 48 && $0 <= 57 || $0 == 95 }) { out.append((key, value)) }
        }
        return out
    }
    static func declarations(_ text: String, url: (String) -> String?, idPrefix: String = "") -> String {
        pairs(text.contains("/*") ? String(decoding: stripped(text), as: UTF8.self) : text).compactMap { key, value in
            let low = value.lowercased()
            // Outlook asks for a new sheet of paper with `page`, even below the header lines.
            if key == "page" || key == "behavior" || key.hasSuffix("binding") || key.hasPrefix("mso-") || low.contains("expression(") || low.contains("javascript:") { return nil }
            // Nothing can stay in place while pages turn.
            if key == "position", low.contains("fixed") || low.contains("sticky") { return nil }
            if key.hasPrefix("animation") || key.hasPrefix("transition") { return nil }
            let name = key.hasPrefix("-epub-") ? "-webkit-" + key.dropFirst(6) : key
            return name + ":" + (low.contains("url(") || low.contains("image-set(") ? urls(value, url, idPrefix: idPrefix) : value)
        }.joined(separator: ";")
    }
    /// Replaces the addresses in a value. What isn't stored becomes `none`.
    static func urls(_ value: String, _ url: (String) -> String?, idPrefix: String = "") -> String {
        if value.lowercased().contains("image-set(") { return "none" }
        var out = "", rest = value[...]
        while let r = rest.range(of: "url(", options: .caseInsensitive) {
            out += rest[..<r.lowerBound]
            let after = rest[r.upperBound...].drop { $0.isWhitespace }
            var inner = "", tail = after
            if let q = after.first, q == "\"" || q == "'" {
                inner = String(after.dropFirst().prefix { $0 != q })
                tail = after.dropFirst(inner.count + 2).drop { $0 != ")" }.dropFirst()
            } else { inner = after.prefix { $0 != ")" }.trimmingCharacters(in: .whitespaces); tail = after.drop { $0 != ")" }.dropFirst() }
            if inner.hasPrefix("#") { out += "url(#\(idPrefix)\(inner.dropFirst().filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }))" } else if let u = url(inner) { out += "url('\(HTML.path(u))')" } else { out += "none" }
            rest = tail
        }
        return out + rest
    }
}
