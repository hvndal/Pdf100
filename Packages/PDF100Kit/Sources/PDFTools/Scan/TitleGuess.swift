import Foundation

/// Picks a file name from what is inside a document.
enum TitleGuess {
    /// A line on the first page, in points from the top.
    struct Line { var text: String; var height, top: Double }

    /// A title stored in the file, unless it is one that programs make up.
    static func stored(_ title: String?) -> String? {
        guard var t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        for lead in ["Microsoft Word - ", "Microsoft PowerPoint - ", "Microsoft Excel - "] where t.hasPrefix(lead) { t = String(t.dropFirst(lead.count)) }
        let lower = t.lowercased()
        for end in [".docx", ".doc", ".pdf", ".xlsx", ".xls", ".pptx", ".ppt", ".rtf", ".odt", ".txt", ".indd", ".pages", ".tex", ".dvi", ".html"] where lower.hasSuffix(end) { t = String(t.dropLast(end.count)); break }
        let made = ["untitled", "title", "document", "dokument", "scan", "scanned", "image", "img", "photo", "powerpoint presentation", "presentation", "slide 1", "word document", "new document", "camscanner", "adobe scan", "unknown", "none", "null", "about:blank", "print", "file"]
        let words = t.lowercased().replacingOccurrences(of: "[\\s_\\-()0-9.:]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if words.isEmpty || made.contains(words) || made.contains(where: { ["scan", "scanned", "camscanner", "adobe scan", "img", "untitled"].contains($0) && words.hasPrefix($0 + " ") }) { return nil }
        // Names of files and long codes aren't titles.
        if t.contains("/") && !t.contains(" ") || t.contains("\\") { return nil }
        guard t.filter(\.isLetter).count >= 3 else { return nil }
        if !t.contains(" "), t.filter(\.isNumber).count * 2 > t.count { return nil }
        return clean(t)
    }

    /// The most title-like text on a page: the largest line near the top, with its neighbors if the title runs on.
    static func fromPage(_ lines: [Line], pageHeight: Double) -> String? {
        let sorted = lines.sorted { $0.top < $1.top }
        let useful = sorted.indices.filter { i in sorted[i].top < pageHeight * 0.6 && isTitleLike(sorted[i].text) }
        guard let tallest = useful.map({ sorted[$0].height }).max(), let at = useful.first(where: { sorted[$0].height >= tallest * 0.9 }) else { return nil }
        var text = sorted[at].text.trimmingCharacters(in: .whitespaces), last = sorted[at]
        // If everything has one size there is no title to continue, only a first line.
        let sizes = sorted.map(\.height).sorted()
        if tallest > sizes[sizes.count / 2] * 1.15 || sorted.count <= 3 {
            for l in sorted[(at + 1)...].prefix(3) {
                guard abs(l.height - last.height) < last.height * 0.12, l.top - last.top < last.height * 1.9, l.top - last.top > last.height * 0.5, text.count + l.text.count < 90 else { break }
                text = TextFlow.join(text, l.text.trimmingCharacters(in: .whitespaces)); last = l
            }
        }
        return clean(text)
    }

    static func isTitleLike(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        let letters = t.filter(\.isLetter).count
        guard letters >= 3 || (letters >= 2 && TextFlow.isIdeographic(t.first)), t.count <= 140, letters * 2 >= t.filter({ !$0.isWhitespace }).count else { return false }
        if t.contains("@") || t.lowercased().hasPrefix("www.") || t.lowercased().hasPrefix("http") { return false }
        return t.range(of: "^(page|seite|página|pagina)\\s*\\d+", options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// Text that is safe in a file name on any system, at most 80 characters, cut between words.
    static func clean(_ s: String) -> String? {
        var t = String(s.unicodeScalars.map { u -> Character in
            if CharacterSet.controlCharacters.contains(u) || CharacterSet.newlines.contains(u) { return " " }
            return "/\\:*?\"<>|".unicodeScalars.contains(u) ? "-" : Character(u)
        })
        t = t.replacingOccurrences(of: "\\s*-(\\s*-)+\\s*", with: " - ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let edges = CharacterSet(charactersIn: " .-_,;")
        t = t.trimmingCharacters(in: edges)
        if t.count > 80 {
            let cut = t.prefix(80)
            t = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)
            t = t.trimmingCharacters(in: edges)
        }
        return t.isEmpty ? nil : t
    }

    /// "2026-03-14" from a PDF date such as "D:20260314120000+01'00'".
    static func day(pdfDate s: String?) -> String? {
        guard let s else { return nil }
        let digits = Array(s.drop { !$0.isNumber }.prefix { $0.isASCII && $0.isNumber })
        guard digits.count >= 8, let y = Int(String(digits[0..<4])), let m = Int(String(digits[4..<6])), let d = Int(String(digits[6..<8])),
              (1950...2150).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        return String(digits[0..<4]) + "-" + String(digits[4..<6]) + "-" + String(digits[6..<8])
    }

    static func name(pattern: String, title: String?, day: String?) -> String? {
        switch pattern {
        case "title": return title
        case "date": return day
        default: return [day, title].compactMap { $0 }.joined(separator: " ").nonEmpty
        }
    }
}

extension String { fileprivate var nonEmpty: String? { isEmpty ? nil : self } }
