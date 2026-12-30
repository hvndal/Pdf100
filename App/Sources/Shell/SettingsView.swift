import AppIntents
import SwiftUI
import ToolModel

/// Only settings people actually change. Everything else has a good default.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var isRestoring = false
    @State private var note: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 8) { ShellLabel("New pages"); paper }
                VStack(spacing: 8) { ShellLabel("Ads"); ads }
                VStack(spacing: 8) { ShellLabel("Privacy"); privacy }
                VStack(spacing: 8) { ShellLabel("More"); more }
                Text("Version \(Self.version)").font(.small).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 10).padding(.bottom, 32)
        }
        .screen()
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .alert("Restore purchase", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } }), presenting: note) { _ in Button("OK") {} } message: { Text($0) }
    }
    /// The address of your published privacy policy, such as "https://example.com/privacy". App Review wants the link inside the app too.
    /// The row shows up as soon as this is filled in.
    private static let policy = ""
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    private var paper: some View {
        Card {
            Menu {
                Picker("Page size", selection: Binding(get: { shell.paper }, set: { Haptics.tick(); shell.setPaper($0) })) {
                    ForEach(Preferences.papers) { Text($0.title).tag($0.id) }
                }
            } label: {
                Row(icon: "doc", title: "Page size", detail: "What tools start with", highlighted: true) {
                    HStack(spacing: 6) {
                        Text(Preferences.papers.first { $0.id == shell.paper }?.title ?? "A4").font(.caption100)
                        Image(systemName: "chevron.up.chevron.down").font(.small).accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.inkSoft)
                }
            }
            .buttonStyle(.plain).accessibilityIdentifier("paper")
        }
    }

    private var ads: some View {
        Card {
            if app.store.isUnlocked {
                Row(icon: "checkmark.seal", title: "Ads are removed", detail: "Thank you for supporting PDF 100.", highlighted: true) { EmptyView() }
            } else {
                Button { Haptics.tap(); app.showsUnlock = true } label: {
                    Row(icon: "sparkles", title: "Remove ads", detail: "One payment. Yours for good.", highlighted: true) { SettingsChevron() }
                }
                .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("remove-ads")
                RowDivider()
                Button { restore() } label: {
                    Row(icon: "arrow.clockwise", title: "Restore purchase", detail: "If you already paid on this Apple Account", highlighted: true) { if isRestoring { ProgressView() } }
                }
                .buttonStyle(PressStyle(scale: 0.99)).disabled(isRestoring)
                if app.ads.canChangePrivacy {
                    RowDivider()
                    Button { Task { await app.ads.changePrivacy() } } label: {
                        Row(icon: "hand.raised", title: "Ad privacy choices", detail: "Change what you agreed to", highlighted: true) { SettingsChevron() }
                    }
                    .buttonStyle(PressStyle(scale: 0.99))
                }
            }
        }
    }
    private func restore() {
        isRestoring = true
        Task {
            defer { isRestoring = false }
            do { note = try await app.store.restore() ? "Your purchase is back. Ads are removed." : "No earlier purchase was found on this Apple Account." } catch is CancellationError {
                // They changed their mind, so there's nothing to report.
            } catch {
                note = "The App Store couldn't be reached. Check your connection and try again."
            }
        }
    }

    private var privacy: some View {
        Card {
            NavigationLink { PrivacyView() } label: {
                Row(icon: "shield", title: "Your files stay on this iPhone", detail: "No uploads and no account", highlighted: true) { SettingsChevron() }
            }
            .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("privacy")
            if let policy = URL(string: Self.policy) {
                RowDivider()
                Link(destination: policy) {
                    Row(icon: "doc.plaintext", title: "Privacy policy", detail: "Opens in your browser", highlighted: true) { SettingsChevron() }
                }
                .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("privacy-policy")
            }
        }
    }
    private var more: some View {
        Card {
            NavigationLink { SavedSignaturesView() } label: { Row(icon: "signature", title: "Saved signatures", detail: "Kept only on this iPhone", highlighted: true) { SettingsChevron() } }
                .buttonStyle(PressStyle())
            RowDivider()
            NavigationLink { ShortcutsView() } label: { Row(icon: "mic", title: "Siri and Shortcuts", highlighted: true) { SettingsChevron() } }
                .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("shortcuts")
            RowDivider()
            NavigationLink { LicensesView() } label: { Row(icon: "info.circle", title: "Open source licenses", highlighted: true) { SettingsChevron() } }
                .buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("licenses")
        }
    }
}

private struct SettingsChevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.small).foregroundStyle(Theme.inkSoft).accessibilityHidden(true) }
}

/// What happens to files, and what the ads do. Written to be exactly true.
struct PrivacyView: View {
    private struct Point: Identifiable { let icon: String, title: String, text: String; var id: String { title } }
    private let points = [
        Point(icon: "iphone", title: "Your files never leave this iPhone", text: "Every tool runs on this device. Nothing you open, scan or make is uploaded, and there is no account. Copies are kept in the app's own folder, which you can see in the Files app and delete at any time."),
        Point(icon: "link", title: "When the app goes online", text: "If you type a web address, the app loads that page or file. The App Store is asked about your purchase. Ads load from Google. That's all."),
        Point(icon: "megaphone", title: "Ads come from Google", text: "Ads keep the app free. Google may use information about your device, such as its advertising ID if you allow it, to choose and count ads. Google never gets your files, their names or what's in them."),
        Point(icon: "checkmark.seal", title: "Paying removes the ads", text: "After you buy the unlock, the app stops loading ads."),
        Point(icon: "camera", title: "Camera and photos", text: "The camera is used only while you scan. The app sees only the photos you pick."),
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(points) { p in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: p.icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.crimson)
                            .frame(width: 40, height: 40).background(Theme.tint, in: .rect(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.title).font(.rowTitle).foregroundStyle(Theme.ink)
                            Text(p.text).font(.bodyText).foregroundStyle(Theme.inkSoft)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.vertical, 16)
        }
        .screen()
        .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}

/// What Siri understands. iOS adds these by itself, so there is nothing to set up.
struct ShortcutsView: View {
    private struct Phrase: Identifiable { let tool: ToolID, words: String; var id: ToolID { tool } }
    private let phrases = [
        Phrase(tool: "compress", words: "Compress a PDF with PDF 100"), Phrase(tool: "merge", words: "Merge PDFs with PDF 100"),
        Phrase(tool: "ocr", words: "Make a PDF searchable with PDF 100"), Phrase(tool: "encrypt", words: "Protect a PDF with PDF 100"),
        Phrase(tool: "from-jpg", words: "Turn pictures into a PDF with PDF 100"), Phrase(tool: "from-camera", words: "Open a tool in PDF 100"),
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Run a tool by voice or from the Shortcuts app. Say one of these to Siri:").font(.bodyText).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
                Card {
                    ForEach(Array(phrases.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { RowDivider() }
                        Row(icon: Catalog.tool(p.tool)?.icon ?? "mic", title: "“\(p.words)”", highlighted: true) { EmptyView() }
                    }
                }
                Text("More tools are available as actions inside the Shortcuts app.").font(.caption100).foregroundStyle(Theme.inkSoft)
                ShortcutsLink().frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 12)
        }
        .screen()
        .navigationTitle("Siri and Shortcuts").navigationBarTitleDisplayMode(.inline)
    }
}
