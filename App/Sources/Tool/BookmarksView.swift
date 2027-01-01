import PDFTools
import SwiftUI
import ToolModel

/// Edits the chapters of a PDF: add, rename, move, set the page, nest and delete.
struct BookmarksView: View {
    @Bindable var session: ToolSession
    let file: InputFile
    let pageCount: Int
    let onRun: (ToolPayload) -> Void
    @Environment(AppModel.self) private var app
    @State private var tree = BookmarkTree()
    @State private var original = BookmarkTree()
    @State private var isLoading = true
    @State private var editing: BookmarkTree.Item?
    @State private var isNew = false
    @State private var note: String?
    /// The list rounds the corners of every row, clear ones too. This keeps what is in them away from the corners.
    private let clearRow = EdgeInsets(top: 14, leading: 4, bottom: 14, trailing: 4)
    private var hint: String { tree.items.count > 1 ? "Press and hold a chapter to move it." : "Your original file is kept." }

    var body: some View {
        List {
            Section {
                FileChip(file: file, facts: session.facts[file.url]).listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(clearRow)
            }
            if let note { Section { NoteBox(text: note).listRowBackground(Color.clear).listRowInsets(clearRow) } }
            Section {
                if isLoading { ForEach(0..<3, id: \.self) { _ in Skeleton().frame(height: 16).padding(.vertical, 10).listRowBackground(Theme.card) } }
                ForEach(tree.items) { item in row(item) }
                    .onMove { from, to in if let i = from.first { tree.move(from: i, to: to); Haptics.tick() } }
                    .listRowBackground(Theme.card).listRowSeparatorTint(Theme.line)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 6))
                if !isLoading {
                    Button { add(after: nil) } label: { Label("Add a chapter", systemImage: "plus").font(.button100).foregroundStyle(Theme.crimson).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(.rect) }
                        .listRowBackground(Theme.card).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)).accessibilityIdentifier("addChapter")
                }
            } header: { SectionLabel(tree.items.isEmpty && !isLoading ? "This file has no chapters yet" : "Chapters").textCase(nil).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)) }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).listSectionSpacing(12).contentMargins(.top, 4, for: .scrollContent).contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
        .screen()
        .bottomBar {
            if let problem = tree.problem { FieldNote(text: problem, isProblem: true) } else { Text(hint).font(.caption100).foregroundStyle(Theme.inkSoft) }
            PrimaryButton(session.tool.action) { onRun(.bookmarks(tree.bookmarks)) }.disabled(isLoading || tree == original || tree.problem != nil).accessibilityIdentifier("run")
        }
        .sheet(item: $editing) { item in
            ChapterSheet(item: item, isNew: isNew, file: file, pageCount: pageCount) { title, page in
                withAnimation(Motion.settle) { tree.update(item.id, title: title, page: page) }
            }
        }
        .onChange(of: editing) { old, now in
            // A new chapter that was closed without a name isn't kept.
            guard now == nil, isNew, let old, let i = tree.index(old.id) else { return }
            isNew = false
            if tree.items[i].title.isEmpty { withAnimation(Motion.settle) { tree.remove(old.id) } }
        }
        .task { await load() }
        .asksBeforeLeaving(tree != original, text: "Your changes to the chapters will be lost.")
    }
    private func load() async {
        guard isLoading else { return }
        let source = file
        let found: [Bookmark]? = await Task.detached { try? BookmarkReader.read(source) }.value
        if found == nil { note = "The chapters in this file couldn't be read. Saving replaces them with the ones you add here." }
        tree = BookmarkTree(found ?? []); original = tree
        withAnimation(Motion.quick) { isLoading = false }
    }
    private func add(after id: UUID?) {
        Haptics.tap()
        let page = id.flatMap { tree.index($0) }.map { tree.items[$0].page } ?? tree.items.last?.page ?? 0
        let new: UUID = withAnimation(Motion.settle) { id == nil && !tree.items.isEmpty ? tree.add(title: "", page: page, after: tree.items.last { $0.level == 0 }?.id) : tree.add(title: "", page: page, after: id) }
        isNew = true
        editing = tree.index(new).map { tree.items[$0] }
    }
    private func remove(_ item: BookmarkTree.Item) {
        let before = tree
        withAnimation(Motion.settle) { tree.remove(item.id) }
        Haptics.tap()
        app.say("Removed \(item.title.isEmpty ? "a chapter" : item.title)") { withAnimation(Motion.settle) { tree = before } }
    }
    private func row(_ item: BookmarkTree.Item) -> some View {
        HStack(spacing: 4) {
            Button { isNew = false; editing = item } label: {
                HStack {
                    Text(item.title.isEmpty ? "No name" : item.title).font(item.level == 0 ? .rowTitle : .bodyText).foregroundStyle(item.title.isEmpty ? Theme.amber : Theme.ink).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text("Page \(item.page + 1)").font(.caption100).monospacedDigit().foregroundStyle(Theme.inkSoft)
                }.padding(.leading, CGFloat(min(item.level, 5)) * 20).frame(minHeight: 52).contentShape(.rect)
            }.buttonStyle(.borderless)
            Menu { actions(item) } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("More for \(item.title)")
        }
        .swipeActions(edge: .trailing) { Button("Delete", systemImage: "trash") { remove(item) }.tint(Theme.crimsonFill) }
    }
    @ViewBuilder private func actions(_ item: BookmarkTree.Item) -> some View {
        Button("Move in", systemImage: "increase.indent") { withAnimation(Motion.settle) { tree.indent(item.id) }; Haptics.tick() }.disabled(!tree.canIndent(item.id))
        Button("Move out", systemImage: "decrease.indent") { withAnimation(Motion.settle) { tree.outdent(item.id) }; Haptics.tick() }.disabled(!tree.canOutdent(item.id))
        Button("Add a chapter after this", systemImage: "plus") { add(after: item.id) }
        Button("Delete", systemImage: "trash", role: .destructive) { remove(item) }
    }
}

/// Name and page of one chapter, with a look at the page.
private struct ChapterSheet: View {
    let item: BookmarkTree.Item
    let isNew: Bool
    let file: InputFile
    let pageCount: Int
    let onSave: (String, Int) -> Void
    @State private var title: String
    @State private var page: Double
    @FocusState private var typing: Bool
    @FocusedValue(\.numberEntry) private var numberEntry
    @Environment(\.dismiss) private var dismiss

    init(item: BookmarkTree.Item, isNew: Bool, file: InputFile, pageCount: Int, onSave: @escaping (String, Int) -> Void) {
        self.item = item; self.isNew = isNew; self.file = file; self.pageCount = pageCount; self.onSave = onSave
        _title = State(initialValue: item.title); _page = State(initialValue: Double(min(max(0, item.page), pageCount - 1) + 1))
    }
    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(isNew ? "New chapter" : "Edit chapter").font(.sectionTitle).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                TextField("Name", text: $title).focused($typing).submitLabel(.done).onSubmit(save).modifier(FieldBox(isActive: typing)).accessibilityIdentifier("chapterName")
                HStack { Text("Page").font(.rowTitle).foregroundStyle(Theme.ink); Spacer(); NumberStepper(title: "Page", range: 1...Double(max(1, pageCount)), unit: "", value: $page) }
                PageThumb(file: file, page: Int(page) - 1, width: 120, height: 160)
                PrimaryButton(isNew ? "Add chapter" : "Save chapter", action: save).disabled(clean.isEmpty).accessibilityIdentifier("saveChapter")
            }.padding(.horizontal, Theme.gutter).padding(.top, 28).padding(.bottom, 16)
        }
        // The sheet lies over the bar of the screen below, so it brings its own "Done".
        .safeAreaInset(edge: .bottom) { if numberEntry == true { NumberDone().padding(.horizontal, Theme.gutter).padding(.vertical, 8).background(Theme.card) } }
        .scrollDismissesKeyboard(.interactively).background(Theme.card.ignoresSafeArea()).presentationDetents([.large, .height(460)]).presentationDragIndicator(.visible)
        .onAppear { typing = isNew }
    }
    private func save() { guard !clean.isEmpty else { return }; onSave(clean, Int(page) - 1); dismiss() }
}
