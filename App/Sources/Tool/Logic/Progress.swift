import Foundation

/// Turns raw progress into a bar that never jumps back and an honest guess of the time left.
struct ProgressTracker: Equatable {
    private(set) var fraction: Double?
    private(set) var started: Date
    /// When the current phase began. Some tools count pages twice, for example to read and then to write.
    private var phaseStart: Date
    private var phaseBase = 0.0
    private(set) var secondsLeft: Double?

    init(now: Date = Date()) { started = now; phaseStart = now }

    mutating func update(_ value: Double?, now: Date = Date()) {
        guard let value else { fraction = nil; secondsLeft = nil; return }
        let v = min(1, max(0, value))
        if let old = fraction {
            if v < old - 0.4 { phaseStart = now; phaseBase = v; secondsLeft = nil; fraction = v; return }
            fraction = max(old, v)
        } else { fraction = v; phaseStart = now; phaseBase = v }
        let done = (fraction ?? 0) - phaseBase, time = now.timeIntervalSince(phaseStart)
        guard done > 0.03, time > 1.5 else { return }
        let guess = time / done * (1 - (fraction ?? 0))
        secondsLeft = secondsLeft.map { $0 * 0.7 + guess * 0.3 } ?? guess
    }

    /// Shown once a job has run for five seconds.
    func note(now: Date = Date()) -> String? {
        guard now.timeIntervalSince(started) >= 5 else { return nil }
        guard let secondsLeft else { return "This one takes a while. Keep PDF 100 open until it finishes." }
        guard secondsLeft >= 3 else { return "Almost there." }
        return "\(TimeText.about(secondsLeft)) left. Keep PDF 100 open until it finishes."
    }
}

enum TimeText {
    /// "About 20 seconds", "About a minute", "About 3 minutes".
    static func about(_ seconds: Double) -> String {
        if seconds < 8 { return "About 5 seconds" }
        if seconds < 50 { return "About \(Int((seconds / 10).rounded(.up)) * 10) seconds" }
        if seconds < 90 { return "About a minute" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "About \(minutes) minutes" }
        let hours = Int((seconds / 3600).rounded())
        return hours <= 1 ? "About an hour" : "About \(hours) hours"
    }
}

/// Remembers how long each tool takes per page on this iPhone, so the estimate before a job is based on real runs.
struct SpeedLog {
    var defaults: UserDefaults = .standard
    private func key(_ tool: String) -> String { "speed.\(tool)" }
    func record(_ tool: String, seconds: Double, pages: Int) {
        guard pages > 0, seconds > 0 else { return }
        let each = seconds / Double(pages), old = defaults.double(forKey: key(tool))
        defaults.set(old > 0 ? old * 0.6 + each * 0.4 : each, forKey: key(tool))
    }
    /// Nil if the tool hasn't run yet or the job will be quick.
    func estimate(_ tool: String, pages: Int) -> String? {
        let each = defaults.double(forKey: key(tool)), total = each * Double(pages)
        return each > 0 && total >= 8 ? "\(TimeText.about(total)) on this iPhone." : nil
    }
}
