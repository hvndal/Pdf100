import Foundation
import Observation
import PDFKit
import SwiftUI
import ToolModel
import UIKit

/// Settings that tools read. Kept in one place so every tool starts from the same choice.
enum Preferences {
    static let paperKey = "defaultPaper"
    static let papers: [Choice] = [Choice("a4", "A4"), Choice("letter", "Letter"), Choice("legal", "Legal")]
    /// The page size for new pages. Letter where people measure in inches, A4 elsewhere, until the person picks one.
    static var paper: String {
        let saved = UserDefaults.standard.string(forKey: paperKey)
        return papers.contains { $0.id == saved } ? saved ?? "a4" : regional
    }
    static var regional: String { Locale.current.measurementSystem == .us ? "letter" : "a4" }

    /// A tool's starting options, with the person's page size filled in where the tool asks for one.
    static func options(for tool: Tool) -> OptionValues {
        var values = OptionValues(defaultsFor: tool)
        if tool.options.contains(where: { $0.id == "paper" }), !LaunchFlags.isTest { values["paper"] = .string(paper) }
        return values
    }
}

/// How the app was started. Tests pass these; people never do.
enum LaunchFlags {
    private static let all = ProcessInfo.processInfo.arguments
    static let isTest = all.contains("-uitest") || all.contains("-onboarding")
    static let showsOnboarding = all.contains("-onboarding")
    static let isEmpty = all.contains("-empty")
    static let addsLocked = all.contains("-locked")
}

/// What the shell itself remembers: onboarding, the tools used and the words searched for.
@MainActor @Observable final class ShellModel {
    private(set) var needsOnboarding: Bool
    private(set) var tools = ToolHistory()
    private(set) var searches = SearchHistory()
    private(set) var paper: String
    /// A tool that was tapped before any file was chosen.
    var asking: Tool?
    /// True while a search covers the screen, so the tab bar steps aside.
    var isSearching = false
    /// The App Store has said whether the unlock was bought. Ads wait for this, so someone who paid never sees one. Stays false in tests.
    var isStoreReady = false
    /// Files known to be scans, for the filter on the Files tab. The key changes when the file does.
    var scans: [String: Bool] = [:]
    /// Nil in tests, which must neither read nor leave anything behind.
    @ObservationIgnored private let saved: UserDefaults?

    init() {
        saved = LaunchFlags.isTest ? nil : UserDefaults.standard
        needsOnboarding = LaunchFlags.isTest ? LaunchFlags.showsOnboarding : !UserDefaults.standard.bool(forKey: "onboarded")
        paper = LaunchFlags.isTest ? "a4" : Preferences.paper
        tools = Self.read("tools", saved) ?? ToolHistory()
        searches = Self.read("searches", saved) ?? SearchHistory()
    }
    private static func read<T: Decodable>(_ key: String, _ from: UserDefaults?) -> T? { from?.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func write<T: Encodable>(_ value: T, _ key: String) { if let saved, let data = try? JSONEncoder().encode(value) { saved.set(data, forKey: key) } }

    func finishOnboarding() { withAnimation(Motion.glide) { needsOnboarding = false }; saved?.set(true, forKey: "onboarded") }
    func used(_ id: ToolID) { tools.record(id); write(tools, "tools") }
    func searched(_ text: String) { searches.record(text); write(searches, "searches") }
    func clearSearches() { searches.clear(); write(searches, "searches") }
    func setPaper(_ id: String) { paper = id; saved?.set(id, forKey: Preferences.paperKey) }
}

extension AppModel {
    /// Opens a tool, asking for files first if it needs some.
    func start(_ tool: Tool, with files: [InputFile] = [], shell: ShellModel) {
        if files.isEmpty, tool.input.min > 0 { shell.asking = tool } else { open(.tool(tool.id, files)) }
    }
    /// The screens open on the current tab.
    var path: [Route] { switch tab { case .home: homePath; case .tools: toolsPath; case .files: filesPath } }
    /// True if opening files on Home would close a tool: one on this tab, or one left open on Home. It may hold a result that isn't saved.
    var hasOpenTool: Bool { (path + homePath).contains { if case .tool = $0 { true } else { false } } }
}

extension Library {
    /// Takes files that arrived through the share menu. A file that can't be copied stays waiting instead of being lost.
    func takeShared() async -> [InputFile] {
        guard let inbox = Self.sharedInbox,
              let urls = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return [] }
        var files: [InputFile] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let copy = try? await add([url]) else { continue }
            files += copy
            try? FileManager.default.removeItem(at: url)
        }
        return files
    }
    func item(for file: InputFile) -> LibraryItem? { items.first { $0.url.standardizedFileURL == file.url.standardizedFileURL } }
}

/// The two files the interface tests work with.
enum Samples {
    static let names = ["Lease agreement.pdf", "Invoice 0423.pdf"]
    static let locked = "Locked statement.pdf"
    static let password = "hunter2"

    @MainActor static func prepare() {
        let folder = Library.folder
        for name in names + [locked] { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        guard !LaunchFlags.isEmpty, !LaunchFlags.showsOnboarding else { return }
        write(names[1], pages: ["Invoice 0423", "Payment details"])
        write(names[0], pages: ["Lease agreement", "Rent and deposit", "Signatures"])
        if LaunchFlags.addsLocked {
            write(locked, pages: ["Statement"])
            let url = folder.appending(path: locked)
            if let data = try? Data(contentsOf: url), let doc = PDFDocument(data: data) {
                _ = doc.write(to: url, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password])
            }
        }
    }
    @MainActor private static func write(_ name: String, pages: [String]) {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for title in pages {
                c.beginPage()
                (title as NSString).draw(at: CGPoint(x: 64, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
                let body = Array(repeating: "This page was made to test the app. It has a few lines of plain text.", count: 9).joined(separator: "\n\n")
                (body as NSString).draw(in: CGRect(x: 64, y: 130, width: 467, height: 620), withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
            }
        }
        try? data.write(to: Library.folder.appending(path: name))
    }
}
