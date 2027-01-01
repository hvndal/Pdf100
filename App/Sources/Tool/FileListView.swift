import SwiftUI
import ToolModel

/// Several files in an order the person sets. Used by merge, interleave and photos to PDF.
struct FileListView: View {
    @Bindable var session: ToolSession
    let onAdd: () -> Void
    let onRun: () -> Void
    @Environment(AppModel.self) private var app
    /// The same file can be in the list twice, so each row has its own identity.
    @State private var entries: [Entry] = []
    struct Entry: Identifiable, Equatable { let id = UUID(); let file: InputFile }

    private var hasPDFs: Bool { session.tool.input.kinds == [.pdf] }
    private var note: String? {
        let missing = session.tool.input.min - entries.count
        if missing > 0 { return missing == 1 ? "Add one more file." : "Add \(missing) files." }
        if session.tool.input.max == 2 { return hasPDFs ? "\(FileFacts.pages(session.totalPages)) in total" : nil }
        return hasPDFs ? "\(FileFacts.pages(session.totalPages)) in total" : entries.count == 1 ? "1 picture" : "\(entries.count) pictures"
    }

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in row(entry) }
                    .onMove { from, to in entries.move(fromOffsets: from, toOffset: to); Haptics.tick(); commit() }
                    .onDelete { offsets in for i in offsets where entries.indices.contains(i) { remove(entries[i]) } }
                    .listRowBackground(Theme.card).listRowSeparatorTint(Theme.line)
                    .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 4))
            } header: {
                if entries.count > 1 { SectionLabel("Press and hold, then drag to set the order").textCase(nil).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)) }
            }
            Section {
                VStack(spacing: 20) {
                    if session.canAddMore { addButton }
                    OptionsForm(tool: session.tool, state: $session.form, problems: session.problems, picks: session.picks.url)
                    if let caution = session.tool.caution { NoteBox(text: caution) }
                    if let tip = session.tip { TipBox(text: tip) }
                }
                // The list rounds the corners of every row, clear ones too, and would cut the outlines in this one.
                .padding(.vertical, 10)
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).listSectionSpacing(12).contentMargins(.top, 4, for: .scrollContent).contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
        .screen()
        .bottomBar {
            if let note { Text(note).font(.caption100).foregroundStyle(Theme.inkSoft).contentTransition(.numericText()).animation(Motion.quick, value: note) }
            PrimaryButton(title, action: onRun).disabled(!session.hasEnoughFiles || session.problem != nil).accessibilityIdentifier("run")
        }
        .onAppear { sync() }
        .onChange(of: session.files) { sync() }
    }
    private var title: String { session.tool.id == "merge" ? session.buttonTitle : session.tool.action }

    private var addButton: some View {
        Button { Haptics.tap(); onAdd() } label: {
            Label("Add more files", systemImage: "plus").font(.button100).foregroundStyle(Theme.crimson).frame(maxWidth: .infinity, minHeight: 52)
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }
                .contentShape(.rect)
        }.buttonStyle(PressStyle()).accessibilityIdentifier("addMore")
    }
    private func row(_ entry: Entry) -> some View {
        let facts = session.facts[entry.file.url]
        let index = entries.firstIndex(of: entry) ?? 0
        let detail = facts.map { hasPDFs ? FileFacts.pages($0.pages ?? 0) : $0.detail }
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
            PageThumb(file: entry.file, width: 34, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.file.name).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(detail ?? " ").font(.caption100).foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 4)
            Button { remove(entry) } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(.borderless).accessibilityLabel("Remove \(entry.file.name)")
        }
        .frame(minHeight: 68)
        // Combined, the row would take over its only button, and a double tap would remove the file.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.file.name, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction(named: "Move up") { shift(index, by: -1) }
        .accessibilityAction(named: "Move down") { shift(index, by: 1) }
        .accessibilityAction(named: "Remove") { remove(entry) }
    }
    private func shift(_ index: Int, by n: Int) {
        guard entries.indices.contains(index), entries.indices.contains(index + n) else { return }
        withAnimation(Motion.settle) { entries.swapAt(index, index + n) }
        commit()
    }
    private func remove(_ entry: Entry) {
        guard let i = entries.firstIndex(of: entry) else { return }
        Haptics.tap()
        withAnimation(Motion.settle) { _ = entries.remove(at: i) }
        commit()
        app.say("Removed \(entry.file.name)") {
            withAnimation(Motion.settle) { entries.insert(entry, at: min(i, entries.count)) }
            commit()
        }
    }
    private func commit() { session.setOrder(entries.map(\.file)) }
    /// Picks up files added or unlocked elsewhere, and keeps the rows that are already here.
    private func sync() {
        guard entries.map(\.file) != session.files else { return }
        var old = entries
        let next = session.files.map { f -> Entry in
            if let i = old.firstIndex(where: { $0.file == f }) { return old.remove(at: i) }
            return Entry(file: f)
        }
        withAnimation(Motion.settle) { entries = next }
    }
}
