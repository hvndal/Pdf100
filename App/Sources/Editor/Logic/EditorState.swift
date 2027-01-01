import Foundation
import ToolModel

/// How a rubber stamp looks. It is drawn as shapes and letters while editing, and as a picture in the finished file.
struct StampDesign: Equatable, Hashable {
    var text: String
    /// A smaller second line, for example the date.
    var detail: String?
    var color: String

    struct Preset: Identifiable, Equatable { let id, title, text: String; let color: String; var hasDate = false }
    static let presets: [Preset] = [
        Preset(id: "approved", title: "Approved", text: "APPROVED", color: "#1F8A5B"), Preset(id: "confidential", title: "Confidential", text: "CONFIDENTIAL", color: "#C2183C"),
        Preset(id: "paid", title: "Paid", text: "PAID", color: "#1F5FBF"), Preset(id: "draft", title: "Draft", text: "DRAFT", color: "#6F6C72"),
        Preset(id: "date", title: "Date", text: "", color: "#1B1A1C", hasDate: true),
    ]
    init(text: String, detail: String? = nil, color: String) { self.text = text; self.detail = detail; self.color = color }
    init(_ p: Preset, on date: Date, color: String? = nil) {
        self.init(text: p.hasDate ? DateText.text(date, .medium).uppercased() : p.text, color: color ?? p.color)
    }
    /// Width for a height of 1. Letters are measured where fonts exist, so this takes their width for a size of 1.
    func aspect(textWidth: Double, detailWidth: Double) -> Double { max(1.2, (max(textWidth * Self.textSize, detailWidth * Self.detailSize) + 0.7) / Self.height(detail != nil)) }
    static let textSize = 1.0, detailSize = 0.5
    static func height(_ hasDetail: Bool) -> Double { hasDetail ? 2.15 : 1.6 }
}

enum DateText {
    enum Style: String, CaseIterable, Identifiable { case short, medium, long, iso; var id: String { rawValue } }
    static func text(_ date: Date, _ style: Style, locale: Locale = .current, zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = locale; f.timeZone = zone
        switch style {
        case .short: f.dateStyle = .short
        case .medium: f.dateStyle = .medium
        case .long: f.dateStyle = .long
        case .iso: f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        }
        return f.string(from: date)
    }
}

/// Everything placed on the pages so far. One value, so undo can go back to any earlier one.
struct EditorState: Equatable {
    var marks: [PageMark] = []
    /// Designs of the marks that are stamps, by mark.
    var stamps: [UUID: StampDesign] = [:]

    subscript(id: UUID?) -> PageMark? { id.flatMap { i in marks.first { $0.id == i } } }
    func on(_ page: Int) -> [PageMark] { marks.filter { $0.page == page } }
    var pages: Set<Int> { Set(marks.map(\.page)) }

    mutating func put(_ m: PageMark) { if let i = marks.firstIndex(where: { $0.id == m.id }) { marks[i] = m } else { marks.append(m) } }
    mutating func remove(_ ids: Set<UUID>) { marks.removeAll { ids.contains($0.id) }; for id in ids { stamps[id] = nil } }

    /// Something that was deleted, with all it takes to put it back.
    struct Deleted: Equatable { let mark: PageMark; let stamp: StampDesign?; let index: Int }
    func deleted(_ id: UUID) -> Deleted? { marks.firstIndex { $0.id == id }.map { Deleted(mark: marks[$0], stamp: stamps[id], index: $0) } }
    /// Puts it back between the same neighbors, as far as those still exist. Does nothing if it is there already.
    mutating func restore(_ d: Deleted) {
        guard self[d.mark.id] == nil else { return }
        marks.insert(d.mark, at: min(d.index, marks.count))
        stamps[d.mark.id] = d.stamp
    }

    /// Copies a mark to other pages. A page that already has the same mark in the same place is left alone.
    @discardableResult mutating func spread(_ id: UUID, to pages: [Int], size: (Int) -> CGSize) -> Int {
        guard let m = self[id] else { return 0 }
        var added = 0
        for p in pages where p != m.page {
            let c = MarkGeometry.copy(m, to: p, from: size(m.page), size: size(p))
            if on(p).contains(where: { $0.kind == c.kind && $0.rotation == c.rotation && abs($0.rect.x - c.rect.x) < 0.5 && abs($0.rect.y - c.rect.y) < 0.5 }) { continue }
            marks.append(c)
            if let s = stamps[id] { stamps[c.id] = s }
            added += 1
        }
        return added
    }
    /// Rubs out what a finger passes over. Pen lines are cut where they are touched, everything else goes as a whole.
    mutating func erase(at p: PageMark.Point, page: Int, reach: Double) {
        var kept: [PageMark] = []
        for m in marks {
            guard m.page == page, MarkGeometry.hits(m, p, reach: reach) else { kept.append(m); continue }
            guard case let .ink(strokes) = m.kind else { stamps[m.id] = nil; continue }
            let rest = strokes.flatMap { s in Self.cut(s, at: p, reach: reach + s.width / 2) }
            guard let box = PageMark.Rect(around: rest.flatMap(\.points)) else { continue }
            var n = m; n.kind = .ink(rest); n.rect = box; kept.append(n)
        }
        marks = kept
    }
    static func cut(_ s: PageMark.Stroke, at p: PageMark.Point, reach: Double) -> [PageMark.Stroke] {
        var out: [PageMark.Stroke] = [], run: [PageMark.Point] = []
        func end() { if run.count > 1 { out.append(PageMark.Stroke(points: run, width: s.width)) }; run = [] }
        for q in s.points { if hypot(q.x - p.x, q.y - p.y) <= reach { end() } else { run.append(q) } }
        end()
        return out
    }
}

/// Words that depend on what was placed.
enum EditorWords {
    static func button(_ mode: MarkMode, action: String, count: Int) -> String {
        guard mode == .redact else { return action }
        return count == 0 ? "Redact" : count == 1 ? "Redact 1 area" : "Redact \(count) areas"
    }
    static func confirm(_ count: Int) -> String { count == 1 ? "Remove 1 area for good?" : "Remove \(count) areas for good?" }
    static func pageHasMarks(_ count: Int) -> String { count == 0 ? "Nothing placed yet" : count == 1 ? "1 thing placed" : "\(count) things placed" }
    static func found(_ count: Int, new: Int) -> String {
        if count == 0 { return "No matches in this file." }
        if new == 0 { return "All matches are already marked." }
        return new == 1 ? "1 match marked." : "\(new) matches marked."
    }
    /// Under the crop preview. Drawing all pages of a long file takes a while, and until then it doesn't claim to show them all.
    static func layers(_ shown: Int, of count: Int) -> String {
        guard count > 40, shown < count else { return "All pages are shown on top of each other, so you can see what gets cut off." }
        return shown <= 1 ? "Putting all pages on top of each other, so you can see what gets cut off." : "\(shown) of \(count) pages are shown on top of each other so far. The others are being added."
    }
    /// What VoiceOver says for a mark.
    static func name(_ m: PageMark, stamp: StampDesign? = nil) -> String {
        if let stamp { return "Stamp, \(stamp.text.lowercased())" }
        switch m.kind {
        case let .text(t, _, _, _): return "Text, \(t)"
        case .image: return "Picture"
        case .ink: return "Drawing"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strikethrough: return "Strikethrough"
        case let .shape(s, _, _): return switch s { case .rectangle: "Rectangle"; case .ellipse: "Oval"; case .line: "Line"; case .arrow: "Arrow" }
        case let .note(t): return t.isEmpty ? "Empty note" : "Note, \(t)"
        case .check: return "Check mark"
        case .cross: return "Cross"
        case .redact: return "Area to redact"
        case let .replaceText(old, new): return new.isEmpty ? "Deleted text, \(old)" : "Changed text, \(new)"
        case let .replaceImage(d): return d == nil ? "Deleted picture" : "Replaced picture"
        case .crop: return "Crop frame"
        }
    }
}
