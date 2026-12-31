import SwiftUI
import ToolModel
import UIKit

/// The whole app: launch, onboarding, three tabs and what floats above them.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var shell = ShellModel()
    @State private var isLaunching = true
    @State private var isCollecting = false
    /// More may have been shared while the first files were being copied.
    @State private var collectsAgain = false

    var body: some View {
        @Bindable var app = app
        ZStack {
            if shell.needsOnboarding {
                OnboardingView { files in finish(with: files) }.transition(.opacity)
            } else {
                MainTabs(isLaunching: isLaunching).transition(.opacity)
            }
            if isLaunching { LaunchView { isLaunching = false }.zIndex(1) }
        }
        .environment(shell)
        .sheet(isPresented: $app.showsUnlock) { UnlockSheet() }
        .task { await start() }
        .onOpenURL { url in Task { await open(url) } }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await collect() } }
        }
    }

    private func start() async {
        if LaunchFlags.isTest { Samples.prepare() }
        PDF100Shortcuts.updateAppShortcutParameters()
        await app.library.refresh()
        #if DEBUG && targetEnvironment(simulator)
        await DebugLaunch.open(app)
        #endif
        await collect()
        if !LaunchFlags.isTest { await app.store.start(); shell.isStoreReady = true }
    }
    private func finish(with files: [InputFile]) {
        shell.finishOnboarding()
        if !files.isEmpty { app.open(.files(files)) }
    }

    /// Opens files from other apps and pdf100:// links.
    private func open(_ url: URL) async {
        if url.scheme?.lowercased() == "pdf100" {
            guard let id = DeepLink.tool(in: url), let tool = Catalog.tool(id) else { return }
            if shell.needsOnboarding { shell.finishOnboarding() }
            app.start(tool, shell: shell)
            return
        }
        do {
            let files = try await app.library.add([url])
            // iOS leaves its own copy here when another app hands a file over.
            if url.deletingLastPathComponent().lastPathComponent == "Inbox", url.path.hasPrefix(Library.folder.path) { try? FileManager.default.removeItem(at: url) }
            if shell.needsOnboarding { shell.finishOnboarding() }
            show(files)
        } catch { app.say("That file couldn't be opened. Try adding it from Files") }
    }
    /// Brings in what arrived through the share menu.
    private func collect() async {
        // Launching and coming to the front both ask for this. Two at once would bring in the same file twice.
        guard !isCollecting else { collectsAgain = true; return }
        isCollecting = true
        defer { isCollecting = false }
        var files: [InputFile] = []
        repeat { collectsAgain = false; files += await app.library.takeShared() } while collectsAgain
        guard !files.isEmpty else { return }
        if shell.needsOnboarding { shell.finishOnboarding() }
        show(files)
    }
    /// Someone in the middle of a tool keeps their place. The new files are in the list, one tap away.
    private func show(_ files: [InputFile]) {
        if app.hasOpenTool {
            app.say(files.count == 1 ? "\(files[0].name) was added to Files" : "\(files.count) files were added to Files")
        } else {
            app.tab = .home
            app.homePath = [.files(files)]
        }
    }
}

/// The three tabs, each with its own screens, and the floating bar.
private struct MainTabs: View {
    let isLaunching: Bool
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var visited: Set<AppTab> = [.home]

    var body: some View {
        @Bindable var app = app
        @Bindable var shell = shell
        ZStack(alignment: .bottom) {
            tab(.home) { NavigationStack(path: $app.homePath) { HomeView().shellRoutes() } }
            tab(.tools) { NavigationStack(path: $app.toolsPath) { ToolsView().shellRoutes() } }
            tab(.files) { NavigationStack(path: $app.filesPath) { FilesView().shellRoutes() } }
            if showsBar { TabBar(tab: $app.tab).padding(.bottom, 4).transition(.move(edge: .bottom).combined(with: .opacity)) }
            if let toast = app.toast { ToastView(toast: toast).id(toast.id).padding(.bottom, 80).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Motion.settle, value: showsBar)
        .background(Theme.paper.ignoresSafeArea())
        .sheet(item: $shell.asking) { tool in
            AddFileSheet(kinds: tool.input.kinds, allowsMany: tool.input.max > 1) { files in app.open(.tool(tool.id, files)) }
        }
        .onChange(of: app.tab) { _, now in visited.insert(now) }
        .onChange(of: app.homePath) { old, new in note(old, new) }
        .onChange(of: app.toolsPath) { old, new in note(old, new) }
        .onChange(of: app.filesPath) { old, new in note(old, new) }
        .onChange(of: PendingTool.shared.id, initial: true) { _, id in
            guard let id, let tool = Catalog.tool(id) else { return }
            PendingTool.shared.id = nil
            app.start(tool, shell: shell)
        }
        .task(id: canStartAds) { if canStartAds { await app.ads.start { canStartAds && !app.store.isUnlocked } } }
    }

    private var showsBar: Bool { app.path.isEmpty && !shell.isSearching }
    /// Ads start only on a calm first screen after onboarding, so their consent question never interrupts a job.
    private var canStartAds: Bool { !isLaunching && shell.isStoreReady && app.path.isEmpty && !shell.isSearching && shell.asking == nil && !app.showsUnlock }
    /// Remembers a tool when its screen opens, however it was reached.
    private func note(_ old: [Route], _ new: [Route]) {
        if new.count > old.count, case let .tool(id, _)? = new.last { shell.used(id) }
    }

    /// Tabs keep their place while hidden. Each is built the first time it's opened.
    @ViewBuilder private func tab<V: View>(_ t: AppTab, @ViewBuilder _ content: () -> V) -> some View {
        if visited.contains(t) || app.tab == t {
            ZoomSpace { content() }
                .opacity(app.tab == t ? 1 : 0)
                .allowsHitTesting(app.tab == t)
                .accessibilityHidden(app.tab != t)
                .animation(.easeInOut(duration: 0.2), value: app.tab)
        }
    }
}

private extension View {
    func shellRoutes() -> some View { navigationDestination(for: Route.self) { RouteView(route: $0) } }
}

private struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case let .group(group): GroupView(group: group)
        case let .files(files):
            if files.count == 1, let file = files.first { FileScreen(files: files).zoomTarget(file.url.lastPathComponent) } else { FileScreen(files: files) }
        case let .tool(id, files): if let tool = Catalog.tool(id) { ToolScreenView(tool: tool, files: files) }
        case let .viewer(file): ViewerView(file: file).zoomTarget(file.url.lastPathComponent)
        case .settings: SettingsView()
        }
    }
}

/// The floating bar with Home, Tools and Files.
private struct TabBar: View {
    @Binding var tab: AppTab
    var body: some View {
        HStack(spacing: 0) {
            item(.home, "Home", "house")
            item(.tools, "Tools", "square.grid.2x2")
            item(.files, "Files", "folder")
        }
        .padding(.horizontal, 10)
        .frame(width: 268, height: 62)
        .background(Theme.card, in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.line) }
        .shadow(color: .black.opacity(0.08), radius: 24, y: 8)
        // Large text would burst the capsule. Holding an item shows its name in large type instead.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
    private func item(_ t: AppTab, _ title: String, _ icon: String) -> some View {
        let isOn = tab == t
        return Button { guard tab != t else { return }; Haptics.tick(); withAnimation(.easeInOut(duration: 0.2)) { tab = t } } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).symbolVariant(isOn ? .fill : .none).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(isOn ? Theme.crimson : Theme.inkSoft)
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("tab-\(title.lowercased())")
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: icon) }
    }
}

/// A short message that leaves on its own. Swipe it down to dismiss it sooner.
private struct ToastView: View {
    let toast: AppModel.Toast
    @State private var drag: CGFloat = 0
    @State private var isGone = false
    @State private var isUsed = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).accessibilityHidden(true)
            Text(toast.text).font(.caption100.weight(.medium)).lineLimit(2)
            Spacer(minLength: 8)
            if let undo = toast.undo {
                Button("Undo") { guard !isUsed else { return }; isUsed = true; Haptics.tap(); undo(); leave() }
                    .font(.caption100.weight(.semibold)).foregroundStyle(Color(red: 0xF7 / 255, green: 0xB9 / 255, blue: 0xC5 / 255))
                    .frame(minWidth: 44, minHeight: 44).contentShape(.rect).accessibilityIdentifier("undo")
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 18).padding(.trailing, toast.undo == nil ? 18 : 12).frame(minHeight: 52)
        // The same dark plate in both modes, with an edge that shows on a dark screen.
        .background(Color(red: 0x1B / 255, green: 0x1A / 255, blue: 0x1C / 255), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.12)) }
        .padding(.horizontal, Theme.gutter)
        .offset(y: max(0, drag)).opacity(isGone ? 0 : 1)
        .allowsHitTesting(!isGone)
        .gesture(DragGesture(minimumDistance: 8).onChanged { drag = $0.translation.height }.onEnded { v in
            if v.translation.height > 24 { leave() } else { withAnimation(Motion.settle) { drag = 0 } }
        })
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
    }
    private func leave() { withAnimation(Motion.leave) { drag = 90; isGone = true } }
}
