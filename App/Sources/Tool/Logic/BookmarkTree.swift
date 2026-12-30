import Foundation
import ToolModel

/// Chapters as a flat list with levels, which is how they are shown and edited.
struct BookmarkTree: Equatable {
    struct Item: Identifiable, Hashable {
        let id: UUID
        var title: String
        /// Zero-based.
        var page: Int
        var level: Int
    }
    private(set) var items: [Item] = []
    static let deepest = 8

    init(_ bookmarks: [Bookmark] = []) {
        func walk(_ list: [Bookmark], _ level: Int) { for b in list { items.append(Item(id: b.id, title: b.title, page: b.page, level: level)); walk(b.children, min(level + 1, Self.deepest)) } }
        walk(bookmarks, 0)
    }
    var bookmarks: [Bookmark] {
        var i = 0
        func take(_ level: Int) -> [Bookmark] {
            var out: [Bookmark] = []
            while i < items.count, items[i].level >= level {
                let item = items[i]; i += 1
                out.append(Bookmark(title: item.title, page: item.page, children: take(item.level + 1), id: item.id))
            }
            return out
        }
        return take(0)
    }

    /// The item and everything under it.
    func block(at i: Int) -> Range<Int> {
        var end = i + 1
        while end < items.count, items[end].level > items[i].level { end += 1 }
        return i..<end
    }
    func index(_ id: UUID) -> Int? { items.firstIndex { $0.id == id } }
    func canIndent(_ id: UUID) -> Bool { index(id).map { $0 > 0 && items[$0].level <= items[$0 - 1].level && items[$0].level < Self.deepest } ?? false }
    func canOutdent(_ id: UUID) -> Bool { index(id).map { items[$0].level > 0 } ?? false }
    mutating func indent(_ id: UUID) { guard canIndent(id), let i = index(id) else { return }; for k in block(at: i) { items[k].level += 1 } }
    mutating func outdent(_ id: UUID) { guard canOutdent(id), let i = index(id) else { return }; for k in block(at: i) { items[k].level -= 1 } }

    /// Adds after everything under `id`, on the same level, or at the end.
    @discardableResult mutating func add(title: String, page: Int, after id: UUID? = nil) -> UUID {
        let new = UUID()
        if let id, let i = index(id) { items.insert(Item(id: new, title: title, page: page, level: items[i].level), at: block(at: i).upperBound) } else {
            // Keeps the list in page order when it already is.
            let at = items.lastIndex { $0.page <= page && $0.level == 0 }.map { block(at: $0).upperBound } ?? 0
            items.insert(Item(id: new, title: title, page: page, level: 0), at: at)
        }
        return new
    }
    mutating func update(_ id: UUID, title: String, page: Int) { guard let i = index(id) else { return }; items[i].title = title; items[i].page = page }
    /// Removes one item. What was under it moves up a level.
    mutating func remove(_ id: UUID) {
        guard let i = index(id) else { return }
        for k in block(at: i).dropFirst() { items[k].level -= 1 }
        items.remove(at: i)
    }
    /// Moves an item with everything under it. `to` counts positions before the move, as SwiftUI's `onMove` does.
    mutating func move(from: Int, to: Int) {
        guard items.indices.contains(from), to >= 0, to <= items.count else { return }
        let r = block(at: from)
        guard !(r.lowerBound...r.upperBound).contains(to) else { return }
        let moved = Array(items[r])
        items.removeSubrange(r)
        items.insert(contentsOf: moved, at: to > from ? to - moved.count : to)
        repair()
    }
    /// No item may be more than one level below the one before it.
    private mutating func repair() {
        var last = -1
        var i = 0
        while i < items.count {
            let extra = items[i].level - (last + 1)
            if extra > 0 { for k in block(at: i) { items[k].level -= extra } }
            last = items[i].level; i += 1
        }
    }
    /// Untitled chapters aren't saved, so the button waits for a name.
    var problem: String? { items.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? "Give every chapter a name." : nil }
}
