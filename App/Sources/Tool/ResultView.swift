import Photos
import PDFTools
import QuickLook
import SwiftUI
import ToolModel
import UIKit

/// A file a job made. It stays in the job's folder until the person saves or shares it.
struct OutputFile: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    var facts = FileFacts()
    /// Its copy in the app's files, once saved.
    var saved: URL?
    var kind: FileKind? { FileKind.of(extension: url.pathExtension) }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var isImage: Bool { kind.map { FileKind.images.contains($0) } ?? false }
}

/// What came out, and every way to go on from here.
struct ResultView: View {
    let outcome: ToolRun.Outcome
    /// Back to the options, with everything as it was.
    let onChange: () -> Void
    let onDone: () -> Void
    @Environment(AppModel.self) private var app
    @State private var files: [OutputFile] = []
    @State private var isShared = false
    @State private var isSaving = false
    @State private var isInPhotos = false
    @State private var sharing: SharedFiles?
    @State private var preview: URL?
    @State private var renaming: OutputFile?
    @State private var newName = ""
    @State private var asksToKeep = false
    @State private var shown = false
    @State private var isMoment = false

    private var result: ToolResult { outcome.result }
    private var isNaming: Bool { outcome.tool.id == "auto-rename" }
    private var allSaved: Bool { !files.isEmpty && files.allSatisfy { $0.saved != nil } }
    private var isKept: Bool { files.isEmpty || allSaved || isShared || isInPhotos }
    private var hasImages: Bool { !files.isEmpty && files.allSatisfy(\.isImage) }
    private var next: [Tool] { NextTools.after(outcome.tool.id, count: files.count, kinds: Set(files.compactMap(\.kind))) }
    private var title: String {
        if files.count > 1 { return "\(files.count) files ready" }
        switch result.notes.count { case 0: return "Done"; case 1: return "Done, with one thing to check"; default: return "Done, with \(result.notes.count) things to check" }
    }
    /// Shown only when the file got clearly smaller, because that is when people care.
    private var showsSizes: Bool { files.count == outcome.inputs.count && files.allSatisfy { $0.kind == .pdf } && !files.isEmpty && outcome.sizeAfter > 0 && Double(outcome.sizeAfter) < Double(outcome.sizeBefore) * 0.9 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CloseBar(label: "Done", action: close) { Button("Change", action: onChange).font(.button100).foregroundStyle(Theme.crimson).frame(minHeight: 44).accessibilityLabel("Change options") }
                header
                ForEach(Array(result.notes.enumerated()), id: \.offset) { i, note in NoteBox(text: note).padding(.top, i == 0 ? 18 : 8) }
                if !files.isEmpty { fileCard.padding(.top, 18) }
                if hasImages {
                    SecondaryButton(isInPhotos ? "Saved to Photos" : "Save to Photos", icon: isInPhotos ? "checkmark" : "photo.on.rectangle") { saveToPhotos() }.disabled(isInPhotos).padding(.top, 12)
                }
                if let text = result.text { TextCard(text: text).padding(.top, 18) }
                if !result.report.isEmpty { ReportCards(sections: result.report) }
                if !files.isEmpty, !outcome.inputs.isEmpty { Text(outcome.inputs.count == 1 ? "Your original is untouched." : "Your originals are untouched.").font(.caption100).foregroundStyle(Theme.inkSoft).padding(.top, 12) }
                if !next.isEmpty { more }
            }.padding(.horizontal, Theme.gutter).padding(.bottom, 24)
        }
        .screen()
        .bottomBar { buttons }
        .task { await start() }
        .sheet(item: $sharing) { ShareSheet(urls: $0.urls) { if $0 { isShared = true } }.presentationDetents([.medium, .large]) }
        .quickLookPreview($preview, in: files.map(\.url))
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { file in
            TextField("Name", text: $newName)
            Button("Rename") { rename(file, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(files.count == 1 ? "This file isn't saved yet" : "These files aren't saved yet", isPresented: $asksToKeep, titleVisibility: .visible) {
            Button("Save to Files") { save(then: onDone) }
            Button("Leave without saving", role: .destructive, action: onDone)
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isMoment { MascotView(mood: .happy).frame(height: 120).padding(.top, 4).transition(.scale(scale: 0.8).combined(with: .opacity)) } else { DrawnCheck().padding(.top, 10) }
            Text(title).font(.screenTitle).foregroundStyle(Theme.ink).padding(.top, 18).accessibilityAddTraits(.isHeader).accessibilityIdentifier("resultTitle")
            Text(result.message).font(.bodyText).foregroundStyle(Theme.inkSoft).padding(.top, 6).accessibilityIdentifier("resultMessage")
            if showsSizes { SizeChange(before: outcome.sizeBefore, after: outcome.sizeAfter).padding(.top, 14) }
        }.fixedSize(horizontal: false, vertical: true)
    }
    private var fileCard: some View {
        LazyVStack(spacing: 0) {
            ForEach(files) { file in
                if file.id != files.first?.id { Theme.line.frame(height: 1).padding(.leading, 16) }
                OutputRow(file: file, isNaming: isNaming, onOpen: { afterTyping { preview = files.first { $0.id == file.id }?.url } }, onShare: { afterTyping { share(files.filter { $0.id == file.id }) } },
                          onRename: { newName = file.name; renaming = file }, onName: { rename(file, to: $0) })
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
    }
    private var more: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(files.count == 1 ? "Do more with this file" : "Do more with these files")
            FlowLayout(spacing: 8) {
                ForEach(next) { tool in chip(tool.name, tool.icon) { afterTyping { app.open(.tool(tool.id, inputs)) } } }
                chip("More tools", "ellipsis") { afterTyping { app.open(.files(inputs)) } }
            }
        }.padding(.top, 24)
    }
    private func chip(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 7) { Image(systemName: icon).font(.system(size: 14, weight: .medium)).accessibilityHidden(true); Text(title).lineLimit(1) }
                .font(.caption100.weight(.medium)).foregroundStyle(Theme.ink).padding(.horizontal, 14).frame(minHeight: 36)
                .background(Theme.card, in: .capsule).overlay { Capsule().strokeBorder(Theme.line, lineWidth: 1.5) }.frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(PressStyle())
    }
    @ViewBuilder private var buttons: some View {
        if files.isEmpty { PrimaryButton("Done", action: close) } else if files.count > 1 || isNaming {
            PrimaryButton(allSaved ? "Saved" : files.count == 1 ? "Save to Files" : "Save all to Files", icon: allSaved ? "checkmark" : "arrow.down.to.line", isBusy: isSaving) { afterTyping { save() } }.disabled(allSaved).accessibilityIdentifier("save")
            SecondaryButton(files.count == 1 ? "Share" : "Share all", icon: "square.and.arrow.up") { afterTyping { share(files) } }.accessibilityIdentifier("share")
        } else {
            PrimaryButton("Share", icon: "square.and.arrow.up") { share(files) }.accessibilityIdentifier("share")
            SecondaryButton(allSaved ? "Saved" : "Save to Files", icon: allSaved ? "checkmark" : "arrow.down.to.line") { save() }.disabled(allSaved || isSaving).accessibilityIdentifier("save")
        }
    }

    // MARK: Actions

    /// Later tools work on the saved copy if there is one, so its name is the one people see.
    private var inputs: [InputFile] { files.map { InputFile(url: $0.saved ?? $0.url) } }

    private func start() async {
        guard !shown else { return }
        shown = true
        let count = UserDefaults.standard.integer(forKey: "finishedJobs") + 1
        UserDefaults.standard.set(count, forKey: "finishedJobs")
        withAnimation(Motion.bounce) { isMoment = NextTools.isMascotMoment(count) }
        Haptics.success()
        UIAccessibility.post(notification: .screenChanged, argument: "\(title). \(result.message)")
        files = result.files.map { OutputFile(url: $0) }
        for f in files {
            let facts = await FileFacts.read(InputFile(url: f.url))
            if let i = files.firstIndex(where: { $0.id == f.id }) { files[i].facts = facts }
        }
    }
    private func close() { afterTyping { if isKept { onDone() } else { asksToKeep = true } } }
    private func share(_ files: [OutputFile]) { sharing = SharedFiles(urls: files.map(\.url)) }
    /// A name that is still being typed counts. Its field hands it over when it loses focus, which takes a moment.
    private func afterTyping(_ go: @escaping () -> Void) {
        guard isNaming else { go(); return }
        Keyboard.hide()
        Task { try? await Task.sleep(for: .milliseconds(60)); go() }
    }

    private func save(then: (() -> Void)? = nil) {
        let waiting = files.filter { $0.saved == nil }
        guard !waiting.isEmpty, !isSaving else { then?(); return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let copies = try await app.library.add(waiting.map(\.url))
                for (file, copy) in zip(waiting, copies) { if let i = files.firstIndex(where: { $0.id == file.id }) { files[i].saved = copy.url } }
                Haptics.success()
                let library = app.library, ids = Set(waiting.map(\.id)), first = Set(copies.map { $0.url.lastPathComponent })
                app.say("Saved") {
                    // The file may have been renamed since.
                    let names = first.union(files.filter { ids.contains($0.id) }.compactMap { $0.saved?.lastPathComponent })
                    for item in library.items where names.contains(item.id) { _ = try? library.delete(item) }
                    for i in files.indices where ids.contains(files[i].id) { files[i].saved = nil }
                }
                then?()
            } catch { Haptics.error(); app.say("There isn't enough free space to save this") }
        }
    }
    private func rename(_ file: OutputFile, to typed: String) {
        guard let i = files.firstIndex(where: { $0.id == file.id }), let name = FileNameText.clean(typed), name != files[i].name else { return }
        let old = files[i].url
        let to = Library.free("\(name).\(old.pathExtension)", in: old.deletingLastPathComponent())
        do { try FileManager.default.moveItem(at: old, to: to) } catch { app.say("That name didn't work. Try another"); return }
        files[i].url = to
        if let saved = files[i].saved, let item = app.library.items.first(where: { $0.id == saved.lastPathComponent }) {
            let target = Library.free("\(name).\(saved.pathExtension)", in: Library.folder)
            if (try? app.library.rename(item, to: name)) != nil { files[i].saved = target }
        }
    }
    private func saveToPhotos() {
        let urls = files.map(\.url)
        Task {
            switch await PhotoSaver.save(urls) {
            case .saved: withAnimation(Motion.quick) { isInPhotos = true }; Haptics.success(); app.say("Saved to Photos")
            case .denied: Haptics.warning(); app.say("Allow PDF 100 to add photos in Settings first")
            case .failed: Haptics.error(); app.say("Photos couldn't take these pictures. Save them to Files instead")
            }
        }
    }
}

/// Adds pictures to the photo library. Asks only for permission to add, never to look.
enum PhotoSaver {
    enum Outcome { case saved, denied, failed }
    static func save(_ urls: [URL]) async -> Outcome {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil) }
            }
            return .saved
        } catch { return .failed }
    }
}

/// One finished file: tap to look at it, share it on its own, or rename it.
private struct OutputRow: View {
    let file: OutputFile
    let isNaming: Bool
    let onOpen: () -> Void
    let onShare: () -> Void
    let onRename: () -> Void
    let onName: (String) -> Void
    @State private var draft = ""
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) { PageThumb(file: InputFile(url: file.url), width: 40, height: 52) }.buttonStyle(PressStyle()).accessibilityLabel("Look at \(file.name)")
            if isNaming { nameField } else {
                Button(action: onOpen) { words }.buttonStyle(.plain).accessibilityIdentifier("output")
            }
            Spacer(minLength: 0)
            if !isNaming { icon("pencil", "Rename \(file.name)", onRename) }
            icon("square.and.arrow.up", "Share \(file.name)", onShare)
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 11)
        .contextMenu { Button("Look at it", systemImage: "eye", action: onOpen); Button("Rename", systemImage: "pencil", action: onRename); Button("Share", systemImage: "square.and.arrow.up", action: onShare) }
    }
    private var detail: String { file.facts.size == 0 ? " " : file.isImage || (file.facts.pages == nil && !file.facts.isLocked) ? Bytes.text(file.facts.size) : file.facts.detail }
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(file.url.lastPathComponent).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(2).truncationMode(.middle)
            Text(detail).font(.caption100).foregroundStyle(Theme.inkSoft)
        }.multilineTextAlignment(.leading).contentShape(.rect)
    }
    private var nameField: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField("Name", text: $draft).font(.rowTitle).foregroundStyle(Theme.ink).focused($typing).submitLabel(.done).frame(minHeight: 32)
                .onAppear { draft = file.name }.onSubmit { onName(draft) }
                .onChange(of: typing) { if !typing { onName(draft); if FileNameText.clean(draft) == nil { draft = file.name } } }
                .onChange(of: file.url) { draft = file.name }
            Text(detail).font(.caption100).foregroundStyle(Theme.inkSoft)
        }
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(label)
    }
}

/// The check mark that draws itself.
private struct DrawnCheck: View {
    @State private var amount: CGFloat = 0
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        CheckShape().trim(from: 0, to: amount).stroke(Theme.crimson, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            .frame(width: 24, height: 18).frame(width: 64, height: 64).background(Theme.tint, in: .circle).accessibilityHidden(true)
            // The disc lands first, then the mark is drawn on it.
            .scaleEffect(landed || still ? 1 : 0.8)
            .onAppear {
                guard !still else { amount = 1; return }
                withAnimation(Motion.bounce) { landed = true }
                withAnimation(.easeOut(duration: 0.3).delay(0.14)) { amount = 1 }
            }
    }
}
private struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.55)); p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// Counts down from the old size to the new one.
private struct SizeChange: View {
    let before: Int
    let after: Int
    @State private var now: Double?
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 10) {
            Text(Bytes.text(before)).foregroundStyle(Theme.inkSoft).strikethrough()
            Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSoft)
            CountingSize(bytes: now ?? Double(before))
        }
        .font(.sectionTitle).accessibilityElement(children: .ignore).accessibilityLabel("From \(Bytes.text(before)) to \(Bytes.text(after))")
        .onAppear { if still { now = Double(after) } else { withAnimation(.easeOut(duration: 0.9).delay(0.25)) { now = Double(after) } } }
    }
}
private struct CountingSize: View, Animatable {
    var bytes: Double
    var animatableData: Double { get { bytes } set { bytes = newValue } }
    var body: some View { Text(Bytes.text(Int(max(0, bytes)))).monospacedDigit().foregroundStyle(Theme.green) }
}

/// Text a tool found, with a button to copy all of it.
private struct TextCard: View {
    let text: String
    @Environment(AppModel.self) private var app
    /// Very long texts would make scrolling heavy, so only the start is drawn.
    private let limit = 12_000
    private var start: String { String(text.prefix(limit)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Text").font(.rowTitle).foregroundStyle(Theme.ink)
                Spacer()
                Button { UIPasteboard.general.string = text; Haptics.success(); app.say("Copied") } label: { Label("Copy", systemImage: "doc.on.doc").font(.button100).foregroundStyle(Theme.crimson).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(PressStyle()).accessibilityIdentifier("copyText")
            }
            Text(start).font(.bodyText).foregroundStyle(Theme.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            if start.count < text.count { Text("This is the beginning. Copy takes all of it.").font(.small).foregroundStyle(Theme.inkSoft) }
        }
        .padding(16).background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
    }
}

struct SharedFiles: Identifiable { let id = UUID(); let urls: [URL] }

/// The system share sheet. Says if something was really shared.
struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    let onFinish: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let c = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        c.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return c
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
