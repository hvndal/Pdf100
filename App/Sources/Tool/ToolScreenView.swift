import PDFTools
import SwiftUI
import ToolModel
import UIKit

/// The one screen behind all 100 tools: gets the files, shows the right layout, runs the job and shows what came out.
struct ToolScreenView: View {
    let tool: Tool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var session: ToolSession
    @State private var run = ToolRun()
    @State private var asking: Asking?
    @State private var scanning = false
    @State private var hasAsked = false
    @State private var isStarting = false
    @State private var shake = 0
    private enum Asking: String, Identifiable { case add, replace; var id: String { rawValue } }

    init(tool: Tool, files: [InputFile]) {
        self.tool = tool
        _session = State(initialValue: ToolSession(tool: tool, files: files))
    }

    /// The progress, result and error screens bring their own way out.
    private var showsBar: Bool { run.isReady && !isDamaged }
    private var isDamaged: Bool { tool.id != "repair" && session.damaged != nil }

    private var stack: some View {
        ZStack {
            // Stays in place under the other screens, so going back finds every choice as it was.
            setup.opacity(run.isReady ? 1 : 0).allowsHitTesting(run.isReady).accessibilityHidden(!run.isReady)
            // The progress and result screens ask before they close, so a swipe from the edge mustn't get around them.
            switch run.phase {
            case .ready: EmptyView()
            case .running: RunningView(run: run).navigationBarBackButtonHidden(true).transition(.opacity)
            case let .done(outcome): ResultView(outcome: outcome, onChange: { back() }, onDone: finish).navigationBarBackButtonHidden(true).transition(.opacity)
            case let .failed(error): ErrorView(error: NextTools.withUsefulFix(error, after: tool.id, files: run.inputs), details: run.details, onFix: { fix in ToolChain.open(fix.id, run.inputs, in: app) }, onChooseFile: chooseAnother, onBack: { back() }).transition(.opacity)
            }
        }
        .animation(Motion.glide, value: stage)
        .screen()
    }

    var body: some View {
        stack
        .navigationTitle(tool.name).navigationBarTitleDisplayMode(.inline)
        .toolbar(showsBar ? .automatic : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .sheet(item: $asking) { what in
            AddFileSheet(kinds: tool.input.kinds, allowsMany: allowsMany(what)) { files in took(files, what) }
        }
        .fullScreenCover(isPresented: $scanning) {
            CameraScanView { files in
                scanning = false
                if !files.isEmpty { Task { await session.takeScans(files) } }
            }
        }
        .task { tellLimit(); await session.load() }
        .onAppear(perform: askIfNeeded)
        .onChange(of: session.form) { if !session.problems.isEmpty { session.problems = [:] } }
        .onDisappear { if run.isRunning, !isStillOpen { run.cancel() } }
    }

    /// For the cross-fade between options, progress and result.
    private var stage: Int { switch run.phase { case .ready: 0; case .running: 1; case .done: 2; case .failed: 3 } }
    /// Something on top of this screen, such as a link that opened another tool, must not stop the job. Leaving does.
    private var isStillOpen: Bool {
        (app.homePath + app.toolsPath + app.filesPath).contains { route in if case let .tool(id, _) = route { id == tool.id } else { false } }
    }

    // MARK: Before running

    @ViewBuilder private var setup: some View {
        if tool.screen == .camera, session.files.isEmpty {
            NeedsFiles(title: "Scan paper", text: "Point the camera at a page. It finds the edges for you.", button: "Open camera", icon: "camera.viewfinder") { scanning = true }
        } else if !session.hasEnoughFiles, !(tool.screen == .fileList && !session.files.isEmpty) {
            NeedsFiles(title: needsTitle, text: tool.summary, button: session.files.isEmpty ? (allowsMany(.add) ? "Add files" : "Add a file") : "Add one more file", icon: tool.icon) { asking = .add }
        } else if let locked = session.locked.first {
            LockedFile(file: locked, session: session) { asking = .replace }.id(locked)
        } else if !session.isLoaded {
            LoadingScreen()
        } else if isDamaged {
            ErrorView(error: .damaged, details: "", onFix: { fix in ToolChain.open(fix.id, session.files, in: app) }, onChooseFile: { asking = .replace }, onBack: leave)
        } else { layout }
    }
    private var needsTitle: String {
        if session.files.count == 1, tool.input.min > 1 { return "One more file to go" }
        return tool.input.min > 1 ? "Choose \(tool.input.min) files" : "Choose a file"
    }

    @ViewBuilder private var layout: some View {
        switch tool.screen {
        case .fileList: FileListView(session: session, onAdd: { asking = .add }, onRun: { start() })
        case .parts: ifFile { file, pages in PartsView(session: session, file: file, pageCount: pages) { start($0) } }
        case .pageGrid: ifFile { file, pages in PageGridView(session: session, file: file, pageCount: pages) { start($0) } }
        case .bookmarks: ifFile { file, pages in BookmarksView(session: session, file: file, pageCount: pages) { start($0) } }
        case .inspector: ifFile { file, _ in InspectorView(session: session, file: file) { start($0) } }
        case .onPage: ifFile { file, _ in OnPageEditor(tool: tool, file: file, options: Bindable(session).form.values) { start(.marks($0)) } }
        case .fillForm: ifFile { file, _ in FillFormView(file: file) { start(.formValues($0)) } }
        case .compare:
            if session.files.count > 1 { CompareView(session: session, old: session.files[0], new: session.files[1]) { start() }.id(session.files).toolbar { swapButton } }
        case .form: FormScreen(session: session, shake: shake, onAdd: { asking = .add }, onRun: { start() })
        case .camera: FormScreen(session: session, shake: shake, onAdd: { scanning = true }, onRun: { start() }).asksBeforeLeaving(true, text: "The pages you scanned will be lost.")
        }
    }
    private var swapButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button { session.setOrder(session.files.reversed()); Haptics.tap() } label: { Image(systemName: "arrow.left.arrow.right") }.accessibilityLabel("Swap before and after") }
    }
    /// Layouts for one PDF. Starts over when another file is chosen.
    @ViewBuilder private func ifFile<V: View>(@ViewBuilder _ make: (InputFile, Int) -> V) -> some View {
        if let file = session.files.first { make(file, max(1, session.facts[file.url]?.pages ?? 1)).id(file) }
    }

    private func allowsMany(_ what: Asking) -> Bool { tool.input.max - (what == .add ? session.files.count : 0) > 1 }
    private func askIfNeeded() {
        guard !hasAsked else { return }
        hasAsked = true
        Task {
            // Lets the screen finish sliding in first.
            try? await Task.sleep(for: .milliseconds(400))
            if tool.screen == .camera, session.files.isEmpty { scanning = true } else if !session.hasEnoughFiles, asking == nil { asking = .add }
        }
    }
    private func took(_ files: [InputFile], _ what: Asking) {
        Task {
            if what == .replace { await session.replace(files) } else { await session.add(files) }
            tellLimit()
        }
    }
    private func tellLimit() { if let note = session.takeLimitNote() { app.say(note) } }

    // MARK: Running

    private func start(_ payload: ToolPayload = .none) {
        guard !isStarting, !run.isRunning else { return }
        isStarting = true
        Keyboard.hide()
        Task {
            defer { isStarting = false }
            // Fields hand over what was typed when they lose focus, which takes a moment.
            try? await Task.sleep(for: .milliseconds(60))
            guard let files = await session.filesForJob() else { Haptics.error(); shake += 1; return }
            guard session.problem == nil || tool.screen == .onPage || tool.screen == .fillForm else { Haptics.warning(); return }
            run.start(tool, files: files, options: session.form.values, payload: payload, pages: session.totalPages)
        }
    }
    private func back() { run.reset() }
    private func chooseAnother() { run.reset(); if tool.screen == .camera { scanning = true } else { asking = .replace } }

    /// The person is done looking at the result. This is the calm moment for an ad, if one is due.
    private func finish() { app.ads.jobFinished(unlocked: app.store.isUnlocked) { leave() } }
    /// Back to where the person was before the first tool, however many tools were chained.
    private func leave() {
        let before = [app.homePath, app.toolsPath, app.filesPath]
        switch app.tab {
        case .home: app.homePath = ToolChain.closing(app.homePath)
        case .tools: app.toolsPath = ToolChain.closing(app.toolsPath)
        case .files: app.filesPath = ToolChain.closing(app.filesPath)
        }
        // Shown outside a tab, for example in a sheet.
        if before == [app.homePath, app.toolsPath, app.filesPath] { dismiss() }
    }
}

/// Knows which tools went on from another tool's result or error. Those close together.
/// A tool that a link or a shortcut put on top closes alone, because the one below may still be working or hold a file that isn't saved.
@MainActor enum ToolChain {
    /// Pairs of a tool and the one opened from it.
    private static var links: Set<[Route]> = []

    static func open(_ tool: ToolID, _ files: [InputFile], in app: AppModel) {
        let route = Route.tool(tool, files)
        if let from = app.path.last { links.insert([from, route]) }
        app.open(route)
    }
    /// The screens that stay when the tool at the end is done.
    static func closing(_ path: [Route]) -> [Route] {
        var p = path
        while case .tool? = p.last {
            let closed = p.removeLast()
            guard let below = p.last, links.contains([below, closed]) else { break }
        }
        return p
    }
}

enum Keyboard {
    @MainActor static func hide() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}

extension View {
    /// Asks before the back button throws away work that was done on a tool's screen.
    func asksBeforeLeaving(_ hasWork: Bool, text: String) -> some View { modifier(LeaveGuard(hasWork: hasWork, text: text)) }
}
private struct LeaveGuard: ViewModifier {
    let hasWork: Bool
    let text: String
    @State private var asksToLeave = false
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(hasWork)
            .toolbar {
                if hasWork {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { asksToLeave = true } label: { Image(systemName: "chevron.left").fontWeight(.semibold).foregroundStyle(Theme.ink) }.accessibilityLabel("Back").accessibilityIdentifier("leave")
                    }
                }
            }
            .sheet(isPresented: $asksToLeave) {
                LeaveSheet(title: "Leave without saving?", text: text, stay: "Keep working", leave: "Leave without saving") { asksToLeave = false; dismiss() }
            }
    }
}

/// Options, a preview where it helps, and one button.
private struct FormScreen: View {
    @Bindable var session: ToolSession
    let shake: Int
    let onAdd: () -> Void
    let onRun: () -> Void
    @State private var preview = LivePreview()
    @State private var estimate = SizeEstimate()

    private var tool: Tool { session.tool }
    private var first: InputFile? { session.files.first }
    /// Sizes can be worked out for one file only.
    private var single: InputFile? { session.files.count == 1 ? first : nil }
    private var showsPreview: Bool { (tool.previews || tool.id == "compress") && first?.kind == .pdf }
    private var note: String {
        if let p = session.problem, p.isQuiet { return p.text }
        if tool.id == "encrypt" { return "Locked with strong encryption." }
        if let time = SpeedLog().estimate(tool.id.rawValue, pages: session.totalPages) { return time }
        if session.files.isEmpty || tool.screen == .camera { return "Everything stays on this iPhone." }
        return session.files.count == 1 ? "Your original file is kept." : "Your original files are kept."
    }
    /// Everything the preview depends on.
    private struct Inputs: Equatable { let file: InputFile?; let values: OptionValues; let pages: Int? }
    private var inputs: Inputs { Inputs(file: first, values: session.form.values, pages: first.flatMap { session.facts[$0.url]?.pages }) }
    private var trailing: [String: [String: String?]] { tool.id == "compress" && single != nil ? ["level": estimate.texts] : [:] }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if tool.screen == .camera { ScanStrip(files: session.files, onAdd: onAdd) { session.remove(at: $0) } } else { FilesSummary(session: session, onAdd: onAdd) }
                if showsPreview { PreviewPanel(preview: preview) }
                OptionsForm(tool: tool, state: $session.form, pageCount: session.pageCount, problems: session.problems, shake: shake, trailing: trailing, picks: session.picks.url, hidden: session.hidden)
                if let caution = tool.caution { NoteBox(text: caution) }
                if let tip = session.tip { TipBox(text: tip) }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively).screen()
        .bottomBar {
            Text(note).font(.caption100).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center).frame(maxWidth: .infinity).contentTransition(.opacity).animation(Motion.quick, value: note)
            PrimaryButton(session.buttonTitle, action: onRun).disabled(session.problem != nil || !session.hasEnoughFiles).accessibilityIdentifier("run")
        }
        .onChange(of: inputs, initial: true) { _, now in
            guard showsPreview, let file = now.file, let pages = now.pages else { return }
            preview.update(tool, file: file, values: now.values, pageCount: pages, isReady: tool.previews && session.problem == nil)
        }
        .task(id: single) {
            guard tool.id == "compress", let single, let facts = session.facts[single.url] else { return }
            await estimate.start(tool, file: single, facts: facts)
        }
        .onDisappear { preview.stop() }
    }
}

/// One file, or a list that opens to take files out.
private struct FilesSummary: View {
    let session: ToolSession
    let onAdd: () -> Void
    @State private var isOpen = false
    var body: some View {
        VStack(spacing: 10) {
            if session.files.isEmpty {
                Button { Haptics.tap(); onAdd() } label: {
                    Label("Add a saved file", systemImage: "plus").font(.button100).foregroundStyle(Theme.crimson).frame(maxWidth: .infinity, minHeight: 52)
                        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }.contentShape(.rect)
                }.buttonStyle(PressStyle())
            } else {
                HStack(spacing: 8) {
                    if session.files.count == 1, let file = session.files.first { FileChip(file: file, facts: session.facts[file.url]) } else { many }
                    if session.canAddMore {
                        Button { Haptics.tap(); onAdd() } label: { Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.crimson).frame(width: 36, height: 36).background(Theme.tint, in: .circle).frame(width: 44, height: 44) }
                            .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel("Add more files").accessibilityIdentifier("addMore")
                    }
                }
                if isOpen, session.files.count > 1 { list.transition(.opacity.combined(with: .move(edge: .top))) }
            }
        }.animation(Motion.settle, value: isOpen).animation(Motion.settle, value: session.files)
    }
    private var many: some View {
        Button { isOpen.toggle(); Haptics.tick() } label: {
            HStack(spacing: 12) {
                ZStack {
                    ForEach(Array(session.files.prefix(3).enumerated().reversed()), id: \.offset) { i, f in PageThumb(file: f, width: 36, height: 48).offset(x: CGFloat(i) * 5, y: CGFloat(i) * -3) }
                }.frame(width: 48, height: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(session.files.count) files").font(.rowTitle).foregroundStyle(Theme.ink)
                    Text(Bytes.text(session.totalSize)).font(.caption100).foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSoft).rotationEffect(.degrees(isOpen ? 180 : 0))
            }.contentShape(.rect)
        }.buttonStyle(.plain).accessibilityHint(isOpen ? "Hides the list" : "Shows the list")
    }
    private var list: some View {
        Card {
            ForEach(Array(session.files.enumerated()), id: \.offset) { i, f in
                if i > 0 { Theme.line.frame(height: 1).padding(.leading, 16) }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.url.lastPathComponent).font(.caption100.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        Text(session.facts[f.url]?.detail ?? " ").font(.small).foregroundStyle(Theme.inkSoft)
                    }
                    Spacer(minLength: 0)
                    Button { session.remove(at: i); Haptics.tap() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Remove \(f.name)")
                }.padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 54)
            }
        }
    }
}

/// The pages scanned so far.
private struct ScanStrip: View {
    let files: [InputFile]
    let onAdd: () -> Void
    let onRemove: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(files.count == 1 ? "1 scan" : "\(files.count) scans")
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(files.enumerated()), id: \.element) { i, f in
                        PageThumb(file: f, width: 104, height: 138).overlay(alignment: .topTrailing) {
                            Button { withAnimation(Motion.settle) { onRemove(i) }; Haptics.tap() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink).frame(width: 26, height: 26).background(Theme.card, in: .circle).overlay { Circle().strokeBorder(Theme.line) }.frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Remove scan \(i + 1)")
                        }
                    }
                    Button { Haptics.tap(); onAdd() } label: {
                        VStack(spacing: 8) { Image(systemName: "plus").font(.system(size: 20, weight: .semibold)); Text("Scan more").font(.small.weight(.semibold)) }.foregroundStyle(Theme.crimson).frame(width: 104, height: 138)
                            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }.contentShape(.rect)
                    }.buttonStyle(PressStyle())
                }.padding(.horizontal, Theme.gutter)
            }.scrollIndicators(.hidden).padding(.horizontal, -Theme.gutter)
        }
    }
}

/// Shown when a tool was opened without the files it needs.
private struct NeedsFiles: View {
    let title: String
    let text: String
    let button: String
    let icon: String
    let action: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: icon).font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.crimson).frame(width: 76, height: 76).background(Theme.tint, in: .circle).padding(.bottom, 12).accessibilityHidden(true)
            Text(title).font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.bodyText).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center)
            Spacer(); Spacer()
        }
        .padding(.horizontal, 36).screen().bottomBar { PrimaryButton(button, icon: "plus", action: action).accessibilityIdentifier("addFiles") }
    }
}

/// Asks for the password of a locked PDF, right where it is needed.
private struct LockedFile: View {
    let file: InputFile
    let session: ToolSession
    let onChooseAnother: () -> Void
    @State private var password = ""
    @State private var isWrong = false
    @State private var isChecking = false
    @State private var shake = 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FileChip(file: file, facts: session.facts[file.url])
                Image(systemName: "lock").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.crimson).frame(width: 64, height: 64).background(Theme.tint, in: .circle).padding(.top, 28).accessibilityHidden(true)
                Text("This file is locked").font(.sectionTitle).foregroundStyle(Theme.ink).padding(.top, 16).accessibilityAddTraits(.isHeader)
                Text("Enter its password to go on. It's used only on this iPhone and isn't saved.").font(.bodyText).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                PasswordField(title: "Password", text: $password, isProblem: isWrong, submit: .go, onSubmit: unlock).modifier(Shake(trigger: shake)).padding(.top, 20)
                if isWrong { FieldNote(text: "That password doesn't open this file. Check it and try again.", isProblem: true).padding(.top, 8) }
            }.padding(.horizontal, Theme.gutter).padding(.top, 8)
        }
        .screen()
        .bottomBar {
            PrimaryButton("Unlock", isBusy: isChecking, action: unlock).disabled(password.isEmpty).accessibilityIdentifier("unlock")
            SecondaryButton("Choose another file", action: onChooseAnother)
        }
        .onChange(of: password) { withAnimation(Motion.quick) { isWrong = false } }
    }
    private func unlock() {
        guard !password.isEmpty, !isChecking else { return }
        isChecking = true
        Task {
            let opened = await session.unlock(file, password: password)
            isChecking = false
            if opened { Haptics.success(); Keyboard.hide() } else { Haptics.error(); withAnimation(Motion.quick) { isWrong = true }; shake += 1 }
        }
    }
}

/// Grey shapes in place of the options, only if reading the file takes longer than a blink.
private struct LoadingScreen: View {
    @State private var slow = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if slow {
                HStack(spacing: 12) { Skeleton(radius: 4).frame(width: 40, height: 52); VStack(alignment: .leading, spacing: 8) { Skeleton().frame(width: 170, height: 14); Skeleton().frame(width: 100, height: 11) } }
                Skeleton(radius: Theme.cardRadius).frame(height: 190)
                ForEach(0..<3, id: \.self) { _ in Skeleton(radius: 16).frame(height: 62) }
            }
            Spacer()
        }
        .padding(.horizontal, Theme.gutter).padding(.top, 8).screen().accessibilityLabel("Reading the file")
        .task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { withAnimation(Motion.quick) { slow = true } } }
    }
}
