import SwiftUI
import ToolModel

/// Eight groups named in plain words, and a search above them.
struct ToolsView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Tools").font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    SearchButton(prompt: "Search tools, like “sign”") { search(true) }
                    Card {
                        ForEach(Array(ToolGroup.allCases.enumerated()), id: \.element) { i, group in
                            if i > 0 { RowDivider() }
                            GroupRow(group: group) { app.open(.group(group)) }
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter).padding(.top, 20)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.bottom, 110, for: .scrollContent)
            if isSearching { ToolSearchView(onClose: { search(false) }) { app.start($0, shell: shell) }.transition(.opacity) }
        }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
    }
    private var isSearching: Bool { shell.searching.contains(.tools) }
    private func search(_ on: Bool) { withAnimation(Motion.quick) { shell.search(on, on: .tools) } }
}

private struct GroupRow: View {
    let group: ToolGroup
    let open: () -> Void
    private var count: Int { Catalog.tools(in: group).count }
    var body: some View {
        Button { Haptics.tap(); open() } label: {
            Row(icon: group.icon, title: group.title, detail: group.summary, highlighted: true) {
                HStack(spacing: 10) {
                    Text("\(count)").font(.caption100).monospacedDigit()
                    Image(systemName: "chevron.right").font(.small)
                }
                .foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
            }
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityLabel("\(group.title), \(count) tools. \(group.summary)")
        .accessibilityIdentifier("group-\(group.rawValue)")
    }
}

/// The tools in one group, each with one plain line that says what it does.
struct GroupView: View {
    let group: ToolGroup
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(Wording.count(tools.count, "tool", "tools")).font(.caption100).foregroundStyle(Theme.inkSoft)
                ToolList(tools: tools) { app.start($0, shell: shell) }
                AdBanner()
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 6).padding(.bottom, 24)
        }
        .screen()
        .navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
    }
    private var tools: [Tool] { Catalog.tools(in: group) }
}

/// A card of tools.
struct ToolList: View {
    let tools: [Tool]
    let pick: (Tool) -> Void
    var body: some View {
        Card {
            ForEach(Array(tools.enumerated()), id: \.element.id) { i, tool in
                if i > 0 { RowDivider() }
                Button { Haptics.tap(); pick(tool) } label: { Row(icon: tool.icon, title: tool.name, detail: tool.summary, highlighted: true) }
                    .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("tool-\(tool.id.rawValue)")
            }
        }
    }
}
