import Foundation
import Observation
import PDFTools
import ToolModel
import UIKit

/// Extra time from iOS when the app goes to the background. Each job has its own,
/// so a cancelled job that is still winding down can't end the time of the next one.
@MainActor private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    func begin() {
        id = UIApplication.shared.beginBackgroundTask(withName: "PDF job") { [weak self] in
            // Out of time. iOS pauses the app, and the job goes on when it is opened again.
            self?.end()
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id); id = .invalid
    }
}

/// Runs one job at a time for a screen and reports how it is going.
@MainActor @Observable final class ToolRun {
    /// What came out of a finished job.
    struct Outcome {
        let tool: Tool
        let inputs: [InputFile]
        let result: ToolResult
        let sizeBefore: Int
        let sizeAfter: Int
        /// Keeps the output files alive for as long as anything shows them.
        let folder: JobFolder
    }
    enum Phase { case ready, running, done(Outcome), failed(ToolError) }

    private(set) var phase: Phase = .ready
    private(set) var tool: Tool?
    private(set) var inputs: [InputFile] = []
    private(set) var step = ""
    private(set) var tracker = ProgressTracker()
    /// For "Show details" on the error screen.
    private(set) var details = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    /// How many jobs keep the screen awake.
    private static var awake = 0

    var isRunning: Bool { if case .running = phase { true } else { false } }
    var isReady: Bool { if case .ready = phase { true } else { false } }

    func start(_ tool: Tool, files: [InputFile], options: OptionValues, payload: ToolPayload = .none, pages: Int = 0) {
        guard !isRunning else { return }
        self.tool = tool; inputs = files; step = ""; details = ""; tracker = ProgressTracker()
        phase = .running
        task = Task { await self.run(tool, files, options, payload, pages) }
    }
    /// Stops the job. Nothing is saved.
    func cancel() { task?.cancel(); task = nil; if isRunning { phase = .ready } }
    /// Goes back to the options. The outputs go away once nothing shows them.
    func reset() { cancel(); phase = .ready }

    private func run(_ tool: Tool, _ files: [InputFile], _ options: OptionValues, _ payload: ToolPayload, _ pages: Int) async {
        let background = BackgroundTime()
        beginWork(); background.begin()
        defer { endWork(); background.end() }
        let folder = UnsavedResults.shared.newFolder(), started = Date()
        // Only the newest report matters, so a tool that reports thousands of steps can't slow the screen down.
        let (reports, sender) = AsyncStream.makeStream(of: ToolProgress.self, bufferingPolicy: .bufferingNewest(1))
        let listener = Task { @MainActor [weak self] in
            for await p in reports {
                guard let self, self.isRunning, !Task.isCancelled else { return }
                self.step = p.step; self.tracker.update(p.fraction)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        defer { sender.finish(); listener.cancel() }
        let job = ToolJob(tool: tool.id, files: files, options: options, payload: payload, directory: folder.url) { sender.yield($0) }
        do {
            let result = try await ToolEngine.run(job)
            try Task.checkCancellation()
            let took = Date().timeIntervalSince(started)
            SpeedLog().record(tool.id.rawValue, seconds: took, pages: pages)
            // A job this quick would flash the progress screen, so it stays for a moment.
            if took < 0.7 { try await Task.sleep(for: .seconds(0.7 - took)) }
            let before = Self.size(files.map(\.url)), after = Self.size(result.files)
            // The app may be in the background now, where iOS can close it before anyone has seen the result.
            UnsavedResults.note(result.files, in: folder.url)
            phase = .done(Outcome(tool: tool, inputs: files, result: result, sizeBefore: before, sizeAfter: after, folder: folder))
        } catch is CancellationError {
            // `cancel` has already put the screen back, and a new job may be running by now.
            if !Task.isCancelled { phase = .ready }
        } catch {
            guard !Task.isCancelled else { return }
            let e = error as? ToolError ?? ToolError("That didn't work", "There may not be enough free space. Free some up and try again.")
            details = Self.describe(tool, files, step: step, error: e)
            phase = .failed(e)
        }
    }

    private func beginWork() {
        Self.awake += 1; UIApplication.shared.isIdleTimerDisabled = true
    }
    private func endWork() {
        Self.awake = max(0, Self.awake - 1)
        if Self.awake == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }
    static func size(_ urls: [URL]) -> Int { urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) } }
    private static func describe(_ tool: Tool, _ files: [InputFile], step: String, error: ToolError) -> String {
        var lines = ["Tool: \(tool.name)", "Problem: \(error.title)"]
        if !step.isEmpty { lines.append("Stopped at: \(step)") }
        for f in files.prefix(10) { lines.append("File: \(f.url.lastPathComponent), \(Bytes.text(size([f.url])))") }
        if files.count > 10 { lines.append("And \(files.count - 10) more files") }
        return lines.joined(separator: "\n")
    }
}
