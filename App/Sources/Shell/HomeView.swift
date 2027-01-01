import SwiftUI
import ToolModel

/// One question and one action: add a file. Recent files and tools follow for people who come back.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var source: FileSource?
    @State private var actions = FileActions()
    @State private var showsSkeleton = false

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header.appear(0)
                    content
                }
                .padding(.horizontal, Theme.gutter).padding(.top, 4)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.bottom, 110, for: .scrollContent)
            .refreshable { await app.library.refresh() }
            if isSearching { ToolSearchView(onClose: { search(false) }) { app.start($0, shell: shell) }.transition(.opacity) }
        }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
        .fileSource($source, kinds: FileKind.openable, allowsMany: true) { app.open(.files($0)) }
        .fileActions(actions)
        .task { try? await Task.sleep(for: .milliseconds(300)); showsSkeleton = true }
    }

    private var isSearching: Bool { shell.searching.contains(.home) }
    private func search(_ on: Bool) { withAnimation(Motion.quick) { shell.search(on, on: .home) } }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("PDF 100").font(.sectionTitle.weight(.bold)).foregroundStyle(Theme.crimson)
                Spacer()
                Button { app.open(.settings) } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect)
                }
                .accessibilityLabel("Settings").accessibilityIdentifier("settings")
            }
            Text("What do you need to do?").font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            SearchButton(prompt: "Search tools, like “sign”") { search(true) }
        }
    }

    @ViewBuilder private var content: some View {
        if app.library.isLoading {
            if showsSkeleton { sources; skeleton }
        } else if app.library.items.isEmpty {
            firstFile.appear(1)
            VStack(spacing: 8) { ShellLabel(shell.tools.last.isEmpty ? "Popular" : "For you"); toolCard }.appear(3)
            AdBanner()
        } else {
            sources.appear(1)
            recents.appear(2)
            lately.appear(3)
            AdBanner()
        }
    }

    // MARK: First time

    private var firstFile: some View {
        VStack(spacing: 6) {
            Button { Haptics.tap(); source = .files } label: {
                VStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.crimson)
                        .frame(width: 56, height: 56).background(Theme.tint, in: .circle).padding(.bottom, 6)
                    Text("Add a file").font(.sectionTitle).foregroundStyle(Theme.ink)
                    Text("PDF, image, Word and more").font(.caption100).foregroundStyle(Theme.inkSoft)
                }
                .frame(maxWidth: .infinity).contentShape(.rect)
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("add-file")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { sourceChips }
                VStack(spacing: 0) { sourceChips }
            }
            .padding(.top, 6)
        }
        .padding(.vertical, 24).padding(.horizontal, 12)
        .background { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.inkSoft.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
    }
    @ViewBuilder private var sourceChips: some View {
        ShellChip(title: "Files", icon: "folder") { source = .files }
        ShellChip(title: "Photos", icon: "photo") { source = .photos }
        ShellChip(title: "Scan", icon: "doc.viewfinder") { source = .camera }
    }
    private var toolCard: some View {
        Card {
            ForEach(Array(shell.tools.quick().enumerated()), id: \.element.id) { i, tool in
                if i > 0 { RowDivider() }
                Button { Haptics.tap(); app.start(tool, shell: shell) } label: { Row(icon: tool.icon, title: tool.name, detail: tool.summary, highlighted: true) }
                    .buttonStyle(PressStyle(scale: 0.99))
            }
        }
    }

    // MARK: Returning

    private var sources: some View {
        HStack(spacing: 10) {
            tile("Files", "folder", .files)
            tile("Photos", "photo", .photos)
            tile("Scan", "doc.viewfinder", .camera)
        }
    }
    private func tile(_ title: String, _ icon: String, _ from: FileSource) -> some View {
        Button { Haptics.tap(); source = from } label: {
            VStack(spacing: 7) {
                // The icons differ in height. One frame keeps the three names on one line.
                Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.crimson).frame(height: 24).accessibilityHidden(true)
                Text(title).font(.caption100.weight(.medium)).foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line) }
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier("tile-\(from.rawValue)")
    }
    private var recents: some View {
        VStack(spacing: 8) {
            ShellLabel("Recent files")
            Card {
                ForEach(Array(app.library.items.prefix(3).enumerated()), id: \.element.id) { i, item in
                    if i > 0 { RowDivider() }
                    FileRow(item: item, actions: actions) { app.open(.files([item.input])) }
                }
            }
        }
    }
    private var lately: some View {
        let recent = shell.tools.recent()
        return VStack(spacing: 4) {
            ShellLabel(recent.isEmpty ? "Popular" : "Used lately")
            ShellFlow {
                ForEach(recent.isEmpty ? shell.tools.quick() : recent) { tool in
                    ShellChip(title: tool.name, icon: tool.icon) { app.start(tool, shell: shell) }
                }
            }
        }
    }

    // MARK: Loading

    /// The same shapes as the real content, so nothing jumps when it arrives.
    private var skeleton: some View {
        VStack(spacing: 8) {
            ShellLabel("Recent files")
            Card {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 14) {
                        Skeleton(radius: 6).frame(width: 40, height: 52)
                        VStack(alignment: .leading, spacing: 8) { Skeleton().frame(width: 170, height: 12); Skeleton().frame(width: 110, height: 10) }
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Loading your files")
    }
}
