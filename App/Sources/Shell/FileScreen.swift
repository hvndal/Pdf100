import PDFTools
import SwiftUI
import ToolModel

/// What to do with a file: at most three suggestions, each with a reason, then everything else.
struct FileScreen: View {
    @State private var files: [InputFile]
    @State private var traits: [FileTraits]?
    @State private var showsSkeleton = false
    @State private var browsing: Browse?
    @State private var adding = false
    @State private var sharing = false
    @State private var preparing: ToolID?
    /// Converting pictures takes a while. Kept so it stops when someone goes back or opens something else.
    @State private var work: Task<Void, Never>?
    @State private var problem: ToolError?
    @Environment(AppModel.self) private var app

    init(files: [InputFile]) { _files = State(initialValue: files) }

    /// The full list of tools, at one group or at the search.
    private struct Browse: Identifiable { let group: ToolGroup?; var id: String { group?.rawValue ?? "search" } }

    var body: some View {
        Group {
            if let i = lockedIndex { locked(i).id(files[i].url).transition(.opacity)
            } else { main.transition(.opacity) }
        }
        .screen()
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { more } }
        .task(id: files) { await look() }
        .onDisappear { work?.cancel() }
        // Another tab stays in front of this screen without closing it.
        .onChange(of: app.tab) { work?.cancel() }
        .sheet(item: $browsing) { b in FileToolsSheet(files: files, group: b.group) { open($0) } }
        .sheet(isPresented: $adding) { AddFileSheet(kinds: FileKind.openable, allowsMany: true) { new in files += new.filter { !files.contains($0) } } }
        .sheet(isPresented: $sharing) { ShellShareSheet(urls: files.map(\.url)).presentationDetents([.medium, .large]) }
        .alert(problem?.title ?? "", isPresented: showsProblem, presenting: problem) { _ in Button("OK") {} } message: { p in Text(p.message) }
    }

    private func locked(_ i: Int) -> some View {
        let several = files.count > 1
        let position: String? = several ? "\(files[i].name) (\(i + 1) of \(files.count))" : nil
        let skip: () -> Void = { withAnimation(Motion.glide) { leaveOut(i) } }
        return LockedFileView(file: files[i], position: position, onUnlock: { open in withAnimation(Motion.glide) { files[i] = open } }, onLeaveOut: several ? skip : nil)
    }
    private var showsProblem: Binding<Bool> { Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }) }

    // MARK: Looking at the files

    private var lockedIndex: Int? { traits.flatMap { t in t.count == files.count ? t.firstIndex(where: { $0.isLocked }) : nil } }
    private func look() async {
        let slow = Task { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { showsSkeleton = true } }
        let found = await FileReader.traits(for: files)
        slow.cancel()
        guard !Task.isCancelled else { return }
        withAnimation(Motion.settle) { traits = found; showsSkeleton = false }
    }
    private func leaveOut(_ i: Int) {
        files.remove(at: i); traits?.remove(at: i)
        if files.isEmpty { app.goBack() }
    }
    private func open(_ tool: Tool) { app.open(.tool(tool.id, files)) }

    /// Opens a suggested tool. Pictures that need converting first are converted here, from copies.
    private func open(_ s: Suggestion) {
        Haptics.tap()
        guard s.preparation != .none, let most = Catalog.tool(s.tool)?.input.max else { app.open(.tool(s.tool, files)); return }
        preparing = s.tool
        work = Task {
            defer { preparing = nil }
            do {
                let ready = try await FilePreparer.prepare(Array(files.prefix(most)), s.preparation)
                try Task.checkCancellation()
                app.open(.tool(s.tool, ready))
            } catch {
                guard !Task.isCancelled else { return }
                problem = error as? ToolError ?? ToolError("The pictures couldn't be read", "One of them may be damaged. Try again without it.")
            }
        }
    }

    // MARK: Screen

    private var main: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                head.appear(0)
                if let traits, traits.count == files.count { suggested(Suggestions.pick(for: traits)) } else if showsSkeleton { skeleton }
                if traits != nil { others.appear(5) }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var head: some View {
        if files.count == 1, let file = files.first {
            Button { app.open(.viewer(file)) } label: {
                HStack(alignment: .top, spacing: 16) {
                    ShellThumb(file: file, width: 84, height: 112)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.url.lastPathComponent).font(.sectionTitle).foregroundStyle(Theme.ink).lineLimit(3)
                        Text(totals).font(.caption100).foregroundStyle(Theme.inkSoft)
                        tags
                    }
                    .multilineTextAlignment(.leading).padding(.top, 6)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(scale: 0.99))
            .accessibilityHint("Opens the file").accessibilityIdentifier("open-file")
        } else {
            HStack(spacing: 18) {
                ZStack {
                    ForEach(Array(files.prefix(3).enumerated().reversed()), id: \.offset) { i, file in
                        ShellThumb(file: file, width: 72, height: 96).offset(x: CGFloat(i) * 9, y: CGFloat(i) * -7)
                    }
                }
                .padding(.trailing, 18).padding(.top, 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(files.count) files selected").font(.sectionTitle).foregroundStyle(Theme.ink)
                    Text(totals).font(.caption100).foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }
    private var totals: String {
        guard let traits else { return " " }
        let pages = traits.compactMap(\.pages)
        let line = Wording.facts(pages: pages.isEmpty ? nil : pages.reduce(0, +), bytes: traits.reduce(0) { $0 + $1.bytes })
        return files.count == 1 ? line : line + " in total"
    }
    @ViewBuilder private var tags: some View {
        if let t = traits?.first {
            let names = [t.isScan ? "Scanned" : nil, t.hasText ? nil : "No text", t.formFields > 0 ? "Form" : nil, t.isUnlocked ? "Has a password" : nil].compactMap { $0 }
            if !names.isEmpty {
                ShellFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(names, id: \.self) { name in
                        Text(name).font(.small.weight(.medium)).foregroundStyle(Theme.inkSoft).padding(.horizontal, 10).padding(.vertical, 4).background(Theme.soft, in: .capsule)
                    }
                }
            }
        }
    }

    @ViewBuilder private func suggested(_ list: [Suggestion]) -> some View {
        if list.isEmpty {
            NoteBox(text: files.count > 1 ? "No single tool takes these files together. Open them one at a time, or pick files of the same kind." : "PDF 100 has no tool for this kind of file.")
        } else {
            VStack(spacing: 8) {
                ShellLabel(files.count == 1 ? "Suggested for this file" : "Suggested for these files")
                Card {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { RowDivider() }
                        SuggestionRow(suggestion: s, isBusy: preparing == s.tool) { open(s) }.appear(i * 2 + 1)
                    }
                }
                .disabled(preparing != nil)
            }
        }
    }

    @ViewBuilder private var others: some View {
        let groups = FileTools.groups(for: files)
        if !groups.isEmpty {
            VStack(spacing: 8) {
                ShellLabel("Or do something else")
                SearchButton(prompt: "Search all tools") { browsing = Browse(group: nil) }
                ShellFlow { ForEach(groups) { g in ShellChip(title: g.title) { browsing = Browse(group: g) } } }
            }
        }
    }

    private var skeleton: some View {
        VStack(spacing: 8) {
            ShellLabel("Checking the file")
            Card {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 14) {
                        Skeleton(radius: 12).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 8) { Skeleton().frame(width: 140, height: 12); Skeleton().frame(width: 190, height: 10) }
                        Spacer()
                    }
                    .padding(.horizontal, 14).frame(height: 62)
                }
            }
        }
    }

    private var more: some View {
        Menu {
            Button { adding = true } label: { Label("Add more files", systemImage: "plus") }
            if files.count == 1, let file = files.first, lockedIndex == nil { Button { app.open(.viewer(file)) } label: { Label("Open", systemImage: "eye") } }
            Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
        } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.ink).frame(width: 44, height: 44) }
            .accessibilityLabel("More")
    }
}

private struct SuggestionRow: View {
    let suggestion: Suggestion
    let isBusy: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Row(icon: Catalog.tool(suggestion.tool)?.icon ?? "doc", title: suggestion.title, detail: suggestion.reason, highlighted: true) {
                if isBusy { ProgressView() } else { RowChevron() }
            }
        }
        .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("suggestion-\(suggestion.tool.rawValue)")
    }
}

/// The tools that can take some files as they are.
enum FileTools {
    static func all(for files: [InputFile]) -> [Tool] {
        let kinds = files.compactMap(\.kind)
        guard kinds.count == files.count else { return [] }
        return Tool.taking(kinds, count: files.count)
    }
    static func groups(for files: [InputFile]) -> [ToolGroup] {
        let used = Set(all(for: files).map(\.group))
        return ToolGroup.allCases.filter(used.contains)
    }
}

/// Every tool that takes the chosen files, at one group or as a search.
private struct FileToolsSheet: View {
    let files: [InputFile]
    let group: ToolGroup?
    let onPick: (Tool) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let tools = FileTools.all(for: files)
        if let group {
            NavigationStack {
                ScrollView {
                    ToolList(tools: tools.filter { $0.group == group }) { pick($0) }.padding(.horizontal, Theme.gutter).padding(.vertical, 12)
                }
                .screen()
                .navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationCornerRadius(28)
        } else {
            ToolSearchView(tools: tools, onClose: { dismiss() }) { onPick($0) }.padding(.top, 8).presentationCornerRadius(28)
        }
    }
    private func pick(_ tool: Tool) { dismiss(); onPick(tool) }
}

/// Gets mixed files ready for one tool.
enum FilePreparer {
    static func prepare(_ files: [InputFile], _ how: Preparation) async throws -> [InputFile] {
        var out: [InputFile] = []
        for file in files {
            try Task.checkCancellation()
            guard let kind = file.kind else { throw ToolError.unreadable(file.name) }
            switch how {
            case .none: out.append(file)
            case .imagesToJPG:
                if kind == .jpg { out.append(file); continue }
                guard let url = await Intake.fit([file.url], to: [.jpg]).first else { throw ToolError.unreadable(file.name) }
                out.append(InputFile(url: url, name: file.name))
            case .imagesToPDF:
                if kind == .pdf { out.append(file); continue }
                let id = Suggestions.maker(for: kind)
                guard let tool = Catalog.tool(id) else { throw ToolError.unreadable(file.name) }
                let folder = FileManager.default.temporaryDirectory.appending(path: "Intake/\(UUID().uuidString)")
                let result = try await ToolEngine.run(ToolJob(tool: id, files: [file], options: Preferences.options(for: tool), directory: folder))
                guard let url = result.files.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { throw ToolError.unreadable(file.name) }
                out.append(InputFile(url: url, name: file.name))
            }
        }
        return out
    }
}

/// Asks for a password before anything else can happen.
struct LockedFileView: View {
    let file: InputFile
    /// Says which file this is, when there are several.
    var position: String?
    let onUnlock: (InputFile) -> Void
    var onLeaveOut: (() -> Void)?
    @State private var password = ""
    @State private var isShown = false
    @State private var isWrong = false
    @State private var isChecking = false
    @State private var shakes: CGFloat = 0
    @State private var explains = false
    @FocusState private var focused: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "lock").font(.system(size: 28, weight: .medium)).foregroundStyle(Theme.crimson)
                    .frame(width: 76, height: 76).background(Theme.tint, in: .circle).padding(.bottom, 10).accessibilityHidden(true)
                Text("This PDF is locked").font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text(position ?? file.url.lastPathComponent).font(.caption100).foregroundStyle(Theme.inkSoft).lineLimit(2)
                // Above the field, because the button and the keyboard cover what is below it.
                Text(isWrong ? "That password didn't work. Try again." : "Enter its password to open it.").font(.bodyText).foregroundStyle(isWrong ? Theme.crimson : Theme.inkSoft)
                field.padding(.top, 18)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.gutter).padding(.top, 24).padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .bottomBar {
            PrimaryButton("Unlock", isBusy: isChecking) { unlock() }.disabled(password.isEmpty)
            Button(onLeaveOut == nil ? "I don't have the password" : "Leave this file out") {
                if let onLeaveOut { onLeaveOut() } else { explains = true }
            }
            .font(.bodyText).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 44)
        }
        .onAppear { focused = true }
        .alert("The password is needed", isPresented: $explains) { Button("Go back") { app.goBack() }; Button("Try a password", role: .cancel) {} } message: {
            Text("A locked PDF can't be opened without its password, by this app or any other. Ask the person who sent it.")
        }
    }

    private var field: some View {
        HStack(spacing: 4) {
            Group {
                if isShown { TextField("Password", text: $password) } else { SecureField("Password", text: $password) }
            }
            .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused($focused).submitLabel(.go).onSubmit { unlock() }.foregroundStyle(Theme.ink)
            // Everything around it is centered. A centered password puts the cursor in front of the text when someone taps the middle.
            .multilineTextAlignment(.leading)
            .accessibilityIdentifier("password")
            Button { isShown.toggle(); focused = true } label: {
                Image(systemName: isShown ? "eye.slash" : "eye").foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(isShown ? "Hide password" : "Show password")
        }
        .font(.bodyText).padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 52)
        .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isWrong || focused ? Theme.crimson : Theme.line, lineWidth: 1.5) }
        .modifier(SidewaysShake(travel: shakes))
        .onChange(of: password) { withAnimation(Motion.quick) { isWrong = false } }
    }

    private func unlock() {
        guard !password.isEmpty, !isChecking else { return }
        var open = file
        open.password = password
        isChecking = true
        Task {
            let t = await FileReader.traits(for: [open])
            isChecking = false
            if t.first?.isLocked == false {
                focused = false
                Haptics.success()
                onUnlock(open)
            } else {
                Haptics.error()
                withAnimation(Motion.quick) { isWrong = true }
                if !still { withAnimation(.linear(duration: 0.3)) { shakes += 3 } }
                AccessibilityNotification.Announcement("That password didn't work. Try again.").post()
            }
        }
    }
}

/// Moves something left and right once for each whole step of `travel`.
private struct SidewaysShake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat { get { travel } set { travel = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 8 * sin(travel * 2 * .pi), y: 0)) }
}
