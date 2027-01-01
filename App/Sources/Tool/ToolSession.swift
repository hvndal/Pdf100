import CoreGraphics
import Foundation
import Observation
import PDFTools
import ToolModel

/// What a file is, read without opening it fully.
struct FileFacts: Equatable, Sendable {
    var size = 0
    /// Nil if the file has no pages of its own, such as a Word file.
    var pages: Int?
    var isLocked = false
    var isDamaged = false

    /// "14 pages, 38 MB"
    var detail: String {
        if isLocked { return "Locked, \(Bytes.text(size))" }
        guard let pages else { return Bytes.text(size) }
        return "\(Self.pages(pages)), \(Bytes.text(size))"
    }
    static func pages(_ n: Int) -> String { n == 1 ? "1 page" : "\(n) pages" }

    static func read(_ file: InputFile) async -> FileFacts {
        await Task.detached(priority: .userInitiated) { scan(file) }.value
    }
    private static func scan(_ file: InputFile) -> FileFacts {
        var out = FileFacts()
        out.size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard file.kind == .pdf else { return out }
        guard let document = CGPDFDocument(file.url as CFURL) else { out.isDamaged = true; return out }
        if !document.isUnlocked, let password = file.password { _ = document.unlockWithPassword(password) }
        out.isLocked = !document.isUnlocked
        if !out.isLocked { out.pages = document.numberOfPages; out.isDamaged = document.numberOfPages == 0 }
        return out
    }
}

/// A private folder that disappears when nothing uses it any more.
final class JobFolder: Sendable {
    let url: URL
    /// Clears what an earlier, interrupted run of the app left behind. Runs once, before the first folder is made.
    private static let root: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Jobs", isDirectory: true)
        try? FileManager.default.removeItem(at: u)
        return u
    }()
    /// Temporary, unless it gets another home.
    init(in home: URL? = nil) {
        url = (home ?? Self.root).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// The files jobs make, until they are saved. iOS can close the app while the person is somewhere else, so they don't wait
/// with the temporary files. Each job's folder has a note of what isn't saved yet, and the next start of the app offers that.
@MainActor @Observable final class UnsavedResults {
    static let shared: UnsavedResults = {
        let home = URL.applicationSupportDirectory.appendingPathComponent("Unsaved", isDirectory: true)
        // Tests start the app again and again, and none should find what another one left.
        if LaunchFlags.isTest { try? FileManager.default.removeItem(at: home) }
        return UnsavedResults(home: home)
    }()
    private let home: URL
    /// What an earlier run of the app left behind.
    private(set) var files: [URL]
    @ObservationIgnored private var folders: [URL]
    /// True until the person has been asked about `files`.
    var isDue: Bool

    init(home: URL) {
        let found = Self.found(in: home)
        self.home = home
        files = found.flatMap(\.files); folders = found.map(\.folder); isDue = !found.isEmpty
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var folder = home, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
    func newFolder() -> JobFolder { JobFolder(in: home) }
    /// Call once they are saved or not wanted.
    func clear() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        files = []; folders = []; isDue = false
    }

    static let noteName = ".unsaved.json"
    /// Writes down which of a job's files would be lost now. The note goes away when there are none.
    static func note(_ files: [URL], in folder: URL) {
        let note = folder.appendingPathComponent(noteName)
        // Paths inside the folder, because the app's own folder can move when the app is updated.
        let names = files.compactMap { file in file.pathComponents.lastIndex(of: folder.lastPathComponent).map { file.pathComponents.dropFirst($0 + 1).joined(separator: "/") } }
        if names.isEmpty { try? FileManager.default.removeItem(at: note) } else { try? JSONEncoder().encode(names).write(to: note, options: .atomic) }
    }
    /// Oldest first. Folders without a note hold jobs that never finished or files that were saved, so they go.
    private static func found(in home: URL) -> [(date: Date, folder: URL, files: [URL])] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        var out: [(date: Date, folder: URL, files: [URL])] = []
        for folder in folders {
            let note = folder.appendingPathComponent(noteName)
            let names = (try? Data(contentsOf: note)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            let files = names.map { folder.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            if files.isEmpty { try? FileManager.default.removeItem(at: folder); continue }
            let date = (try? FileManager.default.attributesOfItem(atPath: note.path))?[.modificationDate] as? Date
            out.append((date ?? .distantPast, folder, files))
        }
        return out.sorted { $0.date < $1.date }
    }
}

/// Everything one visit to a tool needs: the files, what is known about them, and the chosen options.
@MainActor @Observable final class ToolSession {
    let tool: Tool
    private(set) var files: [InputFile]
    private(set) var facts: [URL: FileFacts] = [:]
    var form: ToolFormState
    /// Problems found when pressing the button, by option id.
    var problems: [String: String] = [:]
    /// Pictures and certificates picked for this job.
    @ObservationIgnored lazy var picks = JobFolder()
    @ObservationIgnored private var didPrefill = false
    /// Files over the tool's limit that nobody has been told about yet.
    @ObservationIgnored private var overLimit = 0

    init(tool: Tool, files: [InputFile]) {
        self.tool = tool
        var state = ToolFormState(tool)
        state.values = Preferences.options(for: tool)
        form = state
        self.files = []
        self.files = limited(Self.usable(files, tool))
    }
    private static func usable(_ files: [InputFile], _ tool: Tool) -> [InputFile] {
        var seen: Set<URL> = []
        let fitting = files.filter { f in f.kind.map { tool.input.kinds.contains($0) } ?? false }
        // Merging a file with itself is fine when asked for on the list, but not by accident on the way in.
        return fitting.filter { seen.insert($0.url).inserted }
    }
    private func limited(_ files: [InputFile]) -> [InputFile] {
        overLimit += max(0, files.count - tool.input.max)
        return Array(files.prefix(tool.input.max))
    }
    /// What to say about files that went over the limit. Nil if there were none, or if it was said already.
    func takeLimitNote() -> String? {
        defer { overLimit = 0 }
        return Wording.overLimit(overLimit, max: tool.input.max)
    }

    var hasEnoughFiles: Bool { files.count >= tool.input.min }
    var canAddMore: Bool { files.count < tool.input.max }
    /// Files that need a password before anything can happen. "Remove a password" asks for it as an option instead.
    var locked: [InputFile] { tool.id == "unlock" ? [] : files.filter { facts[$0.url]?.isLocked == true } }
    var damaged: InputFile? { files.first { facts[$0.url]?.isDamaged == true } }
    var isLoaded: Bool { files.allSatisfy { facts[$0.url] != nil } }
    var totalPages: Int { files.reduce(0) { $0 + (facts[$1.url]?.pages ?? 1) } }
    var totalSize: Int { files.reduce(0) { $0 + (facts[$1.url]?.size ?? 0) } }
    /// Pages every file has, so a page list works for all of them.
    var pageCount: Int? { files.compactMap { facts[$0.url]?.pages }.min() }
    /// A current password is needed only if a file doesn't open without one.
    var needsPassword: Bool { tool.id != "unlock" || !isLoaded || files.contains { facts[$0.url]?.isLocked == true } }

    /// Options with nothing to choose: the page of a file that has only one, and the password of files that are open already.
    var hidden: Set<String> {
        guard !files.isEmpty else { return [] }
        let isOnePage = files.allSatisfy { facts[$0.url]?.pages == 1 }
        // A file that opens without a password can still have limits, and only the owner's password lifts those.
        let isOpen = tool.id == "unlock" && files.allSatisfy { $0.password != nil && facts[$0.url]?.isLocked == false }
        return Set(tool.options.filter { option in
            switch option.kind {
            case .pages: isOnePage
            case .number: isOnePage && option.id == "page"
            case .password: isOpen
            default: false
            }
        }.map(\.id))
    }
    /// What is good to know before running, unless it isn't about these files.
    var tip: String? {
        switch tool.id {
        case "from-office": files.contains { $0.kind == .iWork } ? tool.tip : nil
        case "unlock": hidden.contains("password") ? nil : tool.tip
        default: tool.tip
        }
    }

    var problem: FormLogic.Problem? { FormLogic.problem(tool, form, fileCount: files.count, pageCount: pageCount, needsPassword: needsPassword) }
    var buttonTitle: String { FormLogic.buttonTitle(tool, form.values, fileCount: files.count, pageCount: files.count == 1 ? pageCount : nil) }

    func load() async {
        for f in files where facts[f.url] == nil { facts[f.url] = await FileFacts.read(f) }
        resetHidden()
        await prefill()
    }
    func add(_ more: [InputFile]) async {
        files = limited(files + more.filter { f in f.kind.map { tool.input.kinds.contains($0) } ?? false })
        await load()
    }
    func replace(_ new: [InputFile]) async { files = limited(Self.usable(new, tool)); facts = [:]; didPrefill = false; await load() }
    /// Pages from the camera. The scan tool takes nothing else, so they skip the check for file kinds.
    func takeScans(_ scans: [InputFile]) async { files += scans; await load() }
    func remove(at i: Int) { if files.indices.contains(i) { files.remove(at: i); resetHidden() } }
    func setOrder(_ new: [InputFile]) { files = new }
    /// Returns true if the password opens the file.
    func unlock(_ file: InputFile, password: String) async -> Bool {
        var open = file; open.password = password
        let f = await FileFacts.read(open)
        guard !f.isLocked else { return false }
        files = files.map { $0.url == file.url ? open : $0 }
        facts[file.url] = f
        resetHidden()
        await prefill()
        return true
    }
    /// The files as the job gets them. For "Remove a password", checks the typed password first.
    func filesForJob() async -> [InputFile]? {
        guard tool.id == "unlock" else { return files }
        let password = form.values.string("password")
        var out: [InputFile] = []
        for var f in files {
            if facts[f.url]?.isLocked == true {
                f.password = password
                if await FileFacts.read(f).isLocked { problems["password"] = "That password doesn't open \(f.name)."; return nil }
            } else if !password.isEmpty { f.password = f.password ?? password }
            out.append(f)
        }
        return out
    }
    /// Page 3 of an earlier file must not stop a file with one page, where nobody could see or change it.
    private func resetHidden() {
        let gone = hidden
        for option in tool.options where gone.contains(option.id) { form.values[option.id] = option.defaultValue }
    }
    /// Shows what the file says about itself now, ready to be changed.
    private func prefill() async {
        guard tool.id == "metadata", !didPrefill, let file = files.first, facts[file.url]?.pages != nil else { return }
        didPrefill = true
        let info = await Task.detached { try? FileInfo.read(file) }.value ?? [:]
        for key in ["title", "author", "subject", "keywords"] { if let v = info[key], !v.isEmpty { form.values[key] = .string(v) } }
    }
}
