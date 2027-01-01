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
        /// Runs when the message leaves the screen: its time was up, someone sent it away, or another one took its place.
        var onEnd: (@MainActor () -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id } }
    /// A plain message that came while an Undo was on screen. It waits, so it never takes away an Undo someone may still need.
    @ObservationIgnored private var waiting: String?
    /// Files deleted while the offer to undo is on screen. Each new deletion makes a new offer for all of them.
    @ObservationIgnored private var deleted: [Library.Deleted] = []
    @ObservationIgnored private var offer = 0

    func open(_ route: Route) {
        switch tab { case .home: homePath.append(route); case .tools: toolsPath.append(route); case .files: filesPath.append(route) }
    }
    func goBack() {
        switch tab { case .home: _ = homePath.popLast(); case .tools: _ = toolsPath.popLast(); case .files: _ = filesPath.popLast() }
    }
    func goHome() { withAnimation(Motion.glide) { homePath = []; toolsPath = []; filesPath = []; tab = .home } }
    func say(_ text: String, undo: (@MainActor () -> Void)? = nil) { show(Toast(text: text, undo: undo)) }
    private func show(_ t: Toast) {
        if t.undo == nil, toast?.undo != nil { waiting = t.text; return }
        let old = toast
        withAnimation(Motion.settle) { toast = t }
        old?.onEnd?()
        Task { try? await Task.sleep(for: .seconds(t.undo == nil ? 2.4 : 5)); end(t) }
    }
    /// Takes a message off the screen.
    func end(_ t: Toast) {
        guard toast == t else { return }
        withAnimation(Motion.settle) { toast = nil }
        t.onEnd?()
        if let text = waiting { waiting = nil; say(text) }
    }

    // MARK: Deleting

    /// Deletes a file and offers to undo it. One Undo brings back everything deleted while the offer was on screen.
    func delete(_ item: LibraryItem) {
        do {
            let gone = try withAnimation(Motion.settle) { try library.delete(item) }
            deleted.append(gone)
            Haptics.thud()
            offerUndo(Wording.deleted(deleted.map(\.name)))
        } catch { say("That file couldn't be deleted") }
    }
    private func offerUndo(_ text: String) {
        offer += 1
        let mine = offer
        show(Toast(text: text, undo: { [self] in
            deleted.removeAll { library.bringBack($0) }
            if !deleted.isEmpty { offerUndo(Wording.notBroughtBack(deleted.map(\.name))) }
        }, onEnd: { [self] in
            // A newer offer still needs them.
            guard mine == offer else { return }
            Library.throwAway(deleted)
            deleted = []
        }))
    }
}
