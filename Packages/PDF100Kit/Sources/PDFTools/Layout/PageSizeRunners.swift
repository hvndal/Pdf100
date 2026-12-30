import Foundation
import QPDFKit
import ToolModel

/// Sizes in points, portrait. The same numbers as `Paper`, usable without Core Graphics.
enum SheetSize {
    static func points(_ id: String) -> (width: Double, height: Double) { let s = Paper.size(id); return (Double(s.width), Double(s.height)) }
}

/// Cuts the edges off pages.
struct CropRunner: ToolRunner {
    static let tools: [ToolID] = ["crop"]
    static let hiddenNote = "The cut edges are hidden, not deleted. Some apps can bring them back. To remove something private, use Redact."

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard case let .marks(marks) = job.payload, let mark = marks.last(where: { $0.kind == .crop }) else { throw ToolError("Nothing to crop", "Drag the edges of the frame first.") }
        let file = try job.firstFile(), doc = try PDFSource.structure(file), count = doc.pageCount
        guard count > 0 else { throw ToolError.damaged }
        let pages = try PDFSource.selection(job, count: count)
        let base = doc.geometry(ofPage: min(count - 1, max(0, mark.page)))
        let left = max(0, mark.rect.x), top = max(0, mark.rect.y)
        let right = min(base.displayWidth, mark.rect.x + mark.rect.width), bottom = min(base.displayHeight, mark.rect.y + mark.rect.height)
        guard right - left >= 10, bottom - top >= 10 else { throw ToolError("The crop is too small", "Make the frame bigger.") }
        guard right - left < base.displayWidth - 0.5 || bottom - top < base.displayHeight - 0.5 else { throw ToolError("Nothing to crop", "Drag the edges of the frame first.") }
        var scaled = false
        for (n, i) in pages.enumerated() {
            try Task.checkCancellation()
            let g = doc.geometry(ofPage: i), kx = g.displayWidth / base.displayWidth, ky = g.displayHeight / base.displayHeight
            if abs(kx - 1) > 0.005 || abs(ky - 1) > 0.005 { scaled = true }
            let box = g.pageRect(left: left * kx, top: top * ky, width: (right - left) * kx, height: (bottom - top) * ky)
            Self.setCrop(doc.page(i), box)
            job.report(.page(n + 1, of: pages.count))
        }
        let url = try job.save(doc.write(), "\(file.name) cropped")
        var notes = [Self.hiddenNote]
        if scaled { notes.append("Pages of another size were cut by the same share of their width and height.") }
        return ToolResult(files: [url], message: "Cropped \(PageWords.pages(pages.count)).", notes: notes)
    }
    static func setCrop(_ page: PDFObject, _ box: [Double]) {
        page["/CropBox"] = page.document.newArray(numbers: box)
        for k in ["/TrimBox", "/BleedBox", "/ArtBox"] { page[k] = nil }
    }
}

/// Fits pages to another paper size.
struct ResizeRunner: ToolRunner {
    static let tools: [ToolID] = ["resize", "scale"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var urls: [URL] = [], total = 0, cut = false, signed = false, already: [String] = []
        let fit = job.options.string("fit"), paper = job.options.string("paper"), percent = min(200, max(25, job.options.double("percent", 90)))
        if job.tool == "scale", percent == 100 { throw ToolError("Nothing would change", "Pick a size other than 100%.") }
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), doc = source.doc, count = doc.pageCount
            signed = signed || source.isSigned
            let pages = job.tool == "scale" ? try PDFSource.selection(job, count: count) : Array(0..<count)
            var moves: [Int: PDFMatrix] = [:]
            for (n, i) in pages.enumerated() {
                try Task.checkCancellation()
                let g = doc.geometry(ofPage: i), page = doc.page(i)
                if job.tool == "scale" {
                    let s = percent / 100, cx = g.x + g.width / 2, cy = g.y + g.height / 2
                    moves[i] = PDFMatrix(s, 0, 0, s, cx * (1 - s), cy * (1 - s))
                    doc.wrapContent(ofPage: i, matrix: moves[i] ?? .identity, clip: [g.x, g.y, g.x + g.width, g.y + g.height])
                    cut = cut || s > 1
                } else {
                    let unit = max(0.01, page["/UserUnit"]?.double ?? 1)
                    var size = paper == "custom" ? (width: job.options.double("width", 21) * 72 / 2.54, height: job.options.double("height", 29.7) * 72 / 2.54) : SheetSize.points(paper)
                    guard size.width >= 10, size.height >= 10, size.width <= 14_400, size.height <= 14_400 else { throw ToolError("That size won't work", "Pick a width and height between 1 and 200 cm.") }
                    // Named papers turn with the page. A custom size is taken as typed.
                    if paper != "custom", g.displayWidth > g.displayHeight { size = (size.height, size.width) }
                    if abs(size.width - g.displayWidth * unit) < 0.6, abs(size.height - g.displayHeight * unit) < 0.6, unit == 1 { progress(Double(n + 1) / Double(count), "Page \(n + 1) of \(count)"); continue }
                    let w = g.isSideways ? size.height : size.width, h = g.isSideways ? size.width : size.height
                    let s = fit == "keep" ? unit : fit == "fill" ? max(w / g.width, h / g.height) : min(w / g.width, h / g.height)
                    if g.width * s > w + 0.6 || g.height * s > h + 0.6 { cut = true }
                    let m = PDFMatrix(s, 0, 0, s, w / 2 - (g.x + g.width / 2) * s, h / 2 - (g.y + g.height / 2) * s)
                    moves[i] = m
                    doc.wrapContent(ofPage: i, matrix: m, clip: [g.x, g.y, g.x + g.width, g.y + g.height])
                    doc.setPageBox(page, [0, 0, w, h])
                }
                progress(Double(n + 1) / Double(pages.count), "Page \(n + 1) of \(pages.count)")
            }
            if moves.isEmpty { already.append(file.name); return }
            PageShift.apply(moves, to: doc)
            total += moves.count
            urls.append(try job.save(doc.write(), "\(file.name) \(job.tool == "scale" ? "scaled" : "resized")"))
        }
        guard !urls.isEmpty else { throw ToolError("Nothing to resize", "Every page already has that size.") }
        var notes: [String] = []
        if cut { notes.append("Some content is larger than the page now, so its edges are cut off.") }
        if !already.isEmpty { notes.append("\(already.joined(separator: ", ")) already \(already.count == 1 ? "has" : "have") that size, so there's no new copy.") }
        if signed { notes.append(AssemblySource.signedNote) }
        let message = job.tool == "scale" ? "The content of \(PageWords.pages(total)) is now \(PDFNumber.text(percent))% of its size." : "Resized \(PageWords.pages(total))."
        return ToolResult(files: urls, message: message, notes: notes)
    }
}

/// White space around pages, or bleed and crop marks for a print shop.
struct MarginsRunner: ToolRunner {
    static let tools: [ToolID] = ["margins"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let bleed = job.options.string("mode") == "bleed", amount = min(144, max(0, job.options.double("amount", 36))), marks = job.options.bool("marks")
        guard amount > 0 else { throw ToolError("Nothing to add", "Pick a size above 0.") }
        var urls: [URL] = [], total = 0, signed = false
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), doc = source.doc, count = doc.pageCount
            signed = signed || source.isSigned
            let stripper = PageStripper(doc, keep: .pictures)
            for i in 0..<count {
                try Task.checkCancellation()
                let g = doc.geometry(ofPage: i), page = doc.page(i)
                let trim = [g.x, g.y, g.x + g.width, g.y + g.height]
                func grown(_ d: Double) -> [Double] { [trim[0] - d, trim[1] - d, trim[2] + d, trim[3] + d] }
                if bleed {
                    let mirror = Self.mirror(doc, i, g, stripper)
                    doc.wrapContent(ofPage: i, matrix: .identity, clip: trim)
                    let name = doc.addResource(mirror, category: "/XObject", prefix: "Bleed", toPage: i)
                    doc.appendContent(Data(Self.edges(name, g, amount).utf8), toPage: page, under: true)
                    let slug = marks ? 24.0 : 0
                    if marks { doc.appendContent(Data(Self.cropMarks(trim, amount).utf8), toPage: page) }
                    doc.setPageBox(page, grown(amount + slug))
                    page["/TrimBox"] = doc.newArray(numbers: trim); page["/BleedBox"] = doc.newArray(numbers: grown(amount))
                } else {
                    doc.wrapContent(ofPage: i, matrix: .identity, clip: trim)
                    doc.setPageBox(page, grown(amount))
                }
                try doc.check()
                progress(Double(i + 1) / Double(count), "Page \(i + 1) of \(count)")
            }
            total += count
            urls.append(try job.save(doc.write(), "\(file.name) \(bleed ? "with bleed" : "with margins")"))
        }
        var notes: [String] = []
        if bleed { notes.append("The bleed mirrors what is at the edge of each page. Look at the edges before you print.") }
        if signed { notes.append(AssemblySource.signedNote) }
        return ToolResult(files: urls, message: "Added \(PDFNumber.text(amount)) pt of \(bleed ? "bleed" : "margin") to \(PageWords.pages(total)).", notes: notes)
    }

    /// The page without its text as a reusable drawing. Text would otherwise be found twice in searches.
    private static func mirror(_ doc: QPDFDocument, _ i: Int, _ g: PageGeometry, _ stripper: PageStripper) -> PDFObject {
        let page = doc.page(i), made = stripper.strip(page), x = doc.newStream(made.content)
        x["/Type"] = doc.newName("XObject"); x["/Subtype"] = doc.newName("Form")
        x["/BBox"] = doc.newArray(numbers: [g.x, g.y, g.x + g.width, g.y + g.height]); x["/Resources"] = made.resources
        if let group = page["/Group"] { x["/Group"] = group }
        return x
    }
    /// The drawing flipped over each edge and corner, seen only in the bleed.
    private static func edges(_ name: String, _ g: PageGeometry, _ d: Double) -> String {
        // Each strip reaches half a point under the page. Two edges that only touch leave a pale line.
        let lap = 0.5, l = g.x, b = g.y, r = g.x + g.width, t = g.y + g.height
        var s = ""
        for (x, flipX) in [(l - d, l + lap / 2), (l, nil), (r - lap, r - lap / 2)] as [(Double, Double?)] {
            for (y, flipY) in [(b - d, b + lap / 2), (b, nil), (t - lap, t - lap / 2)] as [(Double, Double?)] where flipX != nil || flipY != nil {
                let w = flipX == nil ? g.width : d + lap, h = flipY == nil ? g.height : d + lap
                let m = PDFMatrix(flipX == nil ? 1 : -1, 0, 0, flipY == nil ? 1 : -1, 2 * (flipX ?? 0), 2 * (flipY ?? 0))
                s += "q \(PDFNumber.list([x, y, w, h])) re W n \(m.operatorText) \(name) Do Q\n"
            }
        }
        return s
    }
    private static func cropMarks(_ t: [Double], _ d: Double) -> String {
        var s = "0.25 w 0 G\n"
        let a = d + 4, z = d + 20
        for (x, dx) in [(t[0], -1.0), (t[2], 1.0)] {
            for (y, dy) in [(t[1], -1.0), (t[3], 1.0)] {
                s += "\(PDFNumber.list([x + dx * a, y])) m \(PDFNumber.list([x + dx * z, y])) l S \(PDFNumber.list([x, y + dy * a])) m \(PDFNumber.list([x, y + dy * z])) l S\n"
            }
        }
        return s
    }
}
