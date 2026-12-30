import Foundation

/// Runs work that holds its thread for long, such as Vision's, one piece at a time for the whole app.
///
/// Swift has only about as many threads as the phone has cores, and starts no others when they wait. Vision waits inside
/// `perform` for helpers that need one of those same slots. When a few jobs called it from Swift's threads at once, every slot
/// was waiting and no helper could ever start. Here the work gets a queue with a thread of its own, and the job that asked is
/// suspended, which holds no thread. The work itself never waits for a job, so nothing can wait in a circle.
final class SlowWork: @unchecked Sendable {
    private let queue: DispatchQueue, clock: DispatchQueue
    private let slice: Double, slices: Int, late: any Error, places: Int
    private let lock = NSLock()
    private var open: [Int: (any Error) -> Void] = [:]
    private var last = 0, step = 0, held = 0, isStuck = false

    /// A step that takes longer than `limit` seconds counts as stuck. Everyone waiting then gets `late`, and so does everyone who
    /// comes before the step returns after all. `places` is how many threads may wait in `runInPlace` at once.
    init(_ label: String, limit: Double, late: any Error, places: Int = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)) {
        queue = DispatchQueue(label: label, qos: .userInitiated, autoreleaseFrequency: .workItem)
        clock = DispatchQueue(label: label + ".clock", qos: .userInitiated)
        // Counted in slices, because time runs on while the app is paused in the background.
        slices = 20; slice = limit / 20
        self.late = late; self.places = places
    }

    /// Waits without holding a thread. Cancelling the task ends the wait at once and tells the work to stop.
    func run<T>(_ work: @escaping (Turn<T>) throws -> T) async throws -> T {
        let turn = Turn(self, work)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in add(turn) { c.resume(with: $0) } }
        } onCancel: { turn.end(.failure(CancellationError())) }
    }

    /// For callers that can't suspend. It holds the caller's thread, so there must always be one left over for the work's own helpers.
    /// Whoever would take the last one gets `busy` instead of a place.
    func runInPlace<T>(busy: any Error, _ work: @escaping (Turn<T>) throws -> T) throws -> T {
        guard take() else { throw busy }
        defer { lock.withLock { held -= 1 } }
        let turn = Turn(self, work), done = DispatchSemaphore(value: 0)
        add(turn) { _ in done.signal() }
        while done.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            if Task.isCancelled { turn.end(.failure(CancellationError())) }
        }
        guard let result = turn.outcome else { throw CancellationError() }
        return try result.get()
    }
    private func take() -> Bool {
        lock.withLock {
            guard held < places else { return false }
            held += 1
            return true
        }
    }

    private func add<T>(_ turn: Turn<T>, _ done: @escaping (Result<T, any Error>) -> Void) {
        guard turn.listen(done) else { return }
        let id: Int? = lock.withLock {
            if isStuck { return nil }
            last += 1
            open[last] = { turn.end(.failure($0)) }
            return last
        }
        guard let id else { turn.end(.failure(late)); return }
        queue.async { [self] in
            turn.perform()
            lock.withLock { open[id] = nil; step += 1; isStuck = false }
        }
    }

    fileprivate func startClock() {
        let n: Int = lock.withLock { step += 1; return step }
        look(n, slices)
    }
    private func look(_ n: Int, _ left: Int) {
        clock.asyncAfter(deadline: .now() + slice) { [weak self] in self?.tick(n, left - 1) }
    }
    private func tick(_ n: Int, _ left: Int) {
        let waiting: [(any Error) -> Void] = lock.withLock {
            guard step == n, left <= 0 else { return [] }
            isStuck = true
            return Array(open.values)
        }
        for fail in waiting { fail(late) }
        if left > 0, lock.withLock({ step == n }) { look(n, left) }
    }

    /// One piece of work, from the moment it's asked for until it has an outcome.
    final class Turn<T>: @unchecked Sendable {
        private let owner: SlowWork, lock = NSLock()
        /// Let go as soon as there is an outcome, because it can hold a large picture.
        private var work: ((Turn<T>) throws -> T)?
        private var done: ((Result<T, any Error>) -> Void)?, stop: (() -> Void)?, result: Result<T, any Error>?

        fileprivate init(_ owner: SlowWork, _ work: @escaping (Turn<T>) throws -> T) { self.owner = owner; self.work = work }
        fileprivate var outcome: Result<T, any Error>? { lock.withLock { result } }

        /// Call this before each long step, with a way to end that step early. Throws if nobody waits for the outcome anymore.
        func step(_ stop: @escaping () -> Void) throws {
            let go: Bool = lock.withLock {
                guard result == nil else { return false }
                self.stop = stop
                return true
            }
            guard go else { throw CancellationError() }
            owner.startClock()
        }
        func check() throws { if outcome != nil { throw CancellationError() } }

        /// False if it's over already.
        fileprivate func listen(_ done: @escaping (Result<T, any Error>) -> Void) -> Bool {
            let over: Result<T, any Error>? = lock.withLock {
                if result == nil { self.done = done }
                return result
            }
            if let over { done(over) }
            return over == nil
        }
        fileprivate func perform() {
            guard let work = lock.withLock({ self.work }) else { return }
            end(Result { try work(self) })
        }
        /// Only the first outcome counts.
        fileprivate func end(_ outcome: Result<T, any Error>) {
            let (tell, halt): (((Result<T, any Error>) -> Void)?, (() -> Void)?) = lock.withLock {
                guard result == nil else { return (nil, nil) }
                result = outcome
                defer { done = nil; stop = nil; work = nil }
                return (done, stop)
            }
            if case .failure = outcome { halt?() }
            tell?(outcome)
        }
    }
}
