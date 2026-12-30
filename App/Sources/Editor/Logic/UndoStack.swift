import Foundation

/// Remembers earlier versions of a value, so every change can be taken back and done again.
struct UndoStack<Value: Equatable> {
    private(set) var value: Value
    private var past: [Value] = []
    private var future: [Value] = []
    let limit: Int

    init(_ value: Value, limit: Int = 100) { self.value = value; self.limit = limit }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Makes one step. Changing nothing isn't a step.
    @discardableResult mutating func change(_ edit: (inout Value) -> Void) -> Bool {
        var next = value
        edit(&next)
        guard next != value else { return false }
        past.append(value)
        if past.count > limit { past.removeFirst() }
        future = []
        value = next
        return true
    }
    /// Changes the value as part of the last step, for example while a color is still being picked.
    /// If that takes everything back, the step disappears.
    mutating func amend(_ edit: (inout Value) -> Void) {
        edit(&value)
        future = []
        if past.last == value { past.removeLast() }
    }
    @discardableResult mutating func undo() -> Bool {
        guard let last = past.popLast() else { return false }
        future.append(value); value = last
        return true
    }
    @discardableResult mutating func redo() -> Bool {
        guard let next = future.popLast() else { return false }
        past.append(value); value = next
        return true
    }
}
