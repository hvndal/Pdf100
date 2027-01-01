import Foundation
import ToolModel

/// Runs tools. The app talks only to this.
public enum ToolEngine {
    /// Add every runner type here.
    static let runners: [any ToolRunner.Type] = RunnerList.all
    private static let table: [ToolID: any ToolRunner.Type] = {
        var t: [ToolID: any ToolRunner.Type] = [:]
        for r in runners { for id in r.tools { precondition(t[id] == nil, "\(id) has two runners"); t[id] = r } }
        return t
    }()
    public static var available: Set<ToolID> { Set(table.keys) }

    public static func run(_ job: ToolJob) async throws -> ToolResult {
        guard let type = table[job.tool] else { throw ToolError("This tool isn't ready", "Update the app and try again.") }
        try FileManager.default.createDirectory(at: job.directory, withIntermediateDirectories: true)
        do {
            return try await Task.detached(priority: .userInitiated) { try await type.init().run(job) }.valueWithCancellation
        } catch let e as ToolError { throw e } catch is CancellationError { throw CancellationError() } catch {
            if (error as NSError).domain == NSCocoaErrorDomain { throw ToolError("That didn't work", "There may not be enough free space. Free some up and try again.") }
            // Only a PDF can be repaired.
            guard !job.files.isEmpty, job.files.allSatisfy({ $0.kind == .pdf }) else { throw ToolError("That didn't work", "The file may be damaged. Check that it opens in another app, or try another file.") }
            throw ToolError("That didn't work", "The file may be damaged. Try repairing it first.", fix: "repair")
        }
    }
}

extension Task where Failure == any Error {
    /// Waits for a detached task and passes cancellation on to it.
    var valueWithCancellation: Success { get async throws { try await withTaskCancellationHandler { try await value } onCancel: { cancel() } } }
}

public enum Bytes {
    /// "38 MB" or "9.6 KB". Whole numbers from 10 up, because nobody needs the decimals.
    public static func text(_ bytes: Int) -> String {
        let units: [(Double, String)] = [(1e9, "GB"), (1e6, "MB"), (1e3, "KB")], n = Double(max(0, bytes))
        // 999,960 bytes would round to "1,000 KB", so pick the unit after rounding.
        guard let unit = units.first(where: { n / $0.0 >= 0.9995 }) else { return bytes > 0 ? "1 KB" : "0 KB" }
        let v = n / unit.0
        return "\(v.formatted(.number.precision(.fractionLength(0...(v < 9.95 ? 1 : 0))))) \(unit.1)"
    }
}
