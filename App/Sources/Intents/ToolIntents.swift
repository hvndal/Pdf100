import AppIntents
import Foundation
import Observation
import PDFTools
import ToolModel
import UniformTypeIdentifiers

/// Runs a tool for Siri and Shortcuts, without opening the app.
enum IntentRunner {
    /// Copies the files somewhere private, runs the tool and hands back the results.
    static func run(_ id: ToolID, _ files: [IntentFile], options: [String: OptionValue] = [:], payload: ToolPayload = .none, password: String? = nil) async throws -> (files: [IntentFile], result: ToolResult) {
        guard let tool = Catalog.tool(id) else { throw IntentProblem("This tool isn't in the app.") }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Shortcuts/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let inputs = try copy(files, to: folder.appending(path: "In"), password: password)
        guard inputs.count >= tool.input.min else {
            throw IntentProblem(tool.input.min > 1 ? "\(tool.name) needs at least \(tool.input.min) files." : "\(tool.name) needs a file.")
        }
        var values = Preferences.options(for: tool)
        for (key, value) in options { values[key] = value }
        do {
            let job = ToolJob(tool: id, files: inputs, options: values, payload: payload, directory: folder.appending(path: "Out"))
            let result = try await ToolEngine.run(job)
            // The folder is about to go, so the results travel as data.
            let out = try result.files.map { url in
                IntentFile(data: try Data(contentsOf: url), filename: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension))
            }
            return (out, result)
        } catch let e as ToolError { throw IntentProblem("\(e.title). \(e.message)") }
    }
    static func kind(of file: IntentFile) -> FileKind? {
        if let k = FileKind.of(extension: (file.filename as NSString).pathExtension) { return k }
        guard let ext = file.type?.preferredFilenameExtension else { return nil }
        return FileKind.of(extension: ext)
    }
    private static func copy(_ files: [IntentFile], to folder: URL, password: String?) throws -> [InputFile] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try files.map { file in
            var name = file.filename.replacingOccurrences(of: "/", with: "-")
            if FileKind.of(extension: (name as NSString).pathExtension) == nil, let ext = file.type?.preferredFilenameExtension { name += ".\(ext)" }
            let to = Library.free(name.isEmpty ? "Document.pdf" : name, in: folder)
            if let url = file.fileURL {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try FileManager.default.copyItem(at: url, to: to)
            } else { try file.data.write(to: to) }
            return InputFile(url: to, password: password)
        }
    }
    static func one(_ id: ToolID, _ file: IntentFile, options: [String: OptionValue] = [:], payload: ToolPayload = .none, password: String? = nil) async throws -> (file: IntentFile, result: ToolResult) {
        let done = try await run(id, [file], options: options, payload: payload, password: password)
        guard let first = done.files.first else { throw IntentProblem(done.result.message) }
        return (first, done.result)
    }
}

/// An error Siri can read out.
struct IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    init(_ text: String) { self.text = text }
    var localizedStringResource: LocalizedStringResource { "\(text)" }
}

// MARK: The tools

struct MergeIntent: AppIntent {
    static var title: LocalizedStringResource = "Merge PDFs"
    static var description: IntentDescription? = IntentDescription("Joins several PDFs into one, in the order given.")
    @Parameter(title: "PDFs", supportedTypeIdentifiers: ["com.adobe.pdf"]) var files: [IntentFile]
    static var parameterSummary: some ParameterSummary { Summary("Merge \(\.$files)") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let done = try await IntentRunner.run("merge", files)
        guard let file = done.files.first else { throw IntentProblem(done.result.message) }
        return .result(value: file)
    }
}

enum CompressLevel: String, AppEnum {
    case light, balanced, strong
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Amount"
    static var caseDisplayRepresentations: [CompressLevel: DisplayRepresentation] = [.light: "Light", .balanced: "Balanced", .strong: "Strong"]
}
struct CompressIntent: AppIntent {
    static var title: LocalizedStringResource = "Compress a PDF"
    static var description: IntentDescription? = IntentDescription("Makes a PDF smaller.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    @Parameter(title: "Amount", default: .balanced) var level: CompressLevel
    static var parameterSummary: some ParameterSummary { Summary("Compress \(\.$file)") { \.$level } }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let done = try await IntentRunner.one("compress", file, options: ["level": .string(level.rawValue)])
        return .result(value: done.file, dialog: "\(done.result.message)")
    }
}

struct SearchableIntent: AppIntent {
    static var title: LocalizedStringResource = "Make a PDF searchable"
    static var description: IntentDescription? = IntentDescription("Reads a scan and adds text you can search and copy.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Make \(\.$file) searchable") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let done = try await IntentRunner.one("ocr", file)
        return .result(value: done.file)
    }
}

struct ProtectIntent: AppIntent {
    static var title: LocalizedStringResource = "Protect a PDF"
    static var description: IntentDescription? = IntentDescription("Adds a password, so the PDF opens only for people who know it.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    @Parameter(title: "Password", requestValueDialog: "What password should it have?") var password: String
    static var parameterSummary: some ParameterSummary { Summary("Protect \(\.$file) with \(\.$password)") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard !password.isEmpty else { throw IntentProblem("Choose a password first.") }
        let done = try await IntentRunner.one("encrypt", file, options: ["password": .string(password)])
        return .result(value: done.file)
    }
}

struct RemovePasswordIntent: AppIntent {
    static var title: LocalizedStringResource = "Remove a PDF password"
    static var description: IntentDescription? = IntentDescription("Saves a copy that opens without a password. You need to know the password.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    @Parameter(title: "Password", requestValueDialog: "What is its password?") var password: String
    static var parameterSummary: some ParameterSummary { Summary("Remove the password from \(\.$file) using \(\.$password)") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let done = try await IntentRunner.one("unlock", file, options: ["password": .string(password)], password: password)
        return .result(value: done.file)
    }
}

struct ImagesToPDFIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn pictures into a PDF"
    static var description: IntentDescription? = IntentDescription("Makes one PDF with a page for each picture.")
    @Parameter(title: "Pictures", supportedTypeIdentifiers: ["public.image"]) var pictures: [IntentFile]
    static var parameterSummary: some ParameterSummary { Summary("Turn \(\.$pictures) into a PDF") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        // Pictures of several kinds are made alike first, because the tool takes one kind at a time.
        let kinds: [FileKind] = pictures.compactMap { IntentRunner.kind(of: $0) }
        if let kind = kinds.first, kinds.count == pictures.count, kinds.allSatisfy({ $0 == kind }), FileKind.images.contains(kind) {
            let done = try await IntentRunner.run(Suggestions.maker(for: kind), pictures)
            guard let file = done.files.first else { throw IntentProblem(done.result.message) }
            return .result(value: file)
        }
        var same: [IntentFile] = []
        for p in pictures {
            guard let jpg = Self.jpg(p) else { throw IntentProblem("\(p.filename) couldn't be read as a picture.") }
            same.append(jpg)
        }
        let done = try await IntentRunner.run("from-jpg", same)
        guard let file = done.files.first else { throw IntentProblem(done.result.message) }
        return .result(value: file)
    }
    private static func jpg(_ p: IntentFile) -> IntentFile? {
        let ext = (p.filename as NSString).pathExtension
        let from = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext.isEmpty ? "img" : ext)")
        defer { try? FileManager.default.removeItem(at: from) }
        guard (try? p.data.write(to: from)) != nil, let to = Intake.convert(from, to: .jpg), let data = try? Data(contentsOf: to) else { return nil }
        Intake.cleanUp([to])
        return IntentFile(data: data, filename: "\((p.filename as NSString).deletingPathExtension).jpg", type: .jpeg)
    }
}

struct PDFToJPGIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn a PDF into JPGs"
    static var description: IntentDescription? = IntentDescription("Makes one picture for each page.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Turn \(\.$file) into JPGs") }
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let done = try await IntentRunner.run("to-jpg", [file], options: ["zip": .bool(false)])
        return .result(value: done.files)
    }
}

enum QuarterTurn: String, AppEnum {
    case right, left, half
    var degrees: Int { switch self { case .right: 90; case .left: 270; case .half: 180 } }
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Turn"
    static var caseDisplayRepresentations: [QuarterTurn: DisplayRepresentation] = [.right: "Right", .left: "Left", .half: "Upside down"]
}
struct RotateIntent: AppIntent {
    static var title: LocalizedStringResource = "Rotate a PDF"
    static var description: IntentDescription? = IntentDescription("Turns every page of a PDF.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    @Parameter(title: "Turn", default: .right) var turn: QuarterTurn
    static var parameterSummary: some ParameterSummary { Summary("Rotate \(\.$file) \(\.$turn)") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let count: Int
        do { count = try PDFSource.document(file.data).pageCount } catch let e as ToolError { throw IntentProblem("\(e.title). \(e.message)") }
        let slots = (0..<count).map { PageSlot(source: $0, rotation: turn.degrees) }
        let done = try await IntentRunner.one("rotate", file, payload: .pages(slots))
        return .result(value: done.file)
    }
}

struct PDFToTextIntent: AppIntent {
    static var title: LocalizedStringResource = "Get text from a PDF"
    static var description: IntentDescription? = IntentDescription("Reads the words in a PDF or a picture, scans included.")
    @Parameter(title: "File", supportedTypeIdentifiers: ["com.adobe.pdf", "public.image"]) var file: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Get the text from \(\.$file)") }
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let done = try await IntentRunner.run("ocr-text", [file])
        if let text = done.result.text, !text.isEmpty { return .result(value: text) }
        if let data = done.files.first?.data, let text = String(data: data, encoding: .utf8), !text.isEmpty { return .result(value: text) }
        throw IntentProblem(done.result.message)
    }
}

struct RemoveHiddenDataIntent: AppIntent {
    static var title: LocalizedStringResource = "Remove hidden data from a PDF"
    static var description: IntentDescription? = IntentDescription("Takes out the author, dates, edit history and more before you share a PDF.")
    @Parameter(title: "PDF", supportedTypeIdentifiers: ["com.adobe.pdf"]) var file: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Remove hidden data from \(\.$file)") }
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let done = try await IntentRunner.one("scrub", file)
        return .result(value: done.file)
    }
}

// MARK: Opening the app

/// One of the 100 tools, as Siri and Shortcuts see it.
struct ToolEntity: AppEntity {
    let id: String
    let name: String
    let summary: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"
    static var defaultQuery = ToolQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(summary)") }
    init(_ tool: Tool) { id = tool.id.rawValue; name = tool.name; summary = tool.summary }
}
struct ToolQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ToolEntity] { identifiers.compactMap { Catalog.tool(ToolID(rawValue: $0)).map(ToolEntity.init) } }
    func entities(matching string: String) async throws -> [ToolEntity] { ToolSearch.find(string).map(ToolEntity.init) }
    func suggestedEntities() async throws -> [ToolEntity] { Catalog.all.map(ToolEntity.init) }
}

struct OpenToolIntent: AppIntent {
    static var title: LocalizedStringResource = "Open a tool"
    static var description: IntentDescription? = IntentDescription("Opens PDF 100 at the tool you pick.")
    static var openAppWhenRun = true
    @Parameter(title: "Tool", requestValueDialog: "Which tool?") var tool: ToolEntity
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$tool)") }
    @MainActor func perform() async throws -> some IntentResult {
        PendingTool.shared.id = ToolID(rawValue: tool.id)
        return .result()
    }
}

/// Carries the tool Siri asked for into the interface, which may not be on screen yet.
@MainActor @Observable final class PendingTool {
    static let shared = PendingTool()
    var id: ToolID?
}

// MARK: Phrases

struct PDF100Shortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .red
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CompressIntent(), phrases: ["Compress a PDF with \(.applicationName)", "Make a PDF smaller with \(.applicationName)"], shortTitle: "Compress a PDF", systemImageName: "arrow.down.right.and.arrow.up.left")
        AppShortcut(intent: MergeIntent(), phrases: ["Merge PDFs with \(.applicationName)", "Join PDFs with \(.applicationName)"], shortTitle: "Merge PDFs", systemImageName: "square.stack")
        AppShortcut(intent: SearchableIntent(), phrases: ["Make a PDF searchable with \(.applicationName)"], shortTitle: "Make searchable", systemImageName: "text.viewfinder")
        AppShortcut(intent: ProtectIntent(), phrases: ["Protect a PDF with \(.applicationName)", "Lock a PDF with \(.applicationName)"], shortTitle: "Protect a PDF", systemImageName: "lock")
        AppShortcut(intent: RemovePasswordIntent(), phrases: ["Remove a PDF password with \(.applicationName)", "Unlock a PDF with \(.applicationName)"], shortTitle: "Remove a password", systemImageName: "lock.open")
        AppShortcut(intent: ImagesToPDFIntent(), phrases: ["Turn pictures into a PDF with \(.applicationName)", "Make a PDF with \(.applicationName)"], shortTitle: "Pictures to PDF", systemImageName: "photo.badge.plus")
        AppShortcut(intent: PDFToJPGIntent(), phrases: ["Turn a PDF into pictures with \(.applicationName)"], shortTitle: "PDF to JPG", systemImageName: "photo")
        AppShortcut(intent: RotateIntent(), phrases: ["Rotate a PDF with \(.applicationName)"], shortTitle: "Rotate a PDF", systemImageName: "rotate.right")
        AppShortcut(intent: PDFToTextIntent(), phrases: ["Get text from a PDF with \(.applicationName)"], shortTitle: "Get text", systemImageName: "doc.text.viewfinder")
        AppShortcut(intent: OpenToolIntent(), phrases: ["Open a tool in \(.applicationName)", "Open \(\.$tool) in \(.applicationName)"], shortTitle: "Open a tool", systemImageName: "square.grid.2x2")
    }
}
