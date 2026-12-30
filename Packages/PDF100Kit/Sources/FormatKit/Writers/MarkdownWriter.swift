import Foundation

/// CommonMark with GitHub tables. Pictures sit at the end of the file as named references, so the text stays readable.
public enum MarkdownWriter {
    public static func write(_ doc: RichDocument) throws -> Data {
        var out: [String] = [], pictures: [String] = [], numbers: [String: Int] = [:]
        for p in doc.parts {
            switch p {
            case .list(let items): out.append(list(items))
            case .block(.heading(let level, let r)):
                let t = inline(r.map { var x = $0; x.bold = false; return x }, start: false).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(String(repeating: "#", count: min(max(level, 1), 6)) + " " + t) }
            case .block(.paragraph(let r, _)), .block(.listItem(let r, _, _)):
                let t = lines(inline(r))
                if !t.isEmpty { out.append(t) }
            case .block(.table(let rows, let header)): if let t = table(rows, header) { out.append(t) }
            case .block(.image(let id, _, _)):
                guard let d = doc.images[id], let type = Picture.type(d) else { continue }
                if numbers[id] == nil {
                    numbers[id] = numbers.count + 1
                    pictures.append("[picture-\(numbers.count)]: data:\(Picture.mime(type));base64,\(d.base64EncodedString())")
                }
                let n = numbers[id] ?? 1
                out.append("![Picture \(n)][picture-\(n)]")
            case .block(.pageBreak): continue
            }
        }
        out += pictures
        return Data((out.joined(separator: "\n\n") + "\n").utf8)
    }

    /// Hard breaks for line breaks inside a paragraph.
    private static func lines(_ s: String) -> String {
        s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\\\n")
    }

    private static func list(_ items: [RichDocument.ListEntry]) -> String {
        var out: [String] = []
        /// Indent and marker state of each open level.
        var open: [(level: Int, ordered: Bool, count: Int, indent: Int, bullet: String)] = []
        for i in items {
            while open.count > 1, let top = open.last, top.level > i.level { open.removeLast() }
            if var top = open.last, i.level <= top.level {
                if top.ordered != i.ordered { top.count = 0; top.ordered = i.ordered; top.bullet = top.bullet == "-" ? "*" : "-" }
                top.level = i.level
                open[open.count - 1] = top
            } else {
                let indent = open.last.map { $0.indent + ($0.ordered ? "\($0.count). ".count : 2) } ?? 0
                open.append((i.level, i.ordered, 0, indent, "-"))
            }
            open[open.count - 1].count += 1
            let top = open[open.count - 1]
            let marker = top.ordered ? "\(top.count). " : top.bullet + " "
            let pad = String(repeating: " ", count: top.indent)
            let text = lines(inline(i.runs)).replacingOccurrences(of: "\n", with: "\n" + pad + String(repeating: " ", count: marker.count))
            out.append(pad + marker + text)
        }
        return out.joined(separator: "\n")
    }

    private static func table(_ rows: [[[RichDocument.Run]]], _ header: Bool) -> String? {
        let n = RichDocument.columns(rows)
        guard n > 0 else { return nil }
        func line(_ row: [[RichDocument.Run]]) -> String {
            "| " + (0..<n).map { c in
                guard c < row.count else { return "" }
                return inline(row[c], start: false).replacingOccurrences(of: "|", with: "\\|").split(whereSeparator: \.isNewline).joined(separator: "<br>").trimmingCharacters(in: .whitespaces)
            }.joined(separator: " | ") + " |"
        }
        // GitHub tables always have a header row, so a table without one gets an empty row.
        var out = [header ? line(rows[0]) : line([]), "|" + String(repeating: " --- |", count: n)]
        out += (header ? rows.dropFirst() : rows[...]).map(line)
        return out.joined(separator: "\n")
    }

    private static func inline(_ runs: [RichDocument.Run], start: Bool = true) -> String {
        // Colors, fonts and sizes have no Markdown, so runs that differ only there become one.
        let plain = runs.map { r -> RichDocument.Run in
            RichDocument.Run(r.text, bold: r.bold, italic: r.italic, font: r.isMono ? "Courier" : nil, link: r.target)
        }.merged
        var out = ""
        for (i, r) in plain.enumerated() {
            var core = Substring(r.text), before = "", after = ""
            while let c = core.first, c.isWhitespace { before.append(c); core.removeFirst() }
            while let c = core.last, c.isWhitespace { after.insert(c, at: after.startIndex); core.removeLast() }
            guard !core.isEmpty else { out += before; continue }
            let marked = r.bold || r.italic
            if marked, r.link == nil {
                // Marks don't work between a letter and punctuation, so punctuation at such an edge moves outside.
                let next = after.first ?? (i + 1 < plain.count ? plain[i + 1].text.first : nil), last = before.last ?? out.last
                if let last, last.isLetter || last.isNumber { while let c = core.first, !c.isLetter, !c.isNumber, core.count > 1 { before.append(c); core.removeFirst() } }
                if let next, next.isLetter || next.isNumber { while let c = core.last, !c.isLetter, !c.isNumber, core.count > 1 { after.insert(c, at: after.startIndex); core.removeLast() } }
            }
            let atStart = start && out.trimmingCharacters(in: .whitespaces).isEmpty
            var text: String
            if r.isMono, !core.contains("`") { text = "`" + core.replacingOccurrences(of: "\n", with: " ") + "`" } else { text = escape(String(core), atStart: atStart && !marked && r.link == nil && before.filter { !$0.isWhitespace }.isEmpty) }
            let mark = (r.bold ? "**" : "") + (r.italic ? "*" : "")
            if !mark.isEmpty { text = mark + text + String(mark.reversed()) }
            if let link = r.link {
                let url = link.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                text = r.text.trimmingCharacters(in: .whitespaces) == link && (link.hasPrefix("http")) ? "<\(link)>" : "[\(text)](\(url))"
            }
            out += escape(before, atStart: false) + text + escape(after, atStart: false)
        }
        return out
    }

    static func escape(_ s: String, atStart: Bool) -> String {
        var out = ""
        let c = Array(s)
        var lineStart = atStart
        for (i, ch) in c.enumerated() {
            let previous = i > 0 ? c[i - 1] : " ", next = i + 1 < c.count ? c[i + 1] : " "
            var needs = false
            switch ch {
            case "\\": needs = next.isPunctuation || next.isSymbol || i + 1 == c.count
            case "*", "`", "[", "]": needs = true
            case "_": needs = !(previous.isLetter || previous.isNumber) || !(next.isLetter || next.isNumber)
            case "<": needs = next.isLetter || next == "/" || next == "!" || next == "?"
            case "&": needs = next.isLetter || next == "#"
            case "~": needs = next == "~" || previous == "~"
            case "#", ">", "=": needs = lineStart
            case "-", "+": needs = lineStart && (next.isWhitespace || next == ch)
            case ".", ")":
                // "2026. " at the start of a line would begin a list.
                let line = c[..<i].reversed().prefix { !$0.isNewline }
                needs = next.isWhitespace && !line.isEmpty && line.count < 10 && line.allSatisfy { $0.isASCII && $0.isNumber } && (atStart || c[..<i].contains { $0.isNewline })
            default: break
            }
            if needs { out.append("\\") }
            out.append(ch)
            if ch.isNewline { lineStart = true } else if !ch.isWhitespace { lineStart = false }
        }
        return out
    }
}
