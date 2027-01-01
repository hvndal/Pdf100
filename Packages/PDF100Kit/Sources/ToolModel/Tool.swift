import Foundation

/// Identifies one of the 100 tools. The raw value is stable: it is used in deep links, shortcuts and analytics-free usage history.
public struct ToolID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
}

/// The eight groups shown on the Tools tab.
public enum ToolGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case organize, layout, export, create, scan, edit, protect, optimize
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .organize: "Organize"
        case .layout: "Layout and color"
        case .export: "Export"
        case .create: "Create PDF"
        case .scan: "Scan and OCR"
        case .edit: "Edit and sign"
        case .protect: "Protect"
        case .optimize: "Optimize"
        }
    }
    public var summary: String {
        switch self {
        case .organize: "Merge, split, reorder, rotate"
        case .layout: "Crop, resize, numbers, color"
        case .export: "To Word, ebook, images, text"
        case .create: "From photos, Word, Excel, web"
        case .scan: "Searchable text, scan cleanup"
        case .edit: "Sign, fill, highlight, stamp"
        case .protect: "Passwords, redaction, privacy"
        case .optimize: "Compress, repair, inspect"
        }
    }
    /// SF Symbol.
    public var icon: String {
        switch self {
        case .organize: "square.stack"
        case .layout: "slider.horizontal.3"
        case .export: "square.and.arrow.up.on.square"
        case .create: "doc.badge.plus"
        case .scan: "doc.viewfinder"
        case .edit: "signature"
        case .protect: "lock"
        case .optimize: "wand.and.stars"
        }
    }
}

/// Kinds of files the app can open.
public enum FileKind: String, CaseIterable, Codable, Sendable {
    case pdf, jpg, png, heic, webp, tiff, bmp, gif, svg, epub, comic, markdown, html, text, rtf
    case word, excel, powerpoint, openDocument, iWork, email, certificate, csv
    public var extensions: [String] {
        switch self {
        case .pdf: ["pdf"]
        case .jpg: ["jpg", "jpeg"]
        case .png: ["png"]
        case .heic: ["heic", "heif"]
        case .webp: ["webp"]
        case .tiff: ["tif", "tiff"]
        case .bmp: ["bmp"]
        case .gif: ["gif"]
        case .svg: ["svg"]
        case .epub: ["epub"]
        case .comic: ["cbz", "cbr"]
        case .markdown: ["md", "markdown"]
        case .html: ["html", "htm", "webarchive"]
        case .text: ["txt", "log"]
        case .rtf: ["rtf"]
        case .word: ["docx", "doc"]
        case .excel: ["xlsx", "xls"]
        case .powerpoint: ["pptx", "ppt"]
        case .openDocument: ["odt", "ods", "odp"]
        case .iWork: ["pages", "numbers", "key"]
        case .email: ["eml", "msg"]
        case .certificate: ["p12", "pfx"]
        case .csv: ["csv"]
        }
    }
    public static func of(extension ext: String) -> FileKind? {
        let e = ext.lowercased()
        return allCases.first { $0.extensions.contains(e) }
    }
    public static let images: [FileKind] = [.jpg, .png, .heic, .webp, .tiff, .bmp, .gif]
}

/// What a tool needs before it can open.
public struct InputSpec: Sendable, Equatable {
    public var kinds: [FileKind]
    public var min: Int
    public var max: Int
    public init(_ kinds: [FileKind] = [.pdf], min: Int = 1, max: Int = 1) { self.kinds = kinds; self.min = min; self.max = max }
    public static let pdf = InputSpec()
    /// Any number of PDFs, each processed on its own.
    public static let pdfs = InputSpec([.pdf], min: 1, max: 50)
    public static let none = InputSpec([], min: 0, max: 0)
}

/// The screen layout a tool uses. Tools share layouts so learning one teaches the rest.
public enum ToolScreen: String, Codable, Sendable, CaseIterable {
    /// Options (maybe none), an optional live preview, one button.
    case form
    /// Page ranges shown as parts on a strip of thumbnails.
    case parts
    /// Several files in an order the person sets.
    case fileList
    /// A grid of page thumbnails to select, move, turn or delete.
    case pageGrid
    /// Something is placed, drawn or marked on a page.
    case onPage
    /// Fill in the fields of a form.
    case fillForm
    /// A tree of chapters to edit.
    case bookmarks
    /// Two documents side by side.
    case compare
    /// The camera.
    case camera
    /// Facts and embedded files of a document.
    case inspector
}

/// What the on-page editor lets people do.
public enum MarkMode: String, Codable, Sendable { case sign, stamp, annotate, place, redact, editContent, crop }

public struct Choice: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String?
    public init(_ id: String, _ title: String, _ detail: String? = nil) { self.id = id; self.title = title; self.detail = detail }
}

public enum OptionValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), strings([String]), file(URL)
}

/// One control on a tool's screen.
public struct OptionSpec: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Cards with a title and a line of detail.
        case cards([Choice])
        /// A segmented control, for two to four short choices.
        case segments([Choice])
        /// A row that opens a menu, for longer lists.
        case menu([Choice])
        case toggle
        case slider(ClosedRange<Double>, step: Double, unit: String)
        case number(ClosedRange<Double>, unit: String)
        case text(placeholder: String, multiline: Bool)
        case password(confirm: Bool)
        /// Pages such as "1-3, 8". An empty string means every page.
        case pages
        /// A hex color such as "#C2183C".
        case color
        case image
        case file([FileKind])
        /// A list of words.
        case words(placeholder: String)
    }
    public let id: String
    public let title: String
    public let help: String?
    public let kind: Kind
    public let defaultValue: OptionValue
    /// Shown only when another option has one of these values.
    public let visibleWhen: (option: String, values: [String])?

    public init(_ id: String, _ title: String, _ kind: Kind, _ value: OptionValue, help: String? = nil, when: (String, [String])? = nil) {
        self.id = id; self.title = title; self.kind = kind; defaultValue = value; self.help = help
        visibleWhen = when.map { (option: $0.0, values: $0.1) }
    }
    public static func == (a: OptionSpec, b: OptionSpec) -> Bool { a.id == b.id && a.title == b.title && a.kind == b.kind && a.defaultValue == b.defaultValue }
}

/// The values a person picked, with the tool's defaults behind them.
public struct OptionValues: Sendable, Equatable, Codable {
    public var values: [String: OptionValue]
    public init(_ values: [String: OptionValue] = [:]) { self.values = values }
    public init(defaultsFor tool: Tool) { values = Dictionary(uniqueKeysWithValues: tool.options.map { ($0.id, $0.defaultValue) }) }
    public subscript(id: String) -> OptionValue? { get { values[id] } set { values[id] = newValue } }

    public func string(_ id: String) -> String { if case let .string(v)? = values[id] { v } else { "" } }
    public func double(_ id: String, _ fallback: Double = 0) -> Double { if case let .number(v)? = values[id] { v } else { fallback } }
    public func int(_ id: String, _ fallback: Int = 0) -> Int { Int(double(id, Double(fallback)).rounded()) }
    public func bool(_ id: String) -> Bool { if case let .bool(v)? = values[id] { v } else { false } }
    public func strings(_ id: String) -> [String] { if case let .strings(v)? = values[id] { v } else { [] } }
    public func file(_ id: String) -> URL? { if case let .file(v)? = values[id] { v } else { nil } }
}

/// Everything the interface needs to know about a tool.
public struct Tool: Sendable, Identifiable, Equatable {
    public let id: ToolID
    /// Position in the published list of 100.
    public let number: Int
    public let name: String
    /// One plain line that says what it does.
    public let summary: String
    /// SF Symbol.
    public let icon: String
    public let group: ToolGroup
    public let input: InputSpec
    public let screen: ToolScreen
    public let markMode: MarkMode?
    public let options: [OptionSpec]
    /// The main button. It says what will happen.
    public let action: String
    /// What the progress screen says while running, for example "Compressing".
    public let working: String
    /// Everyday words that should find this tool.
    public let keywords: [String]
    /// True if the options screen should show a live preview of the first page.
    public let previews: Bool
    /// Said as a warning before running: something can get lost or leak, or a person has to check the result.
    public let caution: String?
    /// Good to know before running, with nothing to worry about. Said quietly.
    public let tip: String?
    public static func == (a: Tool, b: Tool) -> Bool { a.id == b.id }
}
