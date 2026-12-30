import Dispatch
import Foundation

/// Runs nested work on a thread of its own. The threads that tools use have room for a few dozen nested tables, and a file could have more.
enum DeepStack {
    private static let mark = "PDF100.deep"
    /// Only touched by one thread at a time: the semaphore hands it over.
    private final class Box<T>: @unchecked Sendable {
        let work: () throws -> T
        var result: Result<T, Error>?
        init(_ work: @escaping () throws -> T) { self.work = work }
    }

    static func run<T>(_ work: @escaping () throws -> T) throws -> T {
        if Thread.current.threadDictionary[mark] != nil { return try work() }
        let box = Box(work), done = DispatchSemaphore(value: 0)
        let thread = Thread {
            Thread.current.threadDictionary[mark] = true
            box.result = Result { try box.work() }
            done.signal()
        }
        thread.stackSize = 16 << 20
        thread.qualityOfService = Thread.current.qualityOfService
        thread.start()
        done.wait()
        guard let result = box.result else { throw FormatError.truncated }
        return try result.get()
    }
}
