import Foundation

/// The 100 tools, in the order of the product list.
public enum Catalog {
    public static let all: [Tool] = organize + layout + export + create + scan + edit + protect + optimize
    private static let index = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static func tool(_ id: ToolID) -> Tool? { index[id] }
    public static func tools(in group: ToolGroup) -> [Tool] { all.filter { $0.group == group } }

    private static func t(_ n: Int, _ id: ToolID, _ name: String, _ summary: String, _ icon: String, _ group: ToolGroup,
                          _ input: InputSpec = .pdf, _ screen: ToolScreen = .form, _ action: String, _ working: String,
                          _ keywords: [String], _ options: [OptionSpec] = [], mark: MarkMode? = nil, previews: Bool = false,
                          caution: String? = nil) -> Tool {
        Tool(id: id, number: n, name: name, summary: summary, icon: icon, group: group, input: input, screen: screen, markMode: mark,
             options: options, action: action, working: working, keywords: keywords, previews: previews, caution: caution)
    }

    // MARK: Shared options
    static let pages = OptionSpec("pages", "Pages", .pages, .string(""), help: "Leave empty for all pages. Example: 1-3, 8")
    static let quality = OptionSpec("quality", "Image quality", .segments([Choice("good", "Good"), Choice("better", "Better"), Choice("best", "Best")]), .string("better"))
    static let zip = OptionSpec("zip", "Put everything in one ZIP", .toggle, .bool(false))
    static let paper: [Choice] = [Choice("a4", "A4"), Choice("letter", "Letter"), Choice("legal", "Legal"), Choice("a3", "A3"), Choice("a5", "A5"), Choice("tabloid", "Tabloid")]
    static let position = OptionSpec("position", "Position", .menu([
        Choice("bottomCenter", "Bottom center"), Choice("bottomLeft", "Bottom left"), Choice("bottomRight", "Bottom right"),
        Choice("topCenter", "Top center"), Choice("topLeft", "Top left"), Choice("topRight", "Top right")]), .string("bottomCenter"))
    static let ocrLanguage = OptionSpec("language", "Language", .menu([Choice("auto", "Detect for me"), Choice("en-US", "English"), Choice("fr-FR", "French"),
        Choice("de-DE", "German"), Choice("es-ES", "Spanish"), Choice("it-IT", "Italian"), Choice("pt-BR", "Portuguese"), Choice("zh-Hans", "Chinese, Simplified"),
        Choice("zh-Hant", "Chinese, Traditional"), Choice("ja-JP", "Japanese"), Choice("ko-KR", "Korean"), Choice("ru-RU", "Russian"), Choice("uk-UA", "Ukrainian"), Choice("ar-SA", "Arabic"),
        Choice("cs-CZ", "Czech"), Choice("da-DK", "Danish"), Choice("nl-NL", "Dutch"), Choice("id-ID", "Indonesian"), Choice("ms-MY", "Malay"), Choice("nb-NO", "Norwegian"), Choice("pl-PL", "Polish"),
        Choice("ro-RO", "Romanian"), Choice("sv-SE", "Swedish"), Choice("th-TH", "Thai"), Choice("tr-TR", "Turkish"), Choice("vi-VT", "Vietnamese")]), .string("auto"))
    static let imagePage: [OptionSpec] = [
        OptionSpec("size", "Page size", .segments([Choice("fit", "Fit image"), Choice("a4", "A4"), Choice("letter", "Letter")]), .string("fit")),
        OptionSpec("margin", "Margin", .segments([Choice("none", "None"), Choice("small", "Small"), Choice("big", "Big")]), .string("none")),
        OptionSpec("combine", "Combine into one PDF", .toggle, .bool(true)),
    ]
    static let docPage: [OptionSpec] = [
        OptionSpec("paper", "Page size", .segments([Choice("a4", "A4"), Choice("letter", "Letter"), Choice("legal", "Legal")]), .string("a4")),
        OptionSpec("orientation", "Direction", .segments([Choice("portrait", "Portrait"), Choice("landscape", "Landscape")]), .string("portrait")),
    ]
    static func dpi(_ value: String = "150") -> OptionSpec {
        OptionSpec("dpi", "Sharpness", .segments([Choice("96", "Screen"), Choice("150", "Print"), Choice("300", "Fine")]), .string(value))
    }

    // MARK: 1-16 Organize
    static let organize: [Tool] = [
        t(1, "merge", "Merge PDFs", "Join files into one, in any order", "square.stack", .organize, InputSpec([.pdf], min: 2, max: 50), .fileList, "Merge files", "Merging", ["join", "combine", "append", "together", "put together"],
          [OptionSpec("bookmarks", "Add a bookmark for each file", .toggle, .bool(true))]),
        t(2, "interleave", "Mix two scans", "Weave fronts and backs into one file", "arrow.triangle.merge", .organize, InputSpec([.pdf], min: 2, max: 2), .fileList, "Mix pages", "Mixing", ["alternate", "interleave", "front and back", "duplex", "double sided"],
          [OptionSpec("reverseSecond", "Second file is back to front", .toggle, .bool(true), help: "Turn this on if you flipped the stack to scan the backs.")]),
        t(3, "split-ranges", "Split by pages", "Cut a file into parts you choose", "scissors", .organize, .pdf, .parts, "Split", "Splitting", ["cut", "divide", "separate", "break", "range"]),
        t(4, "split-every", "Split every few pages", "A new file every 2, 5 or 10 pages", "square.split.2x1", .organize, .pdf, .form, "Split", "Splitting", ["chunks", "batches", "every n"],
          [OptionSpec("count", "Pages in each file", .number(1...500, unit: "pages"), .number(2))]),
        t(5, "split-size", "Split by size", "Keep each file under a size limit", "scalemass", .organize, .pdf, .form, "Split", "Splitting", ["email limit", "attachment", "too big", "mb"],
          [OptionSpec("megabytes", "Largest file size", .number(0.2...500, unit: "MB"), .number(10))]),
        t(6, "split-bookmarks", "Split by chapters", "One file for each bookmark", "bookmark", .organize, .pdf, .form, "Split", "Splitting", ["bookmarks", "sections", "outline"],
          [OptionSpec("level", "Split at", .segments([Choice("1", "Chapters"), Choice("2", "Sections")]), .string("1"))]),
        t(7, "split-single", "Every page on its own", "One PDF per page, in a ZIP", "doc.on.doc", .organize, .pdf, .form, "Split into pages", "Splitting", ["burst", "individual", "single pages", "zip"],
          [OptionSpec("zip", "Put everything in one ZIP", .toggle, .bool(true))]),
        t(8, "extract", "Extract pages", "Save only the pages you pick", "doc.badge.arrow.up", .organize, .pdf, .pageGrid, "Extract", "Extracting", ["take out", "pull", "save pages", "select"]),
        t(9, "delete-pages", "Delete pages", "Remove the pages you pick", "trash", .organize, .pdf, .pageGrid, "Delete", "Removing pages", ["remove", "erase", "drop"]),
        t(10, "reorder", "Reorder pages", "Drag pages into a new order", "arrow.up.arrow.down", .organize, .pdf, .pageGrid, "Save new order", "Saving", ["move", "rearrange", "sort", "drag", "organize"]),
        t(11, "duplicate-pages", "Duplicate pages", "Make copies of the pages you pick", "plus.square.on.square", .organize, .pdf, .pageGrid, "Duplicate", "Copying pages", ["copy", "repeat", "clone"],
          [OptionSpec("copies", "Copies", .number(1...50, unit: "copies"), .number(1))]),
        t(12, "reverse", "Reverse order", "Last page first", "arrow.up.arrow.down.square", .organize, .pdfs, .form, "Reverse", "Reversing", ["backwards", "flip order", "last to first"]),
        t(13, "rotate", "Rotate pages", "Turn pages the right way up", "rotate.right", .organize, .pdf, .pageGrid, "Save rotation", "Rotating", ["turn", "sideways", "upside down", "90"]),
        t(14, "insert-pages", "Insert blank pages", "Blank, lined or grid paper", "doc.badge.plus", .organize, .pdf, .form, "Insert pages", "Inserting", ["add page", "empty", "lined", "notes", "grid", "dotted"],
          [OptionSpec("style", "Paper", .cards([Choice("blank", "Blank"), Choice("lined", "Lined"), Choice("grid", "Grid"), Choice("dots", "Dots")]), .string("blank")),
           OptionSpec("count", "How many", .number(1...100, unit: "pages"), .number(1)),
           OptionSpec("where", "Where", .menu([Choice("end", "At the end"), Choice("start", "At the start"), Choice("after", "After a page"), Choice("every", "After every page")]), .string("end")),
           OptionSpec("page", "After page", .number(1...10000, unit: ""), .number(1), when: ("where", ["after"]))], previews: true),
        t(15, "remove-blank", "Remove blank pages", "Find and drop empty pages", "rectangle.dashed", .organize, .pdfs, .form, "Remove blank pages", "Checking pages", ["empty", "white pages", "clean"],
          [OptionSpec("sensitivity", "How strict", .segments([Choice("strict", "Only empty"), Choice("normal", "Normal"), Choice("loose", "Nearly empty")]), .string("normal"))]),
        t(16, "compare", "Compare two PDFs", "See what changed, side by side", "rectangle.split.2x1", .organize, InputSpec([.pdf], min: 2, max: 2), .compare, "Save report", "Comparing", ["difference", "diff", "changes", "versions"]),
    ]

    // MARK: 17-30 Layout, print and color
    static let layout: [Tool] = [
        t(17, "crop", "Crop pages", "Cut the edges, seen on every page at once", "crop", .layout, .pdf, .onPage, "Crop", "Cropping", ["cut edges", "trim"],
          [pages], mark: .crop),
        t(18, "trim-margins", "Trim white margins", "Finds the content and cuts the rest", "arrow.down.right.and.arrow.up.left", .layout, .pdfs, .form, "Trim margins", "Finding content", ["auto crop", "white space", "borders"],
          [OptionSpec("padding", "Space to keep", .slider(0...72, step: 2, unit: "pt"), .number(12)), OptionSpec("uniform", "Same size for all pages", .toggle, .bool(true))], previews: true),
        t(19, "resize", "Change page size", "A4, Letter, Legal or your own", "arrow.up.left.and.arrow.down.right", .layout, .pdfs, .form, "Resize pages", "Resizing", ["a4", "letter", "legal", "paper size", "standardize"],
          [OptionSpec("paper", "Page size", .menu(paper + [Choice("custom", "Custom")]), .string("a4")),
           OptionSpec("width", "Width", .number(1...200, unit: "cm"), .number(21), when: ("paper", ["custom"])), OptionSpec("height", "Height", .number(1...200, unit: "cm"), .number(29.7), when: ("paper", ["custom"])),
           OptionSpec("fit", "Content", .segments([Choice("fit", "Fit"), Choice("fill", "Fill"), Choice("keep", "Keep size")]), .string("fit"))], previews: true),
        t(20, "margins", "Add margins", "White space or print bleed", "square.dashed.inset.filled", .layout, .pdfs, .form, "Add margins", "Adding margins", ["bleed", "border", "padding", "binding"],
          [OptionSpec("mode", "Type", .segments([Choice("margin", "Margin"), Choice("bleed", "Print bleed")]), .string("margin")),
           OptionSpec("amount", "Size", .slider(0...144, step: 1, unit: "pt"), .number(36)), OptionSpec("marks", "Add crop marks", .toggle, .bool(true), when: ("mode", ["bleed"]))], previews: true),
        t(21, "n-up", "Several pages per sheet", "2, 4, 6 or 9 pages on one sheet", "square.grid.2x2", .layout, .pdfs, .form, "Arrange pages", "Arranging", ["n-up", "2-up", "4-up", "handout", "save paper"],
          [OptionSpec("count", "Pages per sheet", .segments([Choice("2", "2"), Choice("4", "4"), Choice("6", "6"), Choice("9", "9")]), .string("2")),
           OptionSpec("paper", "Sheet size", .menu(paper), .string("a4")), OptionSpec("borders", "Thin borders", .toggle, .bool(false))], previews: true),
        t(22, "booklet", "Make a booklet", "Print, fold and staple", "book.closed", .layout, .pdf, .form, "Make booklet", "Arranging", ["imposition", "saddle stitch", "fold", "zine"],
          [OptionSpec("paper", "Sheet size", .menu(paper), .string("a4")), OptionSpec("rtl", "Reads right to left", .toggle, .bool(false))], previews: true),
        t(23, "poster", "Make a poster", "Spread one page over many sheets", "rectangle.split.3x3", .layout, .pdf, .form, "Make poster", "Cutting tiles", ["tile", "enlarge", "wall", "posterize"],
          [OptionSpec("page", "Page", .number(1...10000, unit: ""), .number(1)), OptionSpec("columns", "Sheets across", .number(1...10, unit: ""), .number(2)), OptionSpec("rows", "Sheets down", .number(1...10, unit: ""), .number(2)),
           OptionSpec("paper", "Sheet size", .menu(paper), .string("a4")), OptionSpec("overlap", "Overlap for glue", .slider(0...72, step: 4, unit: "pt"), .number(20))], previews: true),
        t(24, "scale", "Scale content", "Shrink or enlarge what's on the page", "plus.magnifyingglass", .layout, .pdfs, .form, "Scale content", "Scaling", ["zoom", "shrink content", "enlarge", "percent"],
          [OptionSpec("percent", "Size", .slider(25...200, step: 5, unit: "%"), .number(90)), pages], previews: true),
        t(25, "grayscale", "Remove color", "Turn every color to gray", "circle.lefthalf.filled", .layout, .pdfs, .form, "Convert to gray", "Converting", ["grayscale", "black and white", "grey", "save ink", "monochrome"], [quality], previews: true,
          caution: "Pages become pictures, with the text kept searchable."),
        t(26, "dark-mode", "Dark pages", "Light text on a dark page", "moon", .layout, .pdfs, .form, "Make dark", "Converting", ["invert", "night", "dark mode", "negative"],
          [OptionSpec("style", "Look", .cards([Choice("dark", "Dark", "Keeps photo colors natural"), Choice("sepia", "Sepia", "Warm paper"), Choice("invert", "Invert", "Every color flipped")]), .string("dark")), quality], previews: true,
          caution: "Pages become pictures, with the text kept searchable."),
        t(27, "adjust-colors", "Adjust colors", "Brightness, contrast and color", "slider.horizontal.3", .layout, .pdfs, .form, "Apply", "Adjusting", ["brightness", "contrast", "saturation", "lighten", "darken", "faded"],
          [OptionSpec("brightness", "Brightness", .slider(-100...100, step: 5, unit: ""), .number(0)), OptionSpec("contrast", "Contrast", .slider(-100...100, step: 5, unit: ""), .number(0)), OptionSpec("saturation", "Color", .slider(-100...100, step: 5, unit: ""), .number(0)), quality], previews: true,
          caution: "Pages become pictures, with the text kept searchable."),
        t(28, "page-numbers", "Page numbers", "Number every page", "number", .layout, .pdfs, .form, "Add numbers", "Numbering", ["numbering", "pagination", "footer"],
          [OptionSpec("format", "Style", .menu([Choice("n", "1"), Choice("page", "Page 1"), Choice("of", "1 of 10"), Choice("pageOf", "Page 1 of 10"), Choice("roman", "i, ii, iii")]), .string("n")), position,
           OptionSpec("start", "Start at", .number(0...100000, unit: ""), .number(1)), OptionSpec("skipFirst", "Skip the first page", .toggle, .bool(false)), OptionSpec("size", "Text size", .slider(6...36, step: 1, unit: "pt"), .number(11)), OptionSpec("color", "Color", .color, .string("#1B1A1C"))], previews: true),
        t(29, "bates", "Bates numbering", "Legal numbering across many files", "number.square", .layout, .pdfs, .form, "Add numbers", "Numbering", ["legal", "discovery", "case number", "exhibit"],
          [OptionSpec("prefix", "Before the number", .text(placeholder: "ABC", multiline: false), .string("")), OptionSpec("start", "Start at", .number(0...99_999_999, unit: ""), .number(1)), OptionSpec("digits", "Digits", .number(3...10, unit: ""), .number(6)),
           OptionSpec("suffix", "After the number", .text(placeholder: "", multiline: false), .string("")), OptionSpec("position", "Position", position.kind, .string("bottomRight"))], previews: true),
        t(30, "header-footer", "Headers and footers", "Text at the top or bottom", "text.aligncenter", .layout, .pdfs, .form, "Add text", "Adding text", ["title", "date", "top", "bottom"],
          [OptionSpec("headerLeft", "Top left", .text(placeholder: "", multiline: false), .string("")), OptionSpec("header", "Top center", .text(placeholder: "", multiline: false), .string("")), OptionSpec("headerRight", "Top right", .text(placeholder: "", multiline: false), .string("")),
           OptionSpec("footerLeft", "Bottom left", .text(placeholder: "", multiline: false), .string("")), OptionSpec("footer", "Bottom center", .text(placeholder: "", multiline: false), .string("")), OptionSpec("footerRight", "Bottom right", .text(placeholder: "", multiline: false), .string("")),
           OptionSpec("size", "Text size", .slider(6...24, step: 1, unit: "pt"), .number(10), help: "You can use {page}, {pages}, {date} and {file}."), pages], previews: true),
    ]

    // MARK: 31-49 Convert from PDF
    static let export: [Tool] = [
        t(31, "to-epub", "PDF to ebook", "Text that flows, for reading apps", "book", .export, .pdf, .form, "Make ebook", "Building ebook", ["epub", "kindle", "reflow", "books"],
          [OptionSpec("title", "Title", .text(placeholder: "Uses the file name", multiline: false), .string("")), OptionSpec("author", "Author", .text(placeholder: "", multiline: false), .string("")), OptionSpec("images", "Keep pictures", .toggle, .bool(true))], caution: "Works best on books and articles. Tables and columns may come out simpler."),
        t(32, "to-markdown", "PDF to Markdown", "Headings, lists and links kept", "number", .export, .pdfs, .form, "Convert", "Converting", ["md", "notes", "obsidian"], [pages]),
        t(33, "to-text", "PDF to text", "Plain text only", "text.alignleft", .export, .pdfs, .form, "Convert", "Reading text", ["txt", "copy text"], [OptionSpec("layout", "Line breaks", .segments([Choice("flow", "Paragraphs"), Choice("keep", "As on page")]), .string("flow")), pages]),
        t(34, "to-rtf", "PDF to RTF", "Styled text for any editor", "textformat", .export, .pdfs, .form, "Convert", "Converting", ["rich text"], [pages]),
        t(35, "to-html", "PDF to web page", "One HTML file, pictures included", "globe", .export, .pdfs, .form, "Convert", "Converting", ["html", "website"], [OptionSpec("layout", "Look", .cards([Choice("flow", "Easy to read", "Text fits any screen"), Choice("exact", "Same as the page", "Text stays where it was")]), .string("flow")), pages]),
        t(36, "to-xml", "PDF to XML", "Text with positions and fonts", "chevron.left.forwardslash.chevron.right", .export, .pdfs, .form, "Convert", "Converting", ["data", "structured"], [pages]),
        t(37, "to-word", "PDF to Word", "An editable .docx", "doc.richtext", .export, .pdfs, .form, "Convert to Word", "Rebuilding text", ["docx", "edit", "microsoft"], [OptionSpec("images", "Keep pictures", .toggle, .bool(true)), pages], caution: "Text, headings, tables and pictures carry over. Complex layouts may shift."),
        t(38, "to-powerpoint", "PDF to PowerPoint", "One slide per page", "play.rectangle", .export, .pdfs, .form, "Convert to slides", "Building slides", ["pptx", "slides", "presentation", "keynote"], [OptionSpec("mode", "Slides", .cards([Choice("editable", "Editable text", "Text boxes over the page picture"), Choice("exact", "Exact look", "Each page as a picture")]), .string("editable")), pages]),
        t(39, "to-csv", "Tables to CSV", "Pull tables out for spreadsheets", "tablecells", .export, .pdfs, .form, "Find tables", "Finding tables", ["excel", "spreadsheet", "table", "data", "numbers"], [OptionSpec("separate", "One file per table", .toggle, .bool(true)), pages], caution: "Finds tables by how the text lines up. Check the result before you rely on it."),
        t(40, "to-cbz", "PDF to comic", "A CBZ for comic readers", "books.vertical", .export, .pdfs, .form, "Make comic file", "Drawing pages", ["cbz", "manga", "comic"], [dpi()]),
        t(41, "to-png", "PDF to PNG", "Sharp images, one per page", "photo", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "picture", "photo", "screenshot"], [dpi(), pages, OptionSpec("transparent", "Clear background", .toggle, .bool(false)), zip]),
        t(42, "to-jpg", "PDF to JPG", "Small images that open anywhere", "photo", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "picture", "photo", "jpeg"], [dpi(), quality, pages, zip]),
        t(43, "to-webp", "PDF to WebP", "Very small images for the web", "photo", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "web"], [dpi(), quality, pages, zip]),
        t(44, "to-heic", "PDF to HEIC", "Small, sharp images for iPhone", "photo", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "iphone", "apple"], [dpi(), quality, pages, zip]),
        t(45, "to-tiff", "PDF to TIFF", "For print shops and archives", "photo", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "fax", "tif"], [dpi("300"), OptionSpec("multipage", "All pages in one file", .toggle, .bool(true)), pages]),
        t(46, "to-bmp-gif", "PDF to BMP or GIF", "For older apps, or an animated GIF", "photo.stack", .export, .pdf, .form, "Export images", "Drawing pages", ["image", "animated", "bitmap"], [OptionSpec("format", "Format", .segments([Choice("gif", "GIF"), Choice("animated", "Animated GIF"), Choice("bmp", "BMP")]), .string("gif")), OptionSpec("seconds", "Seconds per page", .slider(0.2...5, step: 0.2, unit: "s"), .number(1), when: ("format", ["animated"])), dpi("96"), pages, zip]),
        t(47, "to-archive", "PDF/A, PDF/X, PDF/UA", "Formats for archives, print and access", "archivebox", .export, .pdf, .form, "Convert", "Converting", ["pdfa", "archive", "long term", "accessible", "print shop", "standard"], [OptionSpec("standard", "Standard", .cards([Choice("pdfa", "PDF/A", "For keeping documents for years"), Choice("pdfx", "PDF/X", "For print shops"), Choice("pdfua", "PDF/UA", "Tagged for screen readers")]), .string("pdfa"))], caution: "Written to follow the standard, but not certified. If someone requires proof, check the file with a validator."),
        t(48, "to-long-image", "One long image", "All pages in a single tall picture", "arrow.up.and.down.text.horizontal", .export, .pdf, .form, "Make image", "Stitching", ["stitch", "scroll", "vertical", "screenshot"], [OptionSpec("format", "Format", .segments([Choice("jpg", "JPG"), Choice("png", "PNG")]), .string("jpg")), OptionSpec("gap", "Space between pages", .slider(0...60, step: 5, unit: "px"), .number(0)), pages]),
        t(49, "extract-images", "Extract images", "Save the photos inside a PDF", "photo.on.rectangle.angled", .export, .pdfs, .form, "Extract images", "Finding images", ["pictures", "photos", "pull images"], [OptionSpec("skipSmall", "Skip icons and tiny images", .toggle, .bool(true)), zip]),
    ]

    // MARK: 50-69 Convert to PDF
    private static func img(_ n: Int, _ id: ToolID, _ name: String, _ kind: FileKind, _ words: [String], _ summary: String = "Turn pictures into a PDF") -> Tool {
        t(n, id, name, summary, "photo.badge.plus", .create, InputSpec([kind], min: 1, max: 200), .fileList, "Make PDF", "Adding images", words + ["photo", "image", "picture"], imagePage)
    }
    static let create: [Tool] = [
        img(50, "from-jpg", "JPG to PDF", .jpg, ["jpeg", "camera roll"]),
        img(51, "from-png", "PNG to PDF", .png, ["screenshot"]),
        img(52, "from-heic", "HEIC to PDF", .heic, ["iphone"], "Turn iPhone photos into a PDF"),
        img(53, "from-webp", "WebP to PDF", .webp, ["web"]),
        img(54, "from-tiff", "TIFF to PDF", .tiff, ["fax", "tif"], "Every page of a TIFF, in one PDF"),
        img(55, "from-bmp", "BMP to PDF", .bmp, ["bitmap"]),
        img(56, "from-gif", "GIF to PDF", .gif, ["animated"], "Each frame becomes a page"),
        t(57, "from-svg", "SVG to PDF", "Drawings that stay sharp", "scribble.variable", .create, InputSpec([.svg], min: 1, max: 50), .fileList, "Make PDF", "Drawing", ["vector", "logo", "icon"], [OptionSpec("combine", "Combine into one PDF", .toggle, .bool(true))]),
        t(58, "from-epub", "Ebook to PDF", "EPUB books as pages", "book", .create, InputSpec([.epub]), .form, "Make PDF", "Laying out pages", ["epub", "book", "kindle"], docPage + [OptionSpec("size", "Text size", .slider(8...24, step: 1, unit: "pt"), .number(12))], caution: "Books with copy protection can't be opened."),
        t(59, "from-comic", "Comic to PDF", "CBZ and CBR files", "books.vertical", .create, InputSpec([.comic], min: 1, max: 20), .form, "Make PDF", "Adding pages", ["cbz", "cbr", "manga"]),
        t(60, "from-markdown", "Markdown to PDF", "Notes with clean styling", "number", .create, InputSpec([.markdown], min: 1, max: 20), .form, "Make PDF", "Laying out pages", ["md", "readme", "notes"], docPage),
        t(61, "from-html", "Web page to PDF", "A saved page or a link", "globe", .create, InputSpec([.html], min: 0, max: 10), .form, "Make PDF", "Loading page", ["html", "website", "url", "link", "article"], [OptionSpec("url", "Web address", .text(placeholder: "example.com", multiline: false), .string(""), help: "Links need the internet. Saved HTML files work offline.")] + docPage),
        t(62, "from-text", "Text to PDF", "Plain text on clean pages", "text.alignleft", .create, InputSpec([.text], min: 1, max: 20), .form, "Make PDF", "Laying out pages", ["txt", "notes"], docPage + [OptionSpec("font", "Font", .segments([Choice("sans", "Sans"), Choice("serif", "Serif"), Choice("mono", "Mono")]), .string("sans"))]),
        t(63, "from-rtf", "RTF to PDF", "Keeps styles and fonts", "textformat", .create, InputSpec([.rtf], min: 1, max: 20), .form, "Make PDF", "Laying out pages", ["rich text"], docPage),
        t(64, "from-word", "Word to PDF", ".docx and .doc", "doc.richtext", .create, InputSpec([.word], min: 1, max: 20), .form, "Make PDF", "Laying out pages", ["docx", "doc", "microsoft"], docPage, caution: "Fonts that aren't on iPhone are swapped, so line breaks can move a little."),
        t(65, "from-excel", "Excel to PDF", ".xlsx and .xls", "tablecells", .create, InputSpec([.excel, .csv], min: 1, max: 20), .form, "Make PDF", "Laying out sheets", ["xlsx", "xls", "spreadsheet", "csv"], [docPage[0], OptionSpec("orientation", "Direction", docPage[1].kind, .string("landscape"))]),
        t(66, "from-powerpoint", "PowerPoint to PDF", ".pptx and .ppt, one slide per page", "play.rectangle", .create, InputSpec([.powerpoint], min: 1, max: 20), .form, "Make PDF", "Drawing slides", ["pptx", "ppt", "slides", "presentation"], caution: "Animations and unusual fonts are simplified."),
        t(67, "from-office", "OpenDocument and iWork to PDF", ".odt, .ods, .odp, .pages, .numbers, .key", "doc.text", .create, InputSpec([.openDocument, .iWork], min: 1, max: 20), .form, "Make PDF", "Laying out pages", ["libreoffice", "pages", "numbers", "keynote", "odt"], docPage, caution: "Some Pages, Numbers and Keynote files hold only a preview of the first page."),
        t(68, "from-email", "Email to PDF", ".eml and .msg messages", "envelope", .create, InputSpec([.email], min: 1, max: 50), .form, "Make PDF", "Laying out pages", ["eml", "msg", "outlook", "mail"], docPage + [OptionSpec("attachments", "Keep attachments inside the PDF", .toggle, .bool(true))]),
        t(69, "from-camera", "Scan to PDF", "Point the camera at a page", "camera.viewfinder", .create, .none, .camera, "Save scan", "Saving scan", ["camera", "scan", "paper", "receipt", "photo"], [OptionSpec("searchable", "Make text searchable", .toggle, .bool(true)), OptionSpec("look", "Look", .segments([Choice("color", "Color"), Choice("gray", "Gray"), Choice("mono", "Black and white")]), .string("color"))]),
    ]

    // MARK: 70-77 Scan and OCR
    static let scan: [Tool] = [
        t(70, "ocr", "Make searchable", "Search and copy text in a scan", "text.viewfinder", .scan, .pdfs, .form, "Make searchable", "Reading pages", ["ocr", "recognize", "select text", "scan"], [ocrLanguage, OptionSpec("skipText", "Skip pages that already have text", .toggle, .bool(true))]),
        t(71, "ocr-text", "Copy text from a scan", "Get the words out of any page or photo", "doc.text.viewfinder", .scan, InputSpec([.pdf] + FileKind.images, min: 1, max: 50), .form, "Read text", "Reading pages", ["ocr", "extract text", "photo to text"], [ocrLanguage, pages]),
        t(72, "auto-rotate", "Fix sideways pages", "Turns pages upright by reading them", "arrow.clockwise", .scan, .pdfs, .form, "Fix pages", "Checking pages", ["upside down", "orientation", "sideways"]),
        t(73, "deskew", "Straighten pages", "Fix tilted scans", "level", .scan, .pdfs, .form, "Straighten", "Straightening", ["tilt", "crooked", "skew"], [quality]),
        t(74, "clean-scan", "Clean up a scan", "Remove shadows, tint and specks", "sparkles", .scan, .pdfs, .form, "Clean up", "Cleaning pages", ["shadow", "background", "speckles", "whiten", "yellow"], [OptionSpec("look", "Result", .segments([Choice("color", "Color"), Choice("gray", "Gray"), Choice("mono", "Black and white")]), .string("color")), OptionSpec("strength", "Strength", .slider(10...100, step: 10, unit: "%"), .number(60)), quality], previews: true),
        t(75, "split-spreads", "Split book spreads", "Two facing pages become two pages", "book.pages", .scan, .pdfs, .form, "Split pages", "Splitting", ["two page", "book scan", "half", "facing"], [OptionSpec("detect", "Find the middle for me", .toggle, .bool(true)), OptionSpec("rtl", "Right page comes first", .toggle, .bool(false)), OptionSpec("coverSingle", "First page is a single cover", .toggle, .bool(false))]),
        t(76, "auto-rename", "Name files for me", "Uses the title or date inside", "character.cursor.ibeam", .scan, .pdfs, .form, "Suggest names", "Reading titles", ["rename", "title", "file name", "sort"], [OptionSpec("pattern", "Name", .cards([Choice("title", "Title"), Choice("dateTitle", "Date, then title"), Choice("date", "Date")]), .string("dateTitle"))]),
        t(77, "split-blank", "Split at blank sheets", "One scan stack becomes many files", "square.split.1x2", .scan, .pdf, .form, "Split", "Looking for blanks", ["separator", "batch scan", "divider"], [OptionSpec("keepBlank", "Keep the blank sheets", .toggle, .bool(false))]),
    ]

    // MARK: 78-89 Edit, annotate, forms and signing
    static let edit: [Tool] = [
        t(78, "edit-content", "Edit text and images", "Change words and pictures already there", "pencil.line", .edit, .pdf, .onPage, "Save changes", "Saving changes", ["fix typo", "change text", "replace"], mark: .editContent, caution: "Edits one line at a time. If the original font can't show a letter, a close match is used."),
        t(79, "add-content", "Add text and images", "Place anything on the page", "plus.rectangle.on.rectangle", .edit, .pdf, .onPage, "Save", "Saving", ["type", "write", "insert picture", "text box"], mark: .place),
        t(80, "sign", "Sign", "Draw it, type it or scan it", "signature", .edit, .pdf, .onPage, "Save signed copy", "Signing", ["signature", "autograph", "initials", "contract"], mark: .sign),
        t(81, "fill-form", "Fill a form", "Type into the boxes", "square.and.pencil", .edit, .pdf, .fillForm, "Save form", "Saving form", ["form", "fields", "application"]),
        t(82, "detect-fields", "Make a form fillable", "Finds lines and boxes to type in", "rectangle.and.text.magnifyingglass", .edit, .pdf, .form, "Find fields", "Looking for fields", ["create form", "acroform", "flat form"], caution: "Finds most lines and boxes. Check the result, since some may be missed."),
        t(83, "flatten", "Flatten", "Lock forms and notes into the page", "square.3.layers.3d.down.right", .edit, .pdfs, .form, "Flatten", "Flattening", ["lock form", "burn in", "finalize"]),
        t(84, "watermark-text", "Text watermark", "CONFIDENTIAL, or your own words", "drop", .edit, .pdfs, .form, "Add watermark", "Adding watermark", ["confidential", "draft", "copyright"],
          [OptionSpec("text", "Text", .text(placeholder: "CONFIDENTIAL", multiline: false), .string("CONFIDENTIAL")), OptionSpec("style", "Style", .segments([Choice("diagonal", "Diagonal"), Choice("straight", "Straight"), Choice("tiled", "Tiled")]), .string("diagonal")),
           OptionSpec("opacity", "How strong", .slider(5...100, step: 5, unit: "%"), .number(20)), OptionSpec("size", "Text size", .slider(12...144, step: 4, unit: "pt"), .number(60)), OptionSpec("color", "Color", .color, .string("#C2183C")), pages], previews: true),
        t(85, "watermark-image", "Logo watermark", "Your logo on every page", "photo.artframe", .edit, .pdfs, .form, "Add logo", "Adding logo", ["brand", "image", "letterhead"],
          [OptionSpec("image", "Picture", .image, .string("")), OptionSpec("place", "Where", .menu([Choice("center", "Center"), Choice("tiled", "Tiled")] + [Choice("topLeft", "Top left"), Choice("topRight", "Top right"), Choice("bottomLeft", "Bottom left"), Choice("bottomRight", "Bottom right")]), .string("center")), OptionSpec("scale", "Size", .slider(5...100, step: 5, unit: "%"), .number(40)), OptionSpec("opacity", "How strong", .slider(5...100, step: 5, unit: "%"), .number(25)), pages], previews: true),
        t(86, "stamp", "Stamp", "Approved, Paid, Draft or your own", "checkmark.seal", .edit, .pdf, .onPage, "Save", "Stamping", ["approved", "paid", "confidential", "draft", "date"], mark: .stamp),
        t(87, "annotate", "Highlight and draw", "Marks, notes and shapes", "highlighter", .edit, .pdf, .onPage, "Save", "Saving notes", ["highlight", "underline", "strikethrough", "comment", "draw", "note", "arrow"], mark: .annotate),
        t(88, "remove-annotations", "Remove notes", "Clear every highlight and comment", "eraser", .edit, .pdfs, .form, "Remove notes", "Cleaning", ["clear", "comments", "erase highlights"], [OptionSpec("keepLinks", "Keep links", .toggle, .bool(true)), OptionSpec("keepForms", "Keep form fields", .toggle, .bool(true))]),
        t(89, "bookmarks", "Edit chapters", "Build a table of contents", "list.bullet.indent", .edit, .pdf, .bookmarks, "Save chapters", "Saving", ["bookmarks", "outline", "toc", "contents", "navigation"]),
    ]

    // MARK: 90-97 Security
    static let protect: [Tool] = [
        t(90, "redact", "Redact", "Black out text for good", "rectangle.fill", .protect, .pdf, .onPage, "Redact", "Removing content", ["hide", "black out", "censor", "remove text"], mark: .redact, caution: "Redacted areas are removed for good in the saved copy. Your original stays as it is."),
        t(91, "auto-redact", "Find and redact", "Emails, phone numbers, IDs and words", "text.magnifyingglass", .protect, .pdfs, .form, "Find and redact", "Searching pages", ["pii", "privacy", "emails", "phone", "ssn", "gdpr"],
          [OptionSpec("emails", "Email addresses", .toggle, .bool(true)), OptionSpec("phones", "Phone numbers", .toggle, .bool(true)), OptionSpec("cards", "Card and account numbers", .toggle, .bool(true)), OptionSpec("ids", "ID numbers", .toggle, .bool(true)), OptionSpec("dates", "Dates", .toggle, .bool(false)), OptionSpec("words", "Other words", .words(placeholder: "Add a word"), .strings([]))], caution: "Check every page before you share it. Automatic search can miss things."),
        t(92, "encrypt", "Add a password", "Lock a file with strong encryption", "lock", .protect, .pdfs, .form, "Lock file", "Locking", ["password", "protect", "encrypt", "secure"], [OptionSpec("password", "Password", .password(confirm: true), .string(""), help: "We can't recover this password. Keep it somewhere safe.")]),
        t(93, "unlock", "Remove a password", "Save an unlocked copy", "lock.open", .protect, .pdfs, .form, "Remove password", "Unlocking", ["unlock", "decrypt", "open"], [OptionSpec("password", "Current password", .password(confirm: false), .string(""))], caution: "You need to know the password. Only unlock files you have the right to."),
        t(94, "permissions", "Set permissions", "Limit printing, copying and editing", "hand.raised", .protect, .pdfs, .form, "Save permissions", "Locking", ["restrict", "printing", "copying", "prevent"],
          [OptionSpec("password", "Owner password", .password(confirm: true), .string(""), help: "Needed to change these settings later."), OptionSpec("print", "Allow printing", .toggle, .bool(true)), OptionSpec("copy", "Allow copying text", .toggle, .bool(false)), OptionSpec("modify", "Allow editing", .toggle, .bool(false)), OptionSpec("annotate", "Allow notes", .toggle, .bool(false)), OptionSpec("fillForms", "Allow filling forms", .toggle, .bool(true))], caution: "Most apps respect these limits, but not all. For real secrecy, add a password too."),
        t(95, "scrub", "Remove hidden data", "Author, dates, edit history and more", "eye.slash", .protect, .pdfs, .form, "Remove hidden data", "Cleaning", ["metadata", "privacy", "author", "gps", "xmp"]),
        t(96, "metadata", "Edit file info", "Title, author, subject, keywords", "info.circle", .protect, .pdf, .form, "Save info", "Saving", ["title", "author", "properties", "metadata"], [OptionSpec("title", "Title", .text(placeholder: "", multiline: false), .string("")), OptionSpec("author", "Author", .text(placeholder: "", multiline: false), .string("")), OptionSpec("subject", "Subject", .text(placeholder: "", multiline: false), .string("")), OptionSpec("keywords", "Keywords", .text(placeholder: "", multiline: false), .string(""))]),
        t(97, "certificate", "Certificate signature", "Sign with a .p12 file, or check one", "checkmark.seal.fill", .protect, .pdf, .form, "Continue", "Checking signature", ["digital signature", "p12", "pfx", "verify", "validate"],
          [OptionSpec("mode", "What to do", .segments([Choice("sign", "Sign"), Choice("verify", "Check signatures")]), .string("sign")), OptionSpec("certificate", "Certificate file", .file([.certificate]), .string(""), when: ("mode", ["sign"])), OptionSpec("password", "Certificate password", .password(confirm: false), .string(""), when: ("mode", ["sign"])), OptionSpec("reason", "Reason", .text(placeholder: "I approve this document", multiline: false), .string(""), when: ("mode", ["sign"]))]),
    ]

    // MARK: 98-100 Compression, repair and internals
    static let optimize: [Tool] = [
        t(98, "compress", "Compress", "Make the file smaller", "arrow.down.right.and.arrow.up.left.circle", .optimize, .pdfs, .form, "Compress", "Compressing", ["shrink", "smaller", "reduce", "size", "email", "too big"],
          [OptionSpec("level", "How small", .cards([Choice("light", "Light", "Best quality"), Choice("balanced", "Balanced", "Good for most files"), Choice("strong", "Strong", "Smallest, softer photos"), Choice("target", "Exact size", "Keep it under a limit")]), .string("balanced")), OptionSpec("kilobytes", "Keep it under", .number(20...500_000, unit: "KB"), .number(2000), when: ("level", ["target"]))]),
        t(99, "repair", "Repair", "Fix a damaged file, and speed it up online", "bandage", .optimize, .pdfs, .form, "Repair", "Repairing", ["fix", "corrupt", "damaged", "won't open", "linearize", "fast web view"], [OptionSpec("linearize", "Load faster on the web", .toggle, .bool(true))]),
        t(100, "inspect", "Attachments and details", "Files inside, fonts, sizes, permissions", "doc.text.magnifyingglass", .optimize, .pdf, .inspector, "Save", "Reading file", ["portfolio", "attachments", "properties", "fonts", "version", "embedded"], [OptionSpec("portfolio", "Show the files inside first", .toggle, .bool(false), help: "Apps that support it open this PDF as a list of its files.")]),
    ]
}
