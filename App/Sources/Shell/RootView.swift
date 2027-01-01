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
    /// Files are on their way in from another app.
    @State private var isBringingIn = false
    /// Shared files that couldn't be copied, so the same ones are mentioned once.
    @State private var missed: [String] = []

    var body: some View {
        @Bindable var app = app
        ZStack {
            if shell.needsOnboarding {
                OnboardingView { files in finish(with: files) }.transition(.opacity)
            } else {
                MainTabs(isBusy: isLaunching || isBringingIn).transition(.opacity)
            }
            if isBringingIn, !isLaunching { AddingPill().transition(.opacity) }
            if isLaunching { LaunchView { isLaunching = false }.zIndex(1) }
        }
        .animation(Motion.quick, value: isBringingIn)
        .environment(shell)
        .sheet(isPresented: $app.showsUnlock) { UnlockSheet() }
        .task { await start() }
        .onOpenURL { url in Task { await open(url) } }
        .onChange(of: phase) { _, now in
            #if DEBUG && targetEnvironment(simulator)
            if now == .background { DebugLaunch.share() }
            #endif
            // Files may have been moved or deleted in the Files app in the meantime.
            if now == .active { Task { await collect(); if !app.library.isLoading { await app.library.refresh() } } }
        }
    }

    private func start() async {
        if LaunchFlags.isTest { Samples.prepare() }
        Library.tidyUp()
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
        isBringingIn = true
        defer { isBringingIn = false }
        // iOS leaves its own copy when another app hands a file over.
        let isOurs = Library.isHandOver(url)
        // No tool opens a raw photo, so it becomes a JPG on the way in.
        let photo = Intake.isRaw(url) ? await Intake.fit([url], to: [.jpg]).first : nil
        defer { if let photo { Intake.cleanUp([photo]) } }
        do {
            let files = try await app.library.add([photo ?? url])
            if isOurs { try? FileManager.default.removeItem(at: url) }
            if shell.needsOnboarding { shell.finishOnboarding() }
            app.show(files, shell: shell)
        } catch { app.say("That file couldn't be opened. Try adding it from Files") }
    }
    /// Brings in what arrived through the share menu.
    private func collect() async {
        // Launching and coming to the front both ask for this. Two at once would bring in the same file twice.
        guard !isCollecting else { collectsAgain = true; return }
        isCollecting = true
        defer { isCollecting = false; isBringingIn = false }
        var files: [InputFile] = [], left: [String] = []
        repeat {
            collectsAgain = false
            let shared = Library.shared()
            guard !shared.isEmpty else { left = []; continue }
            isBringingIn = true
            let got = await app.library.take(shared)
            files += got.files
            left = got.missed
        } while collectsAgain
        if !files.isEmpty {
            if shell.needsOnboarding { shell.finishOnboarding() }
            app.show(files, shell: shell)
        }
        if !left.isEmpty, left != missed { app.say(Wording.stillWaiting(left)) }
        missed = left
    }
}

/// The three tabs, each with its own screens, and the floating bar.
private struct MainTabs: View {
    /// The app is still starting, or files are on their way in from another app.
    let isBusy: Bool
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var visited: Set<AppTab> = [.home]

    var body: some View {
        @Bindable var app = app
        @Bindable var shell = shell
        ZStack(alignment: .bottom) {
            tab(.home) { NavigationStack(path: $app.homePath) { HomeView().shellRoutes(isHidden: app.tab != .home) } }
            tab(.tools) { NavigationStack(path: $app.toolsPath) { ToolsView().shellRoutes(isHidden: app.tab != .tools) } }
            tab(.files) { NavigationStack(path: $app.filesPath) { FilesView().shellRoutes(isHidden: app.tab != .files) } }
            if showsBar { TabBar(tab: $app.tab).padding(.bottom, 4).transition(.move(edge: .bottom).combined(with: .opacity)) }
            // Above the tab bar, or above the two buttons a tool can have, so it never covers what someone wants to tap next.
            if let toast = app.toast { ToastView(toast: toast).id(toast.id).padding(.bottom, app.path.isEmpty ? 80 : 146).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Motion.settle, value: showsBar)
        .background(Theme.paper.ignoresSafeArea())
        .sheet(item: $shell.asking) { tool in
            AddFileSheet(kinds: tool.input.kinds, allowsMany: tool.input.max > 1) { files in app.open(.tool(tool.id, files)) }
        }
        .offersUnsavedResults(when: isCalm)
        .onChange(of: app.tab) { _, now in visited.insert(now) }
        .onChange(of: app.homePath) { old, new in note(old, new) }
        .onChange(of: app.toolsPath) { old, new in note(old, new) }
        .onChange(of: app.filesPath) { old, new in note(old, new) }
        .onChange(of: PendingTool.shared.id, initial: true) { _, id in
            guard let id, let tool = Catalog.tool(id) else { return }
            PendingTool.shared.id = nil
            app.start(tool, shell: shell)
        }
        // Not `.task`, which would stop halfway when someone opens something and never begin again.
        .onChange(of: canStartAds, initial: true) { _, canStart in
            if canStart { Task { await app.ads.start { canStartAds && !app.store.isUnlocked } } }
        }
    }

    private var showsBar: Bool { app.path.isEmpty && !shell.searching.contains(app.tab) }
    /// A first screen with nothing open on it or on its way.
    private var isCalm: Bool { !isBusy && showsBar && shell.asking == nil && !app.showsUnlock }
    /// Ads start only on a calm first screen after onboarding, so their consent question never interrupts a job. Files that aren't saved yet come first.
    private var canStartAds: Bool { isCalm && shell.isStoreReady && !UnsavedResults.shared.isDue }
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
    func shellRoutes(isHidden: Bool) -> some View {
        background(Silencer(isHidden: isHidden)).navigationDestination(for: Route.self) { RouteView(route: $0) }
    }
}

/// Keeps VoiceOver out of a tab nobody can see. Tells the navigation stack itself, because that is a UIKit view of its own.
struct Silencer: UIViewRepresentable {
    let isHidden: Bool
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ view: Probe, context: Context) { view.isSilent = isHidden; view.apply() }

    final class Probe: UIView {
        var isSilent = false
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        func apply() {
            var next: UIResponder? = self
            while let n = next, !(n is UIViewController) { next = n.next }
            (next as? UIViewController)?.navigationController?.view.accessibilityElementsHidden = isSilent
        }
    }
}

/// Each screen has its route as its identity. Without it, a file that arrives while another one is open would keep the old file's screen.
private struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case let .group(group): GroupView(group: group).id(route)
        case let .files(files):
            if files.count == 1, let file = files.first { FileScreen(files: files).id(route).zoomTarget(file.url.lastPathComponent) } else { FileScreen(files: files).id(route) }
        case let .tool(id, files): if let tool = Catalog.tool(id) { ToolScreenView(tool: tool, files: files).id(route) }
        case let .viewer(file): ViewerView(file: file).id(route).zoomTarget(file.url.lastPathComponent)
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
    @Environment(AppModel.self) private var app
    @State private var drag: CGFloat = 0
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
        .offset(y: max(0, drag))
        .gesture(DragGesture(minimumDistance: 8).onChanged { drag = $0.translation.height }.onEnded { v in
            if v.translation.height > 24 { leave() } else { withAnimation(Motion.settle) { drag = 0 } }
        })
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
    }
    private func leave() { app.end(toast) }
}
