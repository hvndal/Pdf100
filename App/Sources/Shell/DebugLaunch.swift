#if DEBUG && targetEnvironment(simulator)
import Foundation
import ToolModel

/// Lets the interface tests start with realistic files in place and a tool already open. Not part of the released app.
///
/// SAMPLES is a folder, FILES the names to take from it, newest first, separated by "|". OPEN is a tool's ID, or "files" for the file screen.
@MainActor enum DebugLaunch {
    static func open(_ app: AppModel) async {
        let all = ProcessInfo.processInfo.environment
        guard LaunchFlags.isTest, let samples = all["SAMPLES"] else { return }
        let manager = FileManager.default, from = URL(fileURLWithPath: samples), names = (all["FILES"] ?? "").split(separator: "|").map(String.init)
        for old in (try? manager.contentsOfDirectory(at: Library.folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] { try? manager.removeItem(at: old) }
        var files: [InputFile] = []
        for (n, name) in names.enumerated() {
            let to = Library.folder.appending(path: name)
            do { try manager.copyItem(at: from.appending(path: name), to: to) } catch { print("DEBUGLAUNCH \(name): \(error)"); continue }
            try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-60 * Double(n))], ofItemAtPath: to.path)
            files.append(InputFile(url: to, password: name.hasPrefix("Locked") ? all["PASSWORD"] : nil))
        }
        await app.library.refresh()
        switch all["OPEN"] {
        case nil: break
        case "files": app.open(.files(files))
        case let id?: app.open(.tool(ToolID(rawValue: id), files))
        }
    }
}
#endif
