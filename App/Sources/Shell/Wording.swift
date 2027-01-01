import Foundation
import ToolModel

/// The short lines that describe files and dates.
enum Wording {
    /// "38 MB". Whole numbers from 10 up, because nobody needs the decimals.
    static func size(_ bytes: Int) -> String {
        let units: [(Double, String)] = [(1e9, "GB"), (1e6, "MB"), (1e3, "KB")]
        let n = Double(max(0, bytes))
        // 999,960 bytes would round to "1,000 KB", so pick the unit after rounding.
        guard let unit = units.first(where: { n / $0.0 >= 0.9995 }) else { return bytes > 0 ? "1 KB" : "0 KB" }
        let v = n / unit.0
        return "\(v.formatted(.number.precision(.fractionLength(0...(v < 9.95 ? 1 : 0))))) \(unit.1)"
    }
    /// "1 page" or "14 pages".
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

    /// "14 pages, 38 MB", with whatever is known.
    static func facts(pages: Int?, bytes: Int, extra: String? = nil) -> String {
        [pages.map { count($0, "page", "pages") }, size(bytes), extra].compactMap { $0 }.joined(separator: ", ")
    }

    /// What to say when some of the chosen files didn't make it in. Nil if all of them did.
    static func leftOut(photos: Int, otherKinds: Int) -> String? {
        let lines = [photos > 0 ? "\(count(photos, "photo", "photos")) couldn't be loaded. Check your connection and add \(photos == 1 ? "it" : "them") again" : nil,
                     otherKinds > 0 ? "\(count(otherKinds, "file was", "files were")) left out. This tool can't open that kind" : nil].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: ". ")
    }
    /// What to say when a tool got more files than it takes.
    static func overLimit(_ n: Int, max: Int) -> String? {
        n > 0 ? "\(count(n, "file was", "files were")) left out. This tool takes \(max == 1 ? "one file at a time" : "up to \(max) files")" : nil
    }

    /// Files by name if there is one, by number if there are more.
    private static func files(_ names: [String]) -> String { names.count == 1 ? names[0] : count(names.count, "file", "files") }
    static func deleted(_ names: [String]) -> String { "\(files(names)) \(names.count == 1 ? "was" : "were") deleted" }
    static func notBroughtBack(_ names: [String]) -> String { "\(files(names)) couldn't be brought back. Tap Undo to try again" }
    static func added(_ names: [String]) -> String { "\(files(names)) \(names.count == 1 ? "was" : "were") added to Files" }
    /// What was shared is still waiting, so there is nothing to share again.
    static func stillWaiting(_ names: [String]) -> String { "\(files(names)) couldn't be added. Free up some space, then open PDF 100 again" }

    /// "today", "yesterday", "Monday", then a date.
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        let f = DateFormatter()
        f.calendar = calendar; f.locale = calendar.locale ?? .current; f.timeZone = calendar.timeZone
        if days < 7 { f.dateFormat = "EEEE" } else {
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            f.setLocalizedDateFormatFromTemplate(sameYear ? "dMMM" : "dMMMyyyy")
        }
        return f.string(from: date)
    }

    /// The everyday word in a search result that matched, for "Also called shrink, reduce size". Nil if the name itself matched.
    static func nicknames(of tool: Tool, matching query: String) -> (match: String, others: [String])? {
        let q = fold(query)
        guard q.count > 1, !fold(tool.name).contains(q), let hit = tool.keywords.first(where: { k in fold(k).split(separator: " ").contains { $0.hasPrefix(q) } || fold(k).hasPrefix(q) }) else { return nil }
        return (hit, Array(tool.keywords.filter { $0 != hit }.prefix(2)))
    }
    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")).trimmingCharacters(in: .whitespaces) }
}

/// Links that open the app: pdf100://tool/compress
enum DeepLink {
    static func tool(in url: URL) -> ToolID? {
        guard url.scheme?.lowercased() == "pdf100", url.host()?.lowercased() == "tool" else { return nil }
        let id = ToolID(rawValue: url.lastPathComponent.lowercased())
        return Catalog.tool(id)?.id
    }
    static func url(for tool: ToolID) -> URL? { URL(string: "pdf100://tool/\(tool.rawValue)") }
}

/// A web address as people type it: "example.com/report.pdf".
enum WebAddress {
    static func url(from typed: String) -> URL? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let full: String
        if let r = t.range(of: "://") { full = "https" + t[r.lowerBound...]; guard ["http", "https"].contains(t[..<r.lowerBound].lowercased()) else { return nil } } else { full = "https://" + t }
        guard let url = URL(string: full), let host = url.host(), host.contains("."), !host.hasSuffix(".") else { return nil }
        return url
    }
}

/// The tools a person used, so Home can offer them again.
struct ToolHistory: Codable, Equatable, Sendable {
    private(set) var last: [String] = []
    private(set) var counts: [String: Int] = [:]
    static let kept = 12

    mutating func record(_ id: ToolID) {
        last.removeAll { $0 == id.rawValue }
        last.insert(id.rawValue, at: 0)
        last = Array(last.prefix(Self.kept))
        counts[id.rawValue, default: 0] += 1
    }
    /// The last tools, newest first. Ones that no longer exist are skipped.
    func recent(_ n: Int = 3) -> [Tool] { Array(last.compactMap { Catalog.tool(ToolID(rawValue: $0)) }.prefix(n)) }
    /// The tools used most, filled up with the ones most people need.
    func quick(_ n: Int = 3) -> [Tool] {
        let mine = counts.filter { $0.value > 1 }.sorted { $0.value != $1.value ? $0.value > $1.value : (last.firstIndex(of: $0.key) ?? 99) < (last.firstIndex(of: $1.key) ?? 99) }
        var out: [Tool] = []
        for id in mine.map(\.key) + ["merge", "compress", "sign"] where !out.contains(where: { $0.id.rawValue == id }) {
            if let tool = Catalog.tool(ToolID(rawValue: id)) { out.append(tool) }
        }
        return Array(out.prefix(n))
    }
}

/// The last things searched for, newest first.
struct SearchHistory: Codable, Equatable, Sendable {
    private(set) var words: [String] = []
    mutating func record(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count > 1 else { return }
        words.removeAll { $0.lowercased() == q.lowercased() }
        words = Array(([q] + words).prefix(5))
    }
    mutating func clear() { words = [] }
}
