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

/// A private temporary folder that disappears when nothing uses it any more.
final class JobFolder: Sendable {
    let url: URL
    /// Clears what an earlier, interrupted run of the app left behind. Runs once, before the first folder is made.
    private static let root: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Jobs", isDirectory: true)
        try? FileManager.default.removeItem(at: u)
        return u
    }()
    init() {
        url = Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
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

    var problem: FormLogic.Problem? { FormLogic.problem(tool, form, fileCount: files.count, pageCount: pageCount, needsPassword: needsPassword) }
    var buttonTitle: String { FormLogic.buttonTitle(tool, form.values, fileCount: files.count, pageCount: files.count == 1 ? pageCount : nil) }

    func load() async {
        for f in files where facts[f.url] == nil { facts[f.url] = await FileFacts.read(f) }
        await prefill()
    }
    func add(_ more: [InputFile]) async {
        files = limited(files + more.filter { f in f.kind.map { tool.input.kinds.contains($0) } ?? false })
        await load()
    }
    func replace(_ new: [InputFile]) async { files = limited(Self.usable(new, tool)); facts = [:]; didPrefill = false; await load() }
    /// Pages from the camera. The scan tool takes nothing else, so they skip the check for file kinds.
    func takeScans(_ scans: [InputFile]) async { files += scans; await load() }
    func remove(at i: Int) { if files.indices.contains(i) { files.remove(at: i) } }
    func setOrder(_ new: [InputFile]) { files = new }
    /// Returns true if the password opens the file.
    func unlock(_ file: InputFile, password: String) async -> Bool {
        var open = file; open.password = password
        let f = await FileFacts.read(open)
        guard !f.isLocked else { return false }
        files = files.map { $0.url == file.url ? open : $0 }
        facts[file.url] = f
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
    /// Shows what the file says about itself now, ready to be changed.
    private func prefill() async {
        guard tool.id == "metadata", !didPrefill, let file = files.first, facts[file.url]?.pages != nil else { return }
        didPrefill = true
        let info = await Task.detached { try? FileInfo.read(file) }.value ?? [:]
        for key in ["title", "author", "subject", "keywords"] { if let v = info[key], !v.isEmpty { form.values[key] = .string(v) } }
    }
}
