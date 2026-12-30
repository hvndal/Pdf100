import Foundation

/// The words that numbering and header tools write.
enum StampText {
    /// Lowercase roman numerals. There are none for 0 or for 4000 and up, so those stay as digits.
    static func roman(_ n: Int) -> String {
        guard (1...3999).contains(n) else { return String(n) }
        var rest = n, out = ""
        for (v, s) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
            while rest >= v { out += s; rest -= v }
        }
        return out
    }
    static func number(_ n: Int, last: Int, format: String) -> String {
        switch format {
        case "page": "Page \(n)"
        case "of": "\(n) of \(last)"
        case "pageOf": "Page \(n) of \(last)"
        case "roman": roman(n)
        default: String(n)
        }
    }
    static func bates(_ n: Int, prefix: String, digits: Int, suffix: String) -> String {
        let s = String(n)
        return prefix + String(repeating: "0", count: max(0, digits - s.count)) + s + suffix
    }
    /// Fills in {page}, {pages}, {date} and {file}, in one pass, so a file name with braces is left alone.
    static func fill(_ text: String, page: Int, pages: Int, date: String, file: String) -> String {
        var out = "", rest = Substring(text)
        let values = ["{page}": String(page), "{pages}": String(pages), "{date}": date, "{file}": file]
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            rest = rest[open...]
            if let close = rest.firstIndex(of: "}"), let v = values[rest[...close].lowercased()] { out += v; rest = rest[rest.index(after: close)...] } else { out.append("{"); rest = rest.dropFirst() }
        }
        return out + rest
    }
}
