import Foundation

/// Finds tools by everyday words. Small on purpose: 100 items need no index.
public enum ToolSearch {
    public static func find(_ query: String, in tools: [Tool] = Catalog.all) -> [Tool] {
        let typed = split(query), said = typed.filter { !stop.contains($0) }
        guard !typed.isEmpty else { return [] }
        // "add" and "document" say little. They help to rank, but don't rule a tool out.
        let strong = said.filter { !soft.contains($0) }
        let found = strong.isEmpty ? [] : rank(strong, said, typed, query, tools)
        return found.isEmpty ? rank(said, said, typed, query, tools) : found
    }
    private static func rank(_ words: [String], _ said: [String], _ typed: [String], _ query: String, _ tools: [Tool]) -> [Tool] {
        let line = typed.joined(separator: " "), full = said.joined(separator: " "), whole = words.joined(separator: " ")
        let into = intoPDF(typed), exact = plain(query)
        let found = tools.compactMap { tool -> Match? in
            guard let entry = entries[tool.id] else { return nil }
            let scores = words.map { score($0, tool, entry) }
            // The start of a name always finds it, also when it's only "PDF to".
            let starts = entry.name.hasPrefix(line)
            guard starts || scores.contains(where: { $0 > 0 }) else { return nil }
            var total = scores.reduce(0, +)
            if entry.name == line { total += 500 } else if entry.short == full { total += 200 } else if starts { total += 90 } else if !whole.isEmpty, entry.short.hasPrefix(whole) { total += 80 }
            if entry.keywords.contains(whole) || entry.keywords.contains(full) || entry.more.contains(whole) { total += 90 }
            if entry.exact.contains(exact) { total += 10 }
            if words.count < said.count, !scores.contains(0), said.allSatisfy({ score($0, tool, entry) > 0 }) { total += 100 }
            if let into, tool.group == .create || tool.group == .export { total += (tool.group == .create) == into ? 100 : -100 }
            return Match(tool: tool, total: total, scores: scores, starts: starts)
        }
        let complete = found.filter { $0.starts || !$0.scores.contains(0) }
        guard complete.isEmpty else { return complete.sorted(by: Match.better).map(\.tool) }
        // No tool has every word, as in "merge two photos". Most words first, then the word that says most: the one few tools have.
        let shared = words.indices.map { i in found.filter { $0.scores[i] > 0 }.count }
        func weight(_ m: Match) -> (Int, Int) {
            let hits = words.indices.filter { m.scores[$0] > 0 }
            return (hits.count, -(hits.map { shared[$0] }.min() ?? 0))
        }
        return found.map { ($0, weight($0)) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : Match.better($0.0, $1.0) }.map(\.0.tool)
    }

    private struct Match {
        let tool: Tool, total: Int, scores: [Int], starts: Bool
        static func better(_ a: Match, _ b: Match) -> Bool { a.total != b.total ? a.total > b.total : a.tool.number < b.tool.number }
    }
    private struct Entry {
        /// The name in plain words, and without the ones that say nothing.
        let name: String, short: String
        /// The keywords as they are written, to put "borders" before "border" for someone who typed that.
        let exact: Set<String>
        let keywords: Set<String>, nameWords: [String], keys: [String], more: [String], summary: [String], endings: Set<String>
        init(_ tool: Tool) {
            nameWords = split(tool.name)
            name = nameWords.joined(separator: " ")
            short = nameWords.filter { !stop.contains($0) }.joined(separator: " ")
            exact = Set(tool.keywords.map(plain))
            keywords = Set(tool.keywords.map { split($0).filter { !stop.contains($0) }.joined(separator: " ") })
            keys = tool.keywords.flatMap(split)
            more = split(ToolSearch.more[tool.id.rawValue] ?? "")
            summary = split(tool.summary)
            endings = Set(tool.input.kinds.flatMap(\.extensions).flatMap(split))
        }
    }
    private static let entries: [ToolID: Entry] = Dictionary(uniqueKeysWithValues: Catalog.all.map { ($0.id, Entry($0)) })

    /// True for a change into a PDF, false for one out of it. People say what they have first, unless they say "from".
    /// "Add text to a PDF" isn't a change.
    private static func intoPDF(_ typed: [String]) -> Bool? {
        guard !typed.contains(where: adding.contains) else { return nil }
        let said = typed.filter { pdf.contains($0) || from.contains($0) || !(stop.contains($0) || soft.contains($0)) }
        guard let p = said.firstIndex(where: pdf.contains) else { return nil }
        if let i = said.firstIndex(where: from.contains), i + 1 < said.count { return !pdf.contains(said[i + 1]) }
        let before = p > 0, after = p + 1 < said.count
        return before == after ? nil : before
    }

    private static func score(_ w: String, _ tool: Tool, _ e: Entry) -> Int {
        if e.nameWords.contains(w) { return 60 }
        if e.nameWords.contains(where: { $0.hasPrefix(w) }) { return 45 }
        if e.keys.contains(w) || e.more.contains(w) { return 40 }
        if e.keys.contains(where: { $0.hasPrefix(w) }) || e.more.contains(where: { $0.hasPrefix(w) }) { return 28 }
        if e.endings.contains(w) { return 24 }
        // "scanning" for "scan". Scripts like Hebrew and Chinese also put small words in front, so there it can sit anywhere.
        let far = isFar(w)
        if (e.nameWords + e.keys + e.more).contains(where: { far ? $0.count > 1 && isFar($0) && w.contains($0) : $0.count > 3 && w.count - $0.count <= 3 && w.hasPrefix($0) }) { return 20 }
        if e.summary.contains(where: { $0.hasPrefix(w) }) { return 15 }
        if w.count >= 4, (e.nameWords + e.keys + e.more).contains(where: { abs($0.count - w.count) <= 1 && close($0, w) }) { return 10 }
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
    static func fold(_ s: String) -> String { String(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).lowercased().map { bare[$0] ?? $0 }) }
    /// Letters that folding leaves alone, because they aren't a letter with an accent.
    private static let bare: [Character: Character] = ["ı": "i", "ł": "l", "ø": "o", "đ": "d"]
    private static func plain(_ s: String) -> String { fold(s).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Plain words: no accents, no capitals, "pages" as "page". "pdf转word" is three words, even without a space.
    static func split(_ s: String) -> [String] {
        var out: [String] = [], word = ""
        func close() { if !word.isEmpty { out.append(word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word) }; word = "" }
        for c in fold(s) {
            guard c.isLetter || c.isNumber else { close(); continue }
            if let last = word.last, isFar(String(last)) != isFar(String(c)) { close() }
            word.append(c)
        }
        close()
        return out
    }
    /// True for Hebrew, Arabic, Hindi, Chinese and the other scripts after them.
    private static func isFar(_ w: String) -> Bool { (w.unicodeScalars.first?.value ?? 0) >= 0x590 }
}
