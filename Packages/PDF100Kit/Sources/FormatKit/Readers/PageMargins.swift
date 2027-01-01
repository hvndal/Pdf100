import Foundation

/// The header and footer of a text document. Its pages only come into being in print, so both are shown once: the header at the start, the footer at the end.
struct PageMargins {
    /// Stands for a page number until the text around it is known.
    static let number: Unicode.Scalar = "\u{E0FD}"

    var header = "", footer = ""
    /// The least room between the top of the header and the text, in points. A logo can hang down into it.
    var room = 28.0
    private var lostNumbers = false
    /// Headers or footers that only other pages have.
    var hasOthers = false
    var lostWatermark = false

    /// Takes the first version that shows something.
    static func first<T>(_ versions: [T], _ read: (T) -> String) -> String {
        for v in versions {
            let html = read(v)
            if showsSomething(html) { return html }
        }
        return ""
    }
    func around(_ html: String) -> String {
        (header.isEmpty ? "" : "<div style=\"min-height:\(HTML.pt(room))\">\(header)</div>\n") + html + (footer.isEmpty ? "" : "<div style=\"margin-top:20pt;break-inside:avoid\">\(footer)</div>\n")
    }
    var notes: [String] {
        var out: [String] = []
        switch (header.isEmpty, footer.isEmpty) {
        case (false, false): out.append("The header and footer are shown once, at the start and at the end.")
        case (false, true): out.append("The header is shown once, at the start.")
        case (true, false): out.append("The footer is shown once, at the end.")
        default: break
        }
        if lostNumbers { out.append("Page numbers were left out.") }
        if hasOthers { out.append("Headers and footers of other pages were left out.") }
        if lostWatermark { out.append("The watermark was left out.") }
        return out.isEmpty ? [] : [out.joined(separator: " ")]
    }

    // MARK: Page numbers

    /// What stands around page numbers, as in "Page 1 of 3".
    private static let words: Set<String> = Set("""
        page pages p pg of seite seiten s von sur página páginas pagina pagine pág pag de di din van blz strona str z strana ze sida sidan av side af sivu oldal sayfa stranica od puslapis iš lapa no leht trang halaman dari \
        страница страницы стр из сторінка стор з от σελίδα από עמוד מתוך صفحة من صفحه از ページ 第 页 頁 共 페이지 쪽
        """.split(separator: " ").map(String.init))
    private static let separators: Set<Unicode.Scalar> = [" ", "\u{A0}", "|", "-", "–", "—", "•", "·", "/", ",", ":"]

    private static func isWord(_ u: Unicode.Scalar) -> Bool { u.properties.isAlphabetic || u.properties.numericType != nil }
    /// The places of the letters outside of tags.
    private static func text(_ all: [Unicode.Scalar]) -> [Int] {
        var out: [Int] = [], inTag = false
        for (i, u) in all.enumerated() { if u == "<" { inTag = true } else if u == ">" { inTag = false } else if !inTag { out.append(i) } }
        return out
    }
    static func showsSomething(_ html: String) -> Bool {
        if html.contains("<img") || html.contains("<svg") { return true }
        let all = Array(html.unicodeScalars)
        return text(all).contains { isWord(all[$0]) }
    }

    /// Takes page numbers out of the text between two tabs, along with the words that belong to them.
    mutating func clean(_ html: String) -> String {
        guard html.unicodeScalars.contains(PageMargins.number) else { return html }
        lostNumbers = true
        let all = Array(html.unicodeScalars), text = PageMargins.text(all)
        var dropped = Set<Int>()
        for k in text.indices where all[text[k]] == PageMargins.number {
            dropped.insert(text[k])
            var ends = 0, rest: [[Int]] = []
            for step in [-1, 1] {
                var at = k + step
                while true {
                    var gap: [Int] = [], word: [Int] = []
                    while text.indices.contains(at), !PageMargins.isWord(all[text[at]]) { gap.append(text[at]); at += step }
                    while text.indices.contains(at), PageMargins.isWord(all[text[at]]) {
                        word.append(text[at]); at += step
                        // Chinese has no spaces between words.
                        if all[word[0]].properties.isIdeographic { break }
                    }
                    if word.isEmpty { dropped.formUnion(gap); ends += 1; break }
                    var name = String.UnicodeScalarView()
                    for i in word.sorted() { name.append(all[i]) }
                    guard PageMargins.words.contains(String(name).lowercased()) else { rest.append(gap); break }
                    dropped.formUnion(gap); dropped.formUnion(word)
                }
            }
            // Nothing is left on one side, so there is nothing to separate either.
            if ends == 1, let gap = rest.first { dropped.formUnion(gap.prefix { PageMargins.separators.contains(all[$0]) }) }
        }
        var out = String.UnicodeScalarView()
        for (i, u) in all.enumerated() where !dropped.contains(i) { out.append(u) }
        let left = String(out)
        return PageMargins.showsSomething(left) ? left : ""
    }
}
