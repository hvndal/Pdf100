import SwiftUI
import ToolModel

/// What a person can do to a file in a list. One place for sharing, renaming and deleting, with undo.
@MainActor @Observable final class FileActions {
    var sharing: LibraryItem?
    var renaming: LibraryItem?
    var newName = ""

    func rename(_ item: LibraryItem) { newName = item.name; renaming = item }
    func delete(_ item: LibraryItem, in app: AppModel) {
        do {
            let undo = try withAnimation(Motion.settle) { try app.library.delete(item) }
            Haptics.thud()
            app.say("\(item.name) was deleted") { self.bringBack(item.name, in: app, undo) }
        } catch { app.say("That file couldn't be deleted") }
    }
    private func bringBack(_ name: String, in app: AppModel, _ undo: @escaping @MainActor () -> Bool) {
        guard !undo() else { return }
        app.say("\(name) couldn't be brought back. Tap Undo to try again") { self.bringBack(name, in: app, undo) }
    }
}

extension View {
    /// Adds the share sheet and the rename box that `FileActions` opens.
    func fileActions(_ actions: FileActions) -> some View { modifier(FileActionsModifier(actions: actions)) }
}

@MainActor private struct FileActionsModifier: ViewModifier {
    @Bindable var actions: FileActions
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.sharing) { item in ShellShareSheet(urls: [item.url]).presentationDetents([.medium, .large]) }
            .alert("Rename", isPresented: Binding(get: { actions.renaming != nil }, set: { if !$0 { actions.renaming = nil } }), presenting: actions.renaming) { item in
                TextField("Name", text: $actions.newName)
                Button("Rename") {
                    do { try app.library.rename(item, to: actions.newName) } catch { app.say("That name didn't work. Try another") }
                }
                Button("Cancel", role: .cancel) {}
            }
    }
}

/// Share, Rename and Delete, for the three dots and for a long press.
struct FileMenu: View {
    let item: LibraryItem
    let actions: FileActions
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { actions.sharing = item } label: { Label("Share", systemImage: "square.and.arrow.up") }
        Button { actions.rename(item) } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) { actions.delete(item, in: app) } label: { Label("Delete", systemImage: "trash") }
    }
}

/// A file with its first page, its name, a line of facts and three dots.
struct FileRow: View {
    let item: LibraryItem
    let actions: FileActions
    let open: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button { open() } label: {
                HStack(spacing: 14) {
                    ShellThumb(file: item.input).zoomSource(item.url.lastPathComponent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.url.lastPathComponent).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        Text(detail).font(.caption100).foregroundStyle(Theme.inkSoft).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(scale: 0.99))
            Menu { FileMenu(item: item, actions: actions) } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More for \(item.name)")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 10)
        .contextMenu { FileMenu(item: item, actions: actions) }
    }
    private var detail: String {
        let day = Wording.day(item.date)
        return item.isLocked ? "Locked, \(Wording.size(item.size)), \(day)" : Wording.facts(pages: item.pages, bytes: item.size, extra: day)
    }
}
