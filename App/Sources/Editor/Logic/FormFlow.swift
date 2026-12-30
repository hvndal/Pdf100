import Foundation
import ToolModel

/// What someone typed into a form, and the order to walk through its fields.
struct FormFlow: Equatable {
    private(set) var fields: [FormField]
    private(set) var values: [String: String]
    private let original: [String: String]
    /// Which option each round button stands for, by box.
    private let picks: [String: String]

    init(_ all: [FormField]) {
        fields = Self.ordered(all)
        var v: [String: String] = [:]
        for f in all where v[f.id]?.isEmpty ?? true { v[f.id] = f.value }
        values = v; original = v
        var p: [String: String] = [:]
        for (id, boxes) in Dictionary(grouping: all, by: \.id) {
            // Boxes and options come in the same order. If the numbers differ, no guess is made and the list of options is shown.
            guard !id.isEmpty, case let .radio(options)? = boxes.first?.kind, options.count == boxes.count else { continue }
            for (box, option) in zip(boxes, options) { p[Self.key(box)] = option }
        }
        picks = p
    }
    /// The option a round button stands for. Nil if that isn't clear.
    func option(_ f: FormField) -> String? { picks[Self.key(f)] }
    /// Top to bottom and left to right, page by page. Fields that are roughly on one line count as one row.
    static func ordered(_ all: [FormField]) -> [FormField] {
        var out: [FormField] = []
        for page in Set(all.map(\.page)).sorted() {
            var rows: [[FormField]] = []
            for f in all.filter({ $0.page == page }).sorted(by: { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }) {
                if let first = rows.last?.first, abs(first.rect.midY - f.rect.midY) < min(first.rect.height, f.rect.height) * 0.5 { rows[rows.count - 1].append(f) } else { rows.append([f]) }
            }
            out += rows.flatMap { $0.sorted { $0.rect.x < $1.rect.x } }
        }
        return out
    }

    static func canFill(_ f: FormField) -> Bool {
        if f.isReadOnly { return false }
        switch f.kind { case .signature, .button: return false; default: return true }
    }
    var fillable: [FormField] { fields.filter(Self.canFill) }
    func value(_ f: FormField) -> String { values[f.id] ?? "" }
    static func isOn(_ value: String) -> Bool { !value.isEmpty && value != "Off" }

    /// Several boxes can belong to one field, so the box is told apart by its place as well.
    static func key(_ f: FormField) -> String { "\(f.id)|\(f.page)|\(Int(f.rect.x))|\(Int(f.rect.y))" }
    func next(after f: FormField?, by step: Int = 1) -> FormField? {
        // All buttons of one group are a single stop.
        var seen: Set<String> = []
        let list = fillable.filter { if case .radio = $0.kind { return seen.insert($0.id).inserted }; return true }
        guard !list.isEmpty else { return nil }
        guard let f, let i = list.firstIndex(where: { Self.key($0) == Self.key(f) }) ?? list.firstIndex(where: { $0.id == f.id }) else { return step > 0 ? list.first : list.last }
        let n = i + step
        return list.indices.contains(n) ? list[n] : nil
    }

    mutating func set(_ f: FormField, _ value: String) { if Self.canFill(f) { values[f.id] = value } }
    /// The choices of a list that are on.
    func chosen(_ f: FormField) -> [String] {
        let v = value(f)
        return f.allowsSeveral ? v.split(separator: "\n").map(String.init) : v.isEmpty ? [] : [v]
    }
    /// Picks from a list. Lists that take several choices keep the others, in the order of the form.
    mutating func pick(_ f: FormField, _ option: String) {
        guard f.allowsSeveral, case let .choice(options) = f.kind else { set(f, option); return }
        var now = chosen(f)
        if let i = now.firstIndex(of: option) { now.remove(at: i) } else { now.append(option) }
        let before = original[f.id] ?? ""
        // The same choices in another order are no change.
        if Set(now) == Set(before.split(separator: "\n").map(String.init)) { set(f, before); return }
        set(f, (options.filter(now.contains) + now.filter { !options.contains($0) }).joined(separator: "\n"))
    }
    /// Ticking a box and unticking it again leaves no change behind.
    mutating func toggle(_ f: FormField) {
        let old = original[f.id] ?? ""
        set(f, Self.isOn(value(f)) ? (Self.isOn(old) ? "Off" : old) : (Self.isOn(old) ? old : "On"))
    }

    /// Only what was changed, so everything else in the form keeps the look it had.
    var changes: [String: String] { values.filter { original[$0.key] != $0.value } }
    var filledCount: Int { Set(fillable.filter { Self.isOn(value($0)) }.map(\.id)).count }
    var fieldCount: Int { Set(fillable.map(\.id)).count }
}
