import Observation
import PDFTools
import SwiftUI
import ToolModel

/// Where the person can go. Pushed onto a tab's navigation stack.
enum Route: Hashable {
    case group(ToolGroup)
    /// The file screen with suggested tools. One or more files.
    case files([InputFile])
    case tool(ToolID, [InputFile])
    case viewer(InputFile)
    case settings
}
enum AppTab: Hashable { case home, tools, files }

/// The app's shared state. Created once and read with `@Environment(AppModel.self)`.
@MainActor @Observable final class AppModel {
    var tab: AppTab = .home
    var homePath: [Route] = []
    var toolsPath: [Route] = []
    var filesPath: [Route] = []
    /// A short message at the bottom of the screen. Set through `say`.
    private(set) var toast: Toast?
    var showsUnlock = false
    let library = Library()
    let store = Store()
    let ads = Ads()
    struct Toast: Equatable, Identifiable { let id = UUID(); let text: String; var undo: (@MainActor () -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id } }

    func open(_ route: Route) {
        switch tab { case .home: homePath.append(route); case .tools: toolsPath.append(route); case .files: filesPath.append(route) }
    }
    func goBack() {
        switch tab { case .home: _ = homePath.popLast(); case .tools: _ = toolsPath.popLast(); case .files: _ = filesPath.popLast() }
    }
    func goHome() { withAnimation(Motion.glide) { homePath = []; toolsPath = []; filesPath = []; tab = .home } }
    func say(_ text: String, undo: (@MainActor () -> Void)? = nil) {
        let t = Toast(text: text, undo: undo)
        withAnimation(Motion.settle) { toast = t }
        Task { try? await Task.sleep(for: .seconds(undo == nil ? 2.4 : 5)); if toast == t { withAnimation(Motion.settle) { toast = nil } } }
    }
}
