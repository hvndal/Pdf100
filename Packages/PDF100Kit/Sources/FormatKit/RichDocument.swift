import Foundation

/// A document as flowing content. Text extracted from a PDF becomes this, and every "PDF to ..." writer reads it.
public struct RichDocument: Sendable, Equatable {
    public var title: String
    public var author: String
    /// BCP 47, for example "en".
    public var language: String
    public var blocks: [Block]
    /// Picture data (JPEG or PNG) by id.
    public var images: [String: Data]
    public init(title: String = "", author: String = "", language: String = "en", blocks: [Block] = [], images: [String: Data] = [:]) {
        self.title = title; self.author = author; self.language = language; self.blocks = blocks; self.images = images
    }

    public struct Run: Sendable, Equatable {
        public var text: String
        public var bold, italic, underline: Bool
        /// Points, or nil for the body size.
        public var size: Double?
        /// "#RRGGBB", or nil for the default.
        public var color: String?
        public var font: String?
        public var link: String?
        public init(_ text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false, size: Double? = nil, color: String? = nil, font: String? = nil, link: String? = nil) {
            self.text = text; self.bold = bold; self.italic = italic; self.underline = underline; self.size = size; self.color = color; self.font = font; self.link = link
        }
    }
    public enum Alignment: String, Sendable, Equatable { case left, center, right, justify }
    public enum Block: Sendable, Equatable {
        /// Level 1 to 6.
        case heading(level: Int, [Run])
        case paragraph([Run], Alignment)
        /// Level 0 is the outermost list.
        case listItem([Run], ordered: Bool, level: Int)
        /// Rows of cells. The first row is a header if `header` is true.
        case table([[[Run]]], header: Bool)
        /// Size in points on the page.
        case image(id: String, width: Double, height: Double)
        case pageBreak
    }
}

/// HTML plus the files it refers to, ready to be laid out as pages.
public struct HTMLBundle: Sendable, Equatable {
    /// A complete document. Refers to resources by relative path.
    public var html: String
    public var resources: [String: Data]
    public var title: String
    /// Page size in points when the format fixes it (slides), otherwise nil.
    public var pageSize: (width: Double, height: Double)?
    /// What couldn't be read, in sentences for the person whose file it is.
    public var notes: [String]
    public init(html: String, resources: [String: Data] = [:], title: String = "", pageSize: (width: Double, height: Double)? = nil, notes: [String] = []) {
        self.html = html; self.resources = resources; self.title = title; self.pageSize = pageSize; self.notes = notes
    }
    public static func == (a: HTMLBundle, b: HTMLBundle) -> Bool { a.html == b.html && a.resources == b.resources && a.title == b.title }
}

/// One slide for `PptxWriter`. Positions are points from the top left.
public struct SlideContent: Sendable {
    public struct TextBox: Sendable {
        public var x, y, width, height: Double
        public var paragraphs: [[RichDocument.Run]]
        public init(x: Double, y: Double, width: Double, height: Double, paragraphs: [[RichDocument.Run]]) { self.x = x; self.y = y; self.width = width; self.height = height; self.paragraphs = paragraphs }
    }
    public var width, height: Double
    /// JPEG or PNG that fills the slide.
    public var background: Data?
    public var boxes: [TextBox]
    public init(width: Double, height: Double, background: Data? = nil, boxes: [TextBox] = []) { self.width = width; self.height = height; self.background = background; self.boxes = boxes }
}

public struct FormatError: Error, Equatable, CustomStringConvertible {
    public enum Reason: Sendable { case damaged, unsupported, protected, tooLarge }
    public let reason: Reason
    public let message: String
    public init(_ reason: Reason, _ message: String) { self.reason = reason; self.message = message }
    public var description: String { message }
}
