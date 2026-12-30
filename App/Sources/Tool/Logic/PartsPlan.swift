import Foundation
import ToolModel

/// The ranges a file is cut into on the Split screen. Pages are zero-based.
struct PartsPlan: Equatable {
    struct Part: Identifiable, Equatable {
        let id: UUID
        var range: ClosedRange<Int>
        init(_ range: ClosedRange<Int>, id: UUID = UUID()) { self.id = id; self.range = range }
    }
    let pageCount: Int
    private(set) var parts: [Part]

    /// Starts with one cut in the middle, so the button already does something useful.
    init(pageCount: Int) {
        let count = max(1, pageCount)
        self.pageCount = count
        parts = count == 1 ? [Part(0...0)] : [Part(0...((count + 1) / 2 - 1)), Part(((count + 1) / 2)...(count - 1))]
    }
    init(pageCount: Int, ranges: [ClosedRange<Int>]) {
        let count = max(1, pageCount)
        self.pageCount = count
        parts = ranges.map { Part($0.clamped(to: 0...(count - 1))) }
    }

    var ranges: [ClosedRange<Int>] { parts.map(\.range) }
    /// Position of the first part that holds a page.
    func partIndex(ofPage page: Int) -> Int? { parts.firstIndex { $0.range.contains(page) } }
    /// Pages that end up in no file.
    var leftOut: [Int] { (0..<pageCount).filter { partIndex(ofPage: $0) == nil } }
    /// Pages that end up in more than one file.
    var repeated: [Int] { (0..<pageCount).filter { p in parts.filter { $0.range.contains(p) }.count > 1 } }
    /// True if a new file starts right after this page.
    func isCut(after page: Int) -> Bool { page < pageCount - 1 && partIndex(ofPage: page) != partIndex(ofPage: page + 1) }

    /// Tapping between two pages: cuts there, or joins the two parts again if they already meet there.
    mutating func toggleCut(after page: Int) {
        guard page >= 0, page < pageCount - 1 else { return }
        if let i = parts.firstIndex(where: { $0.range.contains(page) && $0.range.contains(page + 1) }) {
            let r = parts[i].range
            parts[i].range = r.lowerBound...page
            parts.insert(Part((page + 1)...r.upperBound), at: i + 1)
        } else if let a = parts.firstIndex(where: { $0.range.upperBound == page }), let b = parts.firstIndex(where: { $0.range.lowerBound == page + 1 }) {
            parts[a].range = parts[a].range.lowerBound...parts[b].range.upperBound
            parts.remove(at: b)
        }
    }

    /// Changes one part. A neighbor that touched it follows along, as long as it keeps at least one page.
    mutating func setRange(_ id: UUID, first: Int, last: Int) {
        guard let i = parts.firstIndex(where: { $0.id == id }) else { return }
        let limit = 0...(pageCount - 1)
        let a = min(max(first, limit.lowerBound), limit.upperBound), b = min(max(last, a), limit.upperBound)
        let old = parts[i].range
        parts[i].range = a...b
        if let n = parts.firstIndex(where: { $0.id != id && $0.range.lowerBound == old.upperBound + 1 }), parts[n].range.upperBound > b {
            parts[n].range = (b + 1)...parts[n].range.upperBound
        }
        if let p = parts.firstIndex(where: { $0.id != id && $0.range.upperBound == old.lowerBound - 1 }), parts[p].range.lowerBound < a {
            parts[p].range = parts[p].range.lowerBound...(a - 1)
        }
    }

    /// Uses the first gap if pages are left out, otherwise halves the longest part.
    @discardableResult mutating func add() -> Bool {
        if let start = leftOut.first {
            var end = start
            while end + 1 < pageCount, partIndex(ofPage: end + 1) == nil { end += 1 }
            let at = parts.firstIndex { $0.range.lowerBound > start } ?? parts.count
            parts.insert(Part(start...end), at: at)
            return true
        }
        guard let i = parts.indices.max(by: { parts[$0].range.count < parts[$1].range.count }), parts[i].range.count > 1 else { return false }
        let r = parts[i].range
        toggleCutInside(i, after: r.lowerBound + (r.count + 1) / 2 - 1)
        return true
    }
    private mutating func toggleCutInside(_ i: Int, after page: Int) {
        let r = parts[i].range
        parts[i].range = r.lowerBound...page
        parts.insert(Part((page + 1)...r.upperBound), at: i + 1)
    }
    var canAdd: Bool { !leftOut.isEmpty || parts.contains { $0.range.count > 1 } }
    /// The pages of a removed part are left out.
    mutating func remove(_ id: UUID) { if parts.count > 1 { parts.removeAll { $0.id == id } } }

    var buttonTitle: String { parts.count == 1 ? "Save 1 file" : "Split into \(parts.count) files" }
    /// "Pages 4 to 9" or "Page 4".
    static func label(_ r: ClosedRange<Int>) -> String { r.count == 1 ? "Page \(r.lowerBound + 1)" : "Pages \(r.lowerBound + 1) to \(r.upperBound + 1)" }
    /// What to know before running, or nil.
    var note: String? {
        if parts.isEmpty { return "Add a part first." }
        let out = leftOut, twice = repeated
        if !out.isEmpty { return "\(out.count == 1 ? "Page" : "Pages") \(PageSelection.format(out)) won't be in any file." }
        if !twice.isEmpty { return "\(twice.count == 1 ? "Page" : "Pages") \(PageSelection.format(twice)) will be in more than one file." }
        return nil
    }
}
