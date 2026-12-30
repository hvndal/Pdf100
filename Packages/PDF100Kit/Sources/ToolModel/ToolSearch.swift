import Foundation

/// Finds tools by everyday words. Small on purpose: 100 items need no index.
public enum ToolSearch {
    public static func find(_ query: String, in tools: [Tool] = Catalog.all) -> [Tool] {
        let words = fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !stop.contains($0) }
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")
        return tools.compactMap { tool -> (Tool, Int)? in
            var total = 0
            let name = fold(tool.name)
            if name == whole { total += 200 } else if name.hasPrefix(whole) { total += 80 }
            if tool.keywords.contains(where: { fold($0) == whole }) { total += 90 }
            for word in words {
                let s = score(word, tool, name)
                if s == 0 { return nil }
                total += s
            }
            return (tool, total)
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.number < $1.0.number }
        .map(\.0)
    }
    private static let stop: Set<String> = ["a", "the", "my", "to", "pdf", "pdfs", "file", "files", "into", "and", "of", "in", "from", "make", "how", "i"]
    private static func score(_ w: String, _ tool: Tool, _ name: String) -> Int {
        let nameWords = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if nameWords.contains(w) { return 60 }
        if nameWords.contains(where: { $0.hasPrefix(w) }) { return 45 }
        let keys = tool.keywords.flatMap { fold($0).split(separator: " ").map(String.init) }
        if keys.contains(w) { return 40 }
        if keys.contains(where: { $0.hasPrefix(w) }) { return 28 }
        if tool.input.kinds.contains(where: { $0.extensions.contains(w) }) { return 24 }
        let summary = fold(tool.summary).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if summary.contains(where: { $0.hasPrefix(w) }) { return 15 }
        if w.count >= 4, (nameWords + keys).contains(where: { abs($0.count - w.count) <= 1 && close($0, w) }) { return 10 }
        return 0
    }
    /// True if the words differ by one typed, missing, extra or swapped letter.
    static func close(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        let ax = Array(x[i...]), by = Array(y[i...])
        if ax.isEmpty || by.isEmpty { return max(ax.count, by.count) <= 1 }
        return ax.dropFirst() == by.dropFirst() || ax.dropFirst() == by[...] || ax[...] == by.dropFirst()
            || (ax.count > 1 && by.count > 1 && ax[0] == by[1] && ax[1] == by[0] && ax.dropFirst(2) == by.dropFirst(2))
    }
    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).lowercased() }
}
