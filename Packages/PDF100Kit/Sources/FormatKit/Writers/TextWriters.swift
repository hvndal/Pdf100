import Foundation

public enum HTMLWriter {
    /// One file. Pictures are inside it, and it reads well on a phone, on a screen and in dark mode.
    public static func write(_ doc: RichDocument) throws -> Data {
        let flow = FlowHTML(bodySize: doc.bodySize, rightToLeft: doc.isRightToLeft) { id in
            guard let d = doc.images[id], let t = Picture.type(d) else { return nil }
            return "data:\(Picture.mime(t));base64,\(d.base64EncodedString())"
        }
        var n = 0
        let body = flow.body(doc.parts) { _, _ in n += 1; return "h\(n)" }
        let author = doc.author.isEmpty ? "" : "<meta name=\"author\" content=\"\(xml(doc.author))\">\n"
        let html = """
        <!DOCTYPE html>
        <html lang="\(xml(doc.language.isEmpty ? "en" : doc.language))"\(doc.isRightToLeft ? " dir=\"rtl\"" : "")>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(xml(doc.displayTitle))</title>
        \(author)<style>
        \(css)</style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>

        """
        return Data(html.utf8)
    }
    private static let css = """
    :root { color-scheme: light dark; }
    body { margin: 0; font: 17px/1.6 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
    main { max-width: 42rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; overflow-wrap: break-word; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.6em 0 0.5em; }
    main > :first-child { margin-top: 0; }
    p { margin: 0 0 1em; }
    figure { margin: 1.5em 0; }
    img { max-width: 100%; height: auto; }
    table { border-collapse: collapse; margin: 1.5em 0; display: block; overflow-x: auto; }
    th, td { border: 1px solid #8886; padding: 0.4em 0.7em; text-align: start; vertical-align: top; }
    th { background: #8882; }
    li { margin: 0.25em 0; }
    code { font-family: ui-monospace, Menlo, Consolas, monospace; font-size: 0.9em; }

    """
}

public enum TextWriter {
    public static func write(_ doc: RichDocument) throws -> Data {
        var out: [String] = []
        for p in doc.parts {
            switch p {
            case .list(let items):
                var counters = [Int](repeating: 0, count: 9)
                out.append(items.map { i in
                    for l in (i.level + 1)..<10 where l < 9 { counters[l] = 0 }
                    let mark: String
                    if i.ordered { counters[i.level] += 1; mark = "\(counters[i.level]). " } else { counters[i.level] = 0; mark = "- " }
                    let pad = String(repeating: "    ", count: i.level)
                    let text = i.runs.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    return pad + mark + text.replacingOccurrences(of: "\n", with: "\n" + pad + String(repeating: " ", count: mark.count))
                }.joined(separator: "\n"))
            case .block(.heading(_, let r)), .block(.paragraph(let r, _)), .block(.listItem(let r, _, _)):
                let t = r.plainText.trimmingCharacters(in: .newlines)
                if !t.trimmingCharacters(in: .whitespaces).isEmpty { out.append(t) }
            case .block(.table(let rows, _)):
                let n = RichDocument.columns(rows)
                if n == 0 { continue }
                out.append(rows.map { row in
                    (0..<n).map { c in c < row.count ? row[c].plainText.split(whereSeparator: \.isWhitespace).joined(separator: " ") : "" }.joined(separator: "\t")
                }.joined(separator: "\n"))
            case .block(.image), .block(.pageBreak): continue
            }
        }
        return Data((out.joined(separator: "\n\n") + "\n").utf8)
    }
}

public enum CSVWriter {
    /// RFC 4180 with a UTF-8 mark, which Excel needs to read accents.
    public static func write(_ rows: [[String]]) -> Data {
        var s = "\u{FEFF}"
        for row in rows { s += row.map(field).joined(separator: ",") + "\r\n" }
        return Data(s.utf8)
    }
    private static func field(_ value: String) -> String {
        var v = value
        // A spreadsheet would run such a cell as a formula. The apostrophe makes it plain text.
        if let first = v.unicodeScalars.first, "=+-@\t\r＝＋－＠".unicodeScalars.contains(first), !((first == "-" || first == "+") && isNumber(v)) { v = "'" + v }
        guard v.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" || $0 == ";" || $0 == "\t" }) || v.first == " " || v.last == " " else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    /// Signed numbers such as -1,234.50, +3% or -$5 are data, not formulas.
    private static func isNumber(_ s: String) -> Bool {
        var digits = 0, points = 0
        for (i, c) in s.dropFirst().unicodeScalars.enumerated() {
            switch c {
            case "0"..."9": digits += 1
            case ".", ",": points += 1
            case "$", "€", "£", "¥": if digits > 0 && i < s.unicodeScalars.count - 2 { return false }
            case "%", " ", "\u{A0}": if digits == 0 && c == "%" { return false }
            default: return false
            }
        }
        return digits > 0
    }
}
