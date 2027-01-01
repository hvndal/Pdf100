import Foundation

/// Numbers as other keyboards write them. Arabic, Persian, Hindi and Bengali keyboards type digits of their own, and `Int` and `Double` read only 0 to 9.
public enum TypedDigits {
    /// The same text with 0 to 9, a point for decimals and commas between entries.
    public static func plain(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { !$0.isASCII }) else { return s }
        var out = ""
        for c in s.unicodeScalars {
            // Only digits that count in tens. Words for numbers and signs such as "½" stay as they are.
            if c.properties.numericType == .decimal, let v = c.properties.numericValue { out += String(Int(v)); continue }
            switch c {
            case "\u{066B}": out += "."
            case "\u{066C}": break
            case "\u{060C}", "\u{FF0C}", "\u{3001}": out += ","
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }
}

/// Reads page lists such as "1-3, 8, 10-" typed by people. Pages are one-based in text and zero-based in results.
public enum PageSelection {
    public struct Problem: Error, Equatable { public let message: String }

    /// Each page once, in the order typed. An empty string means every page. Also accepts "odd", "even", "last" and reversed ranges such as "5-1".
    public static func parse(_ text: String, pageCount: Int) throws -> [Int] {
        let trimmed = TypedDigits.plain(text).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed != "all" else { return Array(0..<pageCount) }
        var out: [Int] = []
        for piece in trimmed.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let part = piece.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: " to ", with: "-")
            if part.isEmpty { continue }
            if part == "odd" { out += stride(from: 0, to: pageCount, by: 2); continue }
            if part == "even" { out += stride(from: 1, to: pageCount, by: 2); continue }
            let ends = part.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            func number(_ s: String, _ fallback: Int) throws -> Int {
                if s.isEmpty { return fallback }
                if s == "last" || s == "end" { return pageCount }
                guard let n = Int(s) else { throw Problem(message: "“\(s)” isn't a page number.") }
                guard n >= 1, n <= pageCount else { throw Problem(message: pageCount == 1 ? "This file has only 1 page." : "This file has pages 1 to \(pageCount).") }
                return n
            }
            switch ends.count {
            case 1: out.append(try number(ends[0], 1) - 1)
            case 2:
                let a = try number(ends[0], 1), b = try number(ends[1], pageCount)
                out += a <= b ? Array((a - 1)...(b - 1)) : Array((b - 1)...(a - 1)).reversed()
            default: throw Problem(message: "“\(part)” isn't a page range.")
            }
        }
        // "1-3, 2" names page 2 twice, but nobody wants it scaled or stamped twice.
        var seen: Set<Int> = []
        return out.filter { seen.insert($0).inserted }
    }

    /// Turns zero-based pages into short text: [0, 1, 2, 7] becomes "1-3, 8".
    public static func format(_ pages: [Int]) -> String {
        var out: [String] = [], i = 0
        while i < pages.count {
            var j = i
            while j + 1 < pages.count, pages[j + 1] == pages[j] + 1 { j += 1 }
            out.append(i == j ? "\(pages[i] + 1)" : "\(pages[i] + 1)-\(pages[j] + 1)")
            i = j + 1
        }
        return out.joined(separator: ", ")
    }
}
