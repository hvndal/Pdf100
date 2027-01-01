import SwiftUI
import ToolModel

/// Everything the app made or was given, newest first.
struct FilesView: View {
    enum Filter: String, CaseIterable { case all = "All", pdfs = "PDFs", images = "Images", scans = "Scans" }
    enum Order: String, CaseIterable { case newest = "Newest first", name = "Name", size = "Largest first" }
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var order = Order.newest
    @State private var actions = FileActions()
    @State private var adding = false
    @State private var isChecking = false
    @FocusState private var focused: Bool

    var body: some View {
        List {
            top
            if app.library.isLoading { loading } else if app.library.items.isEmpty { empty } else { filled }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, 110, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await app.library.refresh() }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
        .fileActions(actions)
        .sheet(isPresented: $adding) { AddFileSheet(kinds: FileKind.openable, allowsMany: true) { app.open(.files($0)) } }
        .onChange(of: focused) { _, on in withAnimation(Motion.quick) { shell.search(on, on: .files) } }
        .task(id: scanKey) { await findScans() }
    }

    // MARK: Parts

    private var top: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Files").font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !app.library.items.isEmpty { sorter }
                }
                if !app.library.items.isEmpty {
                    ShellSearchField(prompt: "Search your files", text: $query, isFocused: $focused)
                    ShellFlow {
                        ForEach(Filter.allCases, id: \.self) { f in
                            ShellChip(title: f.rawValue, isOn: filter == f) { withAnimation(Motion.quick) { filter = f } }
                        }
                    }
                }
            }
            // The list cuts the corners off its first and last row in each section, also on a clear one. This keeps the title and the chips out of them.
            .padding(.top, 16).padding(.bottom, 6)
            .plainRow()
        }
        .listSectionSeparator(.hidden)
    }
    private var sorter: some View {
        Menu {
            Picker("Sort by", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Sort files")
    }

    @ViewBuilder private var filled: some View {
        let found = shown
        if found.isEmpty {
            if isChecking { loading } else { noMatch }
        } else if order == .newest {
            let today = found.filter { Calendar.current.isDateInToday($0.date) }
            let earlier = found.filter { !Calendar.current.isDateInToday($0.date) }
            if !today.isEmpty { section("Today", today) }
            if !earlier.isEmpty { section("Earlier", earlier) }
        } else {
            section(order == .name ? "By name" : "By size", found)
        }
        Section { AdBanner().padding(.vertical, 14).plainRow() }.listSectionSeparator(.hidden)
    }
    private func section(_ title: String, _ items: [LibraryItem]) -> some View {
        Section {
            ForEach(items) { item in
                FileRow(item: item, actions: actions) { app.open(.viewer(item.input)) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Theme.card)
                    .listRowSeparatorTint(Theme.line)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { app.delete(item) } label: { Label("Delete", systemImage: "trash") }.tint(Theme.crimsonFill)
                        Button { actions.sharing = item } label: { Label("Share", systemImage: "square.and.arrow.up") }.tint(.gray)
                    }
            }
        } header: {
            Text(title).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft).textCase(nil)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        }
    }
    private var empty: some View {
        Section {
            EmptyState(title: "Nothing here yet", text: "Files you make with PDF 100 show up here.", button: "Add a file", action: { adding = true }) {
                MascotView(mood: .idle).frame(width: 210)
            }
            .padding(.top, 60)
            .plainRow()
        }
        .listSectionSeparator(.hidden)
    }
    private var noMatch: some View {
        Section {
            EmptyState(title: "No files match", text: query.isEmpty ? "Nothing of this kind yet." : "Check the spelling, or try another word.", button: "Show all files", action: { query = ""; filter = .all }) {
                Image(systemName: "magnifyingglass").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.inkSoft)
                    .frame(width: 72, height: 72).background(Theme.soft, in: .circle).accessibilityHidden(true)
            }
            .padding(.top, 30)
            .plainRow()
        }
        .listSectionSeparator(.hidden)
    }
    private var loading: some View {
        Section {
            ForEach(0..<4, id: \.self) { _ in
                HStack(spacing: 14) {
                    Skeleton(radius: 6).frame(width: 40, height: 52)
                    VStack(alignment: .leading, spacing: 8) { Skeleton().frame(width: 170, height: 12); Skeleton().frame(width: 110, height: 10) }
                }
                .listRowBackground(Theme.card).listRowSeparatorTint(Theme.line)
            }
        }
        .accessibilityLabel("Loading your files")
    }

    // MARK: What to show

    private var shown: [LibraryItem] {
        let hits = app.library.items.filter { item in
            guard item.matches(query) else { return false }
            switch filter {
            case .all: return true
            case .pdfs: return item.kind == .pdf
            case .images: return item.kind.map { FileKind.images.contains($0) } ?? false
            case .scans: return shell.scans[Self.key(item)] == true
            }
        }
        switch order {
        case .newest: return hits
        case .name: return hits.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return hits.sorted { $0.size > $1.size }
        }
    }
    private static func key(_ item: LibraryItem) -> String { "\(item.id)|\(item.date.timeIntervalSince1970)" }
    private var scanKey: String { filter == .scans ? app.library.items.map(Self.key).joined() : "" }
    /// Looks inside each PDF for pages that are pictures of paper. Only when asked, and once per file.
    private func findScans() async {
        guard filter == .scans else { return }
        isChecking = true
        defer { isChecking = false }
        for item in app.library.items where item.kind == .pdf && shell.scans[Self.key(item)] == nil {
            guard !Task.isCancelled else { return }
            let traits = await FileReader.traits(for: [item.input])
            withAnimation(Motion.quick) { shell.scans[Self.key(item)] = traits.first?.isScan ?? false }
        }
    }
}

private extension View {
    /// A list row without the list's own card, margins or lines.
    func plainRow() -> some View { listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
}
