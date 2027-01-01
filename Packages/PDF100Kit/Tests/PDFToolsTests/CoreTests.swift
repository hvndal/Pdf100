import CoreGraphics
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

/// Shared helpers for tool tests.
enum Fixture {
    static func folder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }
    /// A PDF whose pages say "Page 1", "Page 2" and so on, or the given texts (one string per page, lines split by newlines).
    static func pdf(pages: Int = 3, texts: [String]? = nil, size: CGSize = CGSize(width: 612, height: 792), name: String = "Sample") throws -> InputFile {
        let canvas = try PDFCanvas()
        for t in texts ?? (1...max(1, pages)).map({ "Page \($0)" }) {
            canvas.page(size) { c in
                for (n, l) in t.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    TextLine(String(l), font: TextLine.font(18), color: .hex("#000000")).draw(in: c, at: CGPoint(x: 72, y: size.height - 90 - CGFloat(n) * 26))
                }
            }
        }
        let url = try folder().appendingPathComponent("\(name).pdf")
        try canvas.finish().write(to: url)
        return InputFile(url: url)
    }
    static func image(width: Int = 400, height: Int = 300) -> CGImage {
        let c = PageImage.bitmap(width: width, height: height)!
        c.setFillColor(.hex("#FFFFFF")); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        c.setFillColor(.hex("#2266CC")); c.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        return c.makeImage()!
    }
    @discardableResult
    static func run(_ id: ToolID, _ files: [InputFile], _ options: [String: OptionValue] = [:], payload: ToolPayload = .none) async throws -> ToolResult {
        var values = OptionValues(defaultsFor: Catalog.tool(id)!)
        for (k, v) in options { values[k] = v }
        return try await ToolEngine.run(ToolJob(tool: id, files: files, options: values, payload: payload, directory: folder()))
    }
    static func texts(_ url: URL) throws -> [String] {
        let d = try #require(PDFDocument(url: url))
        return (0..<d.pageCount).map { (d.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// The same with radicals read as ordinary characters. Apple's PDF writer notes one character per shape, and where a font draws
    /// "日" and the radical U+2F47 with one shape, that can be the radical. The page looks right either way, so tests of words compare this.
    static func words(_ url: URL) throws -> [String] { try texts(url).map { CJKRadicals.fold($0) } }
    /// Characters by number, for failures that look right in print.
    static func scalars(_ s: String) -> String { s.unicodeScalars.map { String($0.value, radix: 16, uppercase: true) }.joined(separator: " ") }
}

@Suite struct CoreTests {
    @Test func everyToolHasExactlyOneRunner() {
        let claimed = RunnerList.all.flatMap { $0.tools }
        #expect(claimed.count == 100 && Set(claimed) == Set(Catalog.all.map(\.id)), "Missing: \(Set(Catalog.all.map(\.id)).subtracting(claimed)), extra: \(claimed.count)")
    }
    @Test func overlayKeepsTextAndIsUprightOnTurnedPages() throws {
        let file = try Fixture.pdf(pages: 2)
        let doc = try PDFSource.structure(file)
        doc.page(1)["/Rotate"] = doc.newInt(90)
        try Overlay.apply(to: doc, pages: [0, 1]) { c, size, _ in
            c.setFillColor(.hex("#FF0000")); c.fill(CGRect(x: 0, y: size.height - 50, width: 50, height: 50)) // top left as seen
            TextLine("STAMP", font: TextLine.font(20), color: .hex("#000000")).draw(in: c, at: CGPoint(x: 100, y: 100))
        }
        let out = try #require(PDFDocument(data: doc.write()))
        for i in 0..<2 {
            let page = try #require(out.page(at: i))
            #expect(page.string?.contains("Page \(i + 1)") == true && page.string?.contains("STAMP") == true)
            let image = try PageImage.render(page, dpi: 72)
            #expect(abs(CGFloat(image.width) - page.displaySize.width) <= 1)
            let corner = try #require(image.cropping(to: CGRect(x: 10, y: 10, width: 1, height: 1)))
            let c = PageImage.bitmap(width: 1, height: 1)!; c.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = c.data!.assumingMemoryBound(to: UInt8.self)
            #expect(p[0] > 200 && p[1] < 60, "page \(i): \(p[0]),\(p[1]),\(p[2])")
        }
    }
    @Test func sizesAreShort() {
        for (n, text) in [(0, "0 KB"), (1, "1 KB"), (500, "1 KB"), (38_400, "38 KB"), (999_960, "1 MB"), (38_000_000, "38 MB"), (2_000_000_000, "2 GB")] { #expect(Bytes.text(n) == text) }
        #expect(Bytes.text(9_600) == "\(9.6.formatted()) KB")
    }
    @Test func imageFormatsRoundTrip() throws {
        for f in [ImageCodec.Format.jpg, .png, .heic, .webp, .tiff, .bmp, .gif] {
            let url = try Fixture.folder().appendingPathComponent("a.\(f.rawValue)")
            try ImageCodec.encode(Fixture.image(), as: f).write(to: url)
            var seen = 0
            try ImageCodec.frames(url) { i, _, _ in seen += 1; #expect(i.width == 400 && i.height == 300) }
            #expect(seen == 1, "\(f)")
        }
    }
}
