import Foundation
import ToolModel

/// What the page grid lets people do. It depends on the tool.
enum GridMode: Equatable {
    case extract, delete, duplicate, reorder, rotate
    init(_ id: ToolID) {
        switch id {
        case "delete-pages": self = .delete
        case "duplicate-pages": self = .duplicate
        case "reorder": self = .reorder
        case "rotate": self = .rotate
        default: self = .extract
        }
    }
    enum Action: Hashable, CaseIterable { case turnLeft, turnRight, duplicate, move, delete }
    var actions: [Action] {
        switch self {
        case .extract, .delete, .duplicate: []
        case .reorder: [.turnRight, .duplicate, .move, .delete]
        case .rotate: [.turnLeft, .turnRight]
        }
    }
    var canDrag: Bool { self == .reorder }
    /// Tools that act on selected pages of the original, rather than on a new page order.
    var usesSelection: Bool { self == .extract || self == .delete || self == .duplicate }
    var hint: String {
        switch self {
        case .extract: "Tap the pages to save"
        case .delete: "Tap the pages to remove"
        case .duplicate: "Tap the pages to copy"
        case .reorder: "Press and hold a page, then drag"
        case .rotate: "Turn every page, or tap some first"
        }
    }
}

/// The pages shown in the grid, in order, with turns and copies, and what is selected.
struct GridPages: Equatable {
    struct Item: Identifiable, Hashable {
        /// Unique in the grid, so copies of the same page can be told apart.
        let id: Int
        let source: Int
        var rotation = 0
    }
    let pageCount: Int
    private(set) var items: [Item]
    private(set) var selected: Set<Int> = []
    private var nextID: Int

    init(pageCount: Int) {
        self.pageCount = pageCount
        items = (0..<max(0, pageCount)).map { Item(id: $0, source: $0) }
        nextID = max(0, pageCount)
    }

    var slots: [PageSlot] { items.map { PageSlot(source: $0.source, rotation: $0.rotation) } }
    /// Selected pages of the original, first to last.
    var selection: [Int] { Set(items.filter { selected.contains($0.id) }.map(\.source)).sorted() }
    var allSelected: Bool { !items.isEmpty && selected.count == items.count }
    var isChanged: Bool { items.count != pageCount || items.enumerated().contains { $0.offset != $0.element.source || $0.element.rotation != 0 } }

    mutating func setSelected(_ ids: Set<Int>) { selected = ids.intersection(items.map(\.id)) }
    mutating func toggleAll() { selected = allSelected ? [] : Set(items.map(\.id)) }

    /// Turns the selected pages, or all of them if none are selected.
    mutating func rotate(by degrees: Int) {
        for i in items.indices where selected.isEmpty || selected.contains(items[i].id) {
            items[i].rotation = ((items[i].rotation + degrees) % 360 + 360) % 360
        }
    }
    /// Puts a copy after each selected page and selects the copies.
    mutating func duplicate() {
        var out: [Item] = [], copies: Set<Int> = []
        out.reserveCapacity(items.count + selected.count)
        for item in items {
            out.append(item)
            if selected.contains(item.id) {
                out.append(Item(id: nextID, source: item.source, rotation: item.rotation)); copies.insert(nextID); nextID += 1
            }
        }
        items = out; selected = copies
    }
    var canDelete: Bool { !selected.isEmpty && selected.count < items.count }
    mutating func delete() { guard canDelete else { return }; items.removeAll { selected.contains($0.id) }; selected = [] }

    /// Takes the order from a drag. If a selected page was dragged, the other selected pages gather around it in order.
    mutating func reorder(to ids: [Int], dragged: Int?) {
        guard ids.count == items.count else { return }
        let table = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var order = ids.compactMap { table[$0] }
        guard order.count == items.count else { return }
        if let dragged, selected.contains(dragged), selected.count > 1, let at = order.firstIndex(where: { $0.id == dragged }) {
            let before = order[..<at].filter { !selected.contains($0.id) }
            let after = order[(at + 1)...].filter { !selected.contains($0.id) }
            order = Array(before) + items.filter { selected.contains($0.id) } + Array(after)
        }
        items = order
    }
    enum Move { case start, earlier, later, end }
    /// Moves the selected pages together, without dragging.
    mutating func move(_ to: Move) {
        guard !selected.isEmpty else { return }
        let chosen = items.filter { selected.contains($0.id) }
        var rest = items.filter { !selected.contains($0.id) }
        guard let first = items.firstIndex(where: { selected.contains($0.id) }) else { return }
        // How many unselected pages come before the block now.
        let position = items[..<first].count
        let at: Int = switch to {
        case .start: 0
        case .earlier: max(0, position - 1)
        case .later: min(rest.count, position + 1)
        case .end: rest.count
        }
        rest.insert(contentsOf: chosen, at: at)
        items = rest
    }

    func payload(_ mode: GridMode) -> ToolPayload { mode.usesSelection ? .selection(selection) : .pages(slots) }
    func canRun(_ mode: GridMode) -> Bool {
        switch mode {
        case .extract, .duplicate: !selected.isEmpty
        case .delete: canDelete
        case .reorder, .rotate: isChanged
        }
    }
    /// Why the button is grey, if the reason isn't obvious.
    func problem(_ mode: GridMode) -> String? { mode == .delete && allSelected ? "A PDF needs at least one page. Leave one out." : nil }
    func buttonTitle(_ mode: GridMode, action: String) -> String {
        let n = selected.count, pages = n == 1 ? "1 page" : "\(n) pages"
        return mode.usesSelection && n > 0 ? "\(action) \(pages)" : mode.usesSelection ? "\(action) pages" : action
    }
}
