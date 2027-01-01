import PDFTools
import QuickLook
import SwiftUI
import ToolModel
import UniformTypeIdentifiers

/// Facts about a PDF, and the files packed inside it.
struct InspectorView: View {
    @Bindable var session: ToolSession
    let file: InputFile
    let onRun: (ToolPayload) -> Void
    @Environment(AppModel.self) private var app
    @State private var report: [ReportSection] = []
    @State private var inside: [Inside] = []
    @State private var added: [URL] = []
    @State private var removed: Set<String> = []
    @State private var wasPortfolio = false
    @State private var isLoading = true
    @State private var problem: String?
    @State private var picking = false
    @State private var preview: URL?
    @State private var sharing: SharedFiles?
    private struct Inside: Identifiable, Equatable { let name: String; let size: Int; var id: String { name } }

    private var hasChanges: Bool { !added.isEmpty || !removed.isEmpty || session.form.values.bool("portfolio") != wasPortfolio }

    /// Whether the saved file will have anything inside. If not, there is nothing to show first.
    private var hasFiles: Bool { !added.isEmpty || inside.contains { !removed.contains($0.name) } }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                FileChip(file: file, facts: session.facts[file.url])
                if let problem { NoteBox(text: problem).padding(.top, 16) }
                SectionLabel("Files inside").padding(.top, 22).padding(.bottom, 8)
                attachments
                if hasFiles { OptionsForm(tool: session.tool, state: $session.form, picks: session.picks.url).padding(.top, 12) }
                if isLoading { VStack(spacing: 14) { ForEach(0..<6, id: \.self) { _ in Skeleton().frame(height: 16) } }.padding(.top, 34) } else { ReportCards(sections: report) }
            }.padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 24)
        }
        .screen()
        .bottomBar {
            if hasChanges {
                Text("Your original file is kept.").font(.caption100).foregroundStyle(Theme.inkSoft)
                PrimaryButton(session.tool.action) { onRun(.attachments(add: added, remove: Array(removed))) }.accessibilityIdentifier("run")
            } else { SecondaryButton("Add a file inside", icon: "plus") { picking = true }.accessibilityIdentifier("attach") }
        }
        .animation(Motion.settle, value: hasChanges).animation(Motion.settle, value: added).animation(Motion.settle, value: removed)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in if case let .success(urls) = result { take(urls) } }
        .quickLookPreview($preview)
        .sheet(item: $sharing) { ShareSheet(urls: $0.urls) { _ in } }
        .task { await load() }
        // Left on without any files, the hidden switch would only lead to an error.
        .onChange(of: hasFiles) { session.form.values["portfolio"] = .bool(hasFiles && wasPortfolio) }
        .asksBeforeLeaving(hasChanges, text: "Your changes to this file will be lost.")
    }
    private var attachments: some View {
        Card {
            if inside.isEmpty, added.isEmpty, !isLoading {
                Text("Nothing is packed inside this PDF. You can add any file, such as a spreadsheet.").font(.caption100).foregroundStyle(Theme.inkSoft).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(inside) { item in
                row(item.name, detail: removed.contains(item.name) ? "Will be removed" : Bytes.text(item.size), faded: removed.contains(item.name)) {
                    if removed.contains(item.name) { Button("Keep", systemImage: "arrow.uturn.backward") { removed.remove(item.name) } } else {
                        Button("Preview", systemImage: "eye") { open(item.name) { preview = $0 } }
                        Button("Share", systemImage: "square.and.arrow.up") { open(item.name) { sharing = SharedFiles(urls: [$0]) } }
                        Button("Remove", systemImage: "trash", role: .destructive) { removed.insert(item.name) }
                    }
                }
            }
            ForEach(added, id: \.self) { url in
                row(url.lastPathComponent, detail: "Will be added, \(Bytes.text(ToolRun.size([url])))", faded: false) {
                    Button("Preview", systemImage: "eye") { preview = url }
                    Button("Don't add", systemImage: "xmark", role: .destructive) { added.removeAll { $0 == url } }
                }
            }
            if hasChanges || !inside.isEmpty {
                Button { picking = true } label: { HStack { Text("Add a file inside").font(.button100); Spacer(); Image(systemName: "plus").accessibilityHidden(true) }.foregroundStyle(Theme.crimson).padding(.horizontal, 16).frame(minHeight: 56).contentShape(.rect) }.buttonStyle(PressStyle(scale: 0.99))
            }
        }
    }
    private func row<Actions: View>(_ name: String, detail: String, faded: Bool, @ViewBuilder _ actions: @escaping () -> Actions) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "paperclip").foregroundStyle(Theme.inkSoft).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.rowTitle).foregroundStyle(Theme.ink).strikethrough(faded).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.caption100).foregroundStyle(faded ? Theme.amber : Theme.inkSoft)
                }.opacity(faded ? 0.7 : 1)
                Spacer(minLength: 4)
                Menu { actions() } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("More for \(name)")
            }.padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 60)
            Theme.line.frame(height: 1).padding(.leading, 16)
        }
    }
    private func load() async {
        guard isLoading else { return }
        let source = file
        let read = await Task.detached(priority: .userInitiated) { () -> ([ReportSection]?, [(name: String, size: Int)]?, Bool) in
            (try? Inspector.report(source), try? Inspector.attachments(source), (try? Inspector.isPortfolio(source)) ?? false)
        }.value
        report = read.0 ?? []
        inside = (read.1 ?? []).map { Inside(name: $0.name, size: $0.size) }
        // The switch shows what the file is now. Left off, saving any other change would undo the portfolio.
        wasPortfolio = read.2; session.form.values["portfolio"] = .bool(read.2)
        if read.0 == nil || read.1 == nil { problem = "Some details couldn't be read. The file may be damaged." }
        withAnimation(Motion.settle) { isLoading = false }
    }
    private func open(_ name: String, _ then: @escaping (URL) -> Void) {
        let source = file, folder = session.picks.url
        Task {
            let url = try? await Task.detached { try AttachmentFile.extract(name, from: source, into: folder) }.value
            if let url { then(url) } else { app.say("\(name) couldn't be taken out of this PDF") }
        }
    }
    private func take(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let to = Library.free(url.lastPathComponent, in: session.picks.url)
            do { try FileManager.default.copyItem(at: url, to: to); added.append(to) } catch { app.say("\(url.lastPathComponent) couldn't be added") }
        }
    }
}

/// Takes a file out of a PDF so it can be looked at or shared.
enum AttachmentFile {
    /// Each one gets a folder of its own, so its name stays as it is. The name comes from inside the PDF,
    /// so only its last part is used and it can never point outside that folder.
    static func extract(_ name: String, from file: InputFile, into folder: URL) throws -> URL {
        let home = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return try Inspector.extract(name, from: file, to: home)
    }
}

/// Sections of facts, each in a card.
struct ReportCards: View {
    let sections: [ReportSection]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                SectionLabel(section.title).padding(.top, 22).padding(.bottom, 8)
                Card {
                    ForEach(Array(section.rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { Theme.line.frame(height: 1).padding(.leading, 16) }
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) { label(row); Spacer(minLength: 16); value(row).lineLimit(1) }
                            VStack(alignment: .leading, spacing: 3) { label(row); value(row) }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 13).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
    private func label(_ row: ReportRow) -> some View { Text(row.label).font(.bodyText).foregroundStyle(Theme.ink) }
    private func value(_ row: ReportRow) -> some View { Text(row.value).font(.bodyText).foregroundStyle(Theme.inkSoft).textSelection(.enabled) }
}
