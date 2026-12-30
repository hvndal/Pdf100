import SwiftUI
import ToolModel

/// Search over the tools, by everyday words. Covers the screen it was opened from.
struct ToolSearchView: View {
    var tools: [Tool] = Catalog.all
    let onClose: () -> Void
    let onPick: (Tool) -> Void
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var query = ""
    @FocusState private var focused: Bool
    private let ideas = ["sign", "shrink", "join", "scan", "lock"]

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [Tool] { ToolSearch.find(trimmed, in: tools) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ShellSearchField(prompt: "Search tools", text: $query, isFocused: $focused) { if let first = results.first { pick(first) } }
                Button("Cancel") { focused = false; onClose() }.font(.bodyText).foregroundStyle(Theme.ink).frame(minHeight: 44).accessibilityIdentifier("cancel-search")
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 12)
            ScrollView {
                Group {
                    if trimmed.isEmpty { ready } else if results.isEmpty { nothing } else { found }
                }
                .padding(.horizontal, Theme.gutter).padding(.bottom, 32)
                .animation(.easeInOut(duration: 0.15), value: results)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .screen()
        .onAppear { focused = true }
    }

    private func pick(_ tool: Tool) {
        Haptics.tap()
        shell.searched(trimmed)
        focused = false
        onClose()
        onPick(tool)
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 4) {
                ShellLabel("Try")
                ShellFlow { ForEach(ideas, id: \.self) { word in ShellChip(title: word) { query = word } } }
            }
            if !shell.searches.words.isEmpty {
                VStack(spacing: 8) {
                    HStack {
                        ShellLabel("Recent searches")
                        Button("Clear") { withAnimation(Motion.quick) { shell.clearSearches() } }.font(.small).foregroundStyle(Theme.crimson).frame(minHeight: 44).contentShape(.rect)
                    }
                    Card {
                        ForEach(Array(shell.searches.words.enumerated()), id: \.element) { i, word in
                            if i > 0 { RowDivider() }
                            Button { query = word } label: { Row(icon: "clock", title: word) { EmptyView() } }.buttonStyle(PressStyle(scale: 0.99))
                        }
                    }
                }
            }
        }
    }
    private var found: some View {
        Card {
            ForEach(Array(results.enumerated()), id: \.element.id) { i, tool in
                if i > 0 { RowDivider() }
                Button { pick(tool) } label: { SearchResultRow(tool: tool, query: trimmed) }
                    .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("tool-\(tool.id.rawValue)")
            }
        }
        .transition(.opacity)
    }
    private var nothing: some View {
        EmptyState(title: "No tool for “\(trimmed)” yet", text: "Try another word, or look through the groups.", button: "Browse all tools", action: browse) {
            Image(systemName: "magnifyingglass").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.inkSoft)
                .frame(width: 72, height: 72).background(Theme.soft, in: .circle).accessibilityHidden(true)
        }
        .padding(.top, 40).transition(.opacity)
    }
    private func browse() {
        focused = false
        onClose()
        if tools.count == Catalog.all.count { app.homePath = []; app.toolsPath = []; app.tab = .tools }
    }
}

/// A tool that matched, with the everyday word that found it in crimson.
private struct SearchResultRow: View {
    let tool: Tool
    let query: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: tool.icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.crimson)
                .frame(width: 40, height: 40).background(Theme.tint, in: .rect(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.name).font(.rowTitle).foregroundStyle(Theme.ink)
                line.font(.caption100).foregroundStyle(Theme.inkSoft).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.small).foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 11).frame(minHeight: 62).contentShape(.rect)
    }
    private var line: Text {
        guard let names = Wording.nicknames(of: tool, matching: query) else { return Text(tool.summary) }
        let match = Text(names.match).fontWeight(.semibold).foregroundStyle(Theme.crimson)
        let rest = names.others.isEmpty ? "" : ", " + names.others.joined(separator: ", ")
        return Text("Also called ") + match + Text(rest)
    }
}
