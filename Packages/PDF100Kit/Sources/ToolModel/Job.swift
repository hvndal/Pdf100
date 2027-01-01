import Foundation

public struct InputFile: Sendable, Hashable, Codable {
    public var url: URL
    /// The name to show and to base output names on, without its extension.
    public var name: String
    public var password: String?
    public init(url: URL, name: String? = nil, password: String? = nil) {
        self.url = url; self.name = name ?? url.deletingPathExtension().lastPathComponent; self.password = password
    }
    public var kind: FileKind? { FileKind.of(extension: url.pathExtension) }
}

/// One page in a rearranged document.
public struct PageSlot: Sendable, Hashable, Codable {
    /// Zero-based page of the original.
    public var source: Int
    /// Extra clockwise turn in degrees: 0, 90, 180 or 270.
    public var rotation: Int
    public init(source: Int, rotation: Int = 0) { self.source = source; self.rotation = rotation }
}

/// Something placed on a page. Coordinates are PDF points in the page's crop box as people see it:
/// origin at the top left, x to the right, y down, after the page's own rotation is applied.
public struct PageMark: Sendable, Hashable, Codable, Identifiable {
    public struct Point: Sendable, Hashable, Codable { public var x, y: Double; public init(_ x: Double, _ y: Double) { self.x = x; self.y = y } }
    public struct Rect: Sendable, Hashable, Codable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    }
    public struct Stroke: Sendable, Hashable, Codable {
        public var points: [Point]
        public var width: Double
        public init(points: [Point], width: Double) { self.points = points; self.width = width }
    }
    public enum Shape: String, Sendable, Hashable, Codable { case rectangle, ellipse, line, arrow }
    public enum Kind: Sendable, Hashable, Codable {
        case text(String, size: Double, bold: Bool, font: String)
        /// PNG or JPEG data, drawn to fill `rect`.
        case image(Data)
        /// Freehand strokes in page coordinates.
        case ink([Stroke])
        case highlight([Rect]), underline([Rect]), strikethrough([Rect])
        case shape(Shape, lineWidth: Double, filled: Bool)
        case note(String)
        case check, cross
        case redact
        /// Replaces the text found inside `rect`. An empty string deletes it.
        case replaceText(original: String, with: String)
        /// Replaces the picture under `rect`. Nil deletes it.
        case replaceImage(Data?)
        case crop
    }
    public var id: UUID
    public var page: Int
    public var rect: Rect
    public var rotation: Double
    /// Hex color such as "#1B1A1C".
    public var color: String
    public var opacity: Double
    public var kind: Kind
    public init(page: Int, rect: Rect, kind: Kind, color: String = "#1B1A1C", opacity: Double = 1, rotation: Double = 0, id: UUID = UUID()) {
        self.id = id; self.page = page; self.rect = rect; self.kind = kind; self.color = color; self.opacity = opacity; self.rotation = rotation
    }
}

public struct Bookmark: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var title: String
    /// Zero-based.
    public var page: Int
    public var children: [Bookmark]
    public init(title: String, page: Int, children: [Bookmark] = [], id: UUID = UUID()) { self.id = id; self.title = title; self.page = page; self.children = children }
}

/// A field of a fillable form.
public struct FormField: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: Sendable, Hashable, Codable { case text(multiline: Bool), checkbox, radio(options: [String]), choice(options: [String]), signature, button }
    /// Fully qualified field name.
    public var id: String
    public var label: String
    public var page: Int
    /// In the same page space as `PageMark`.
    public var rect: PageMark.Rect
    public var kind: Kind
    public var value: String
    public var isReadOnly: Bool
    /// A list where more than one choice can be picked. The value then has one choice per line.
    public var allowsSeveral: Bool
    public init(id: String, label: String, page: Int, rect: PageMark.Rect, kind: Kind, value: String, isReadOnly: Bool = false, allowsSeveral: Bool = false) {
        self.id = id; self.label = label; self.page = page; self.rect = rect; self.kind = kind; self.value = value; self.isReadOnly = isReadOnly; self.allowsSeveral = allowsSeveral
    }
}

/// Input that comes from a screen richer than a list of options.
public enum ToolPayload: Sendable {
    case none
    /// The new page order from the page grid. Missing pages are deleted, repeated pages are duplicated.
    case pages([PageSlot])
    /// Selected zero-based pages from the page grid, for tools that act on a selection.
    case selection([Int])
    /// Zero-based, inclusive ranges, one output file each.
    case parts([ClosedRange<Int>])
    case marks([PageMark])
    case bookmarks([Bookmark])
    /// Field name to value. Checkboxes use "On" and "Off".
    case formValues([String: String])
    /// Attachments to add and names to remove.
    case attachments(add: [URL], remove: [String])
}

public struct ToolProgress: Sendable, Equatable {
    /// 0 to 1, or nil if unknown.
    public var fraction: Double?
    /// What is happening, for example "Page 9 of 14".
    public var step: String
    public init(_ fraction: Double?, _ step: String) { self.fraction = fraction; self.step = step }
    public static func page(_ n: Int, of total: Int) -> ToolProgress { ToolProgress(Double(n) / Double(max(1, total)), "Page \(n) of \(total)") }
}

public struct ToolJob: Sendable {
    public var tool: ToolID
    public var files: [InputFile]
    public var options: OptionValues
    public var payload: ToolPayload
    /// A private folder for this job. Outputs go here. The app deletes it when it is no longer needed.
    public var directory: URL
    public var report: @Sendable (ToolProgress) -> Void
    public init(tool: ToolID, files: [InputFile], options: OptionValues, payload: ToolPayload = .none, directory: URL, report: @escaping @Sendable (ToolProgress) -> Void = { _ in }) {
        self.tool = tool; self.files = files; self.options = options; self.payload = payload; self.directory = directory; self.report = report
    }
    /// A path in the job folder that doesn't exist yet. Never overwrites: adds " 2", " 3" and so on.
    public func output(_ name: String, _ ext: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = String((safe.isEmpty ? "Document" : safe).prefix(120))
        var url = directory.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = directory.appendingPathComponent("\(base) \(n).\(ext)"); n += 1 }
        return url
    }
}

public struct ReportRow: Sendable, Hashable { public var label, value: String; public init(_ label: String, _ value: String) { self.label = label; self.value = value } }
public struct ReportSection: Sendable, Hashable { public var title: String; public var rows: [ReportRow]; public init(_ title: String, _ rows: [ReportRow]) { self.title = title; self.rows = rows } }

public struct ToolResult: Sendable {
    /// Finished files, all inside the job folder.
    public var files: [URL]
    /// One plain sentence about what happened, for example "38 MB is now 9 MB. That's 76% smaller."
    public var message: String
    /// Things the person should check. Shown in amber. Use these for partial results, never hide them.
    public var notes: [String]
    /// Good to know, but nothing to check: how to print it, for example. Shown quietly.
    public var tips: [String]
    /// Text to show and copy.
    public var text: String?
    public var report: [ReportSection]
    public init(files: [URL], message: String, notes: [String] = [], tips: [String] = [], text: String? = nil, report: [ReportSection] = []) {
        self.files = files; self.message = message; self.notes = notes; self.tips = tips; self.text = text; self.report = report
    }
}

/// A problem explained the way the interface shows it: what happened, what to do, and the tool that fixes it.
public struct ToolError: Error, LocalizedError, Equatable, Sendable {
    public var title: String
    public var message: String
    public var fix: ToolID?
    public init(_ title: String, _ message: String, fix: ToolID? = nil) { self.title = title; self.message = message; self.fix = fix }
    public var errorDescription: String? { title }
    public var recoverySuggestion: String? { message }

    public static let locked = ToolError("This PDF is locked", "Enter its password first.")
    public static let damaged = ToolError("This file couldn't be opened", "It looks damaged. Repairing it first usually fixes this.", fix: "repair")
    public static let noPages = ToolError("Nothing is selected", "Pick at least one page.")
    public static func unreadable(_ name: String) -> ToolError { ToolError("\(name) couldn't be read", "It may be damaged, or saved in a format this tool doesn't know.") }
}

/// Does the work for one or more tools. Implementations live in the PDFTools module.
///
/// Rules: never change an input file, write only inside `job.directory`, call `job.report` at least once per page,
/// call `Task.checkCancellation()` in every loop, and report partial success in `notes`.
public protocol ToolRunner: Sendable {
    static var tools: [ToolID] { get }
    init()
    func run(_ job: ToolJob) async throws -> ToolResult
}
