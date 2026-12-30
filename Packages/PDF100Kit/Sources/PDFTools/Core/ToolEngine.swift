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
    public static func text(_ n: Int) -> String {
        let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB]; return f.string(fromByteCount: Int64(n))
    }
}
