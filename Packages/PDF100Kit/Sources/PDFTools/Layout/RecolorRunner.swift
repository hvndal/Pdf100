import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import QPDFKit
import ToolModel

/// Black and white, dark pages and color changes.
struct RecolorRunner: ToolRunner {
    static let tools: [ToolID] = ["grayscale", "dark-mode", "adjust-colors"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let recipe: ColorRecipe
        switch job.tool {
        case "grayscale": recipe = .gray
        case "dark-mode": recipe = job.options.string("style") == "sepia" ? .sepia : job.options.string("style") == "invert" ? .invert : .dark
        default:
            let b = job.options.double("brightness"), c = job.options.double("contrast"), s = job.options.double("saturation")
            guard b != 0 || c != 0 || s != 0 else { throw ToolError("Nothing would change", "Move at least one slider.") }
            recipe = .adjust(brightness: b, contrast: c, saturation: s)
        }
        let quality = job.options.string("quality"), dpi: CGFloat = quality == "good" ? 110 : quality == "best" ? 220 : 150
        let ending = job.tool == "grayscale" ? "gray" : job.tool == "dark-mode" ? "dark" : "adjusted"
        var urls: [URL] = [], total = 0, pictures = 0, hasText = false, facts = AssemblyFacts()
        try job.eachFile { file, progress in
            let source = try AssemblySource(file), doc = source.doc, count = source.pageCount
            facts.signed = facts.signed || source.isSigned
            facts.unlocked = facts.unlocked || doc.isEncrypted
            var todo = Array(0..<count)
            if job.tool == "grayscale" {
                let converter = GrayConverter(doc) { Self.grayJPEG($0) }
                todo = []
                for i in 0..<count {
                    try Task.checkCancellation()
                    if !autoreleasepool(invoking: { converter.convert(page: i) }) { todo.append(i) }
                    progress(Double(i + 1) / Double(count) * 0.3, "Page \(i + 1) of \(count)")
                }
                try doc.check()
            }
            if !todo.isEmpty {
                if doc.root["/AcroForm"]?["/Fields"]?.array?.isEmpty == false { facts.flattenedForm = true }
                facts.missingLetters += try PageFlattener.flatten(doc)
                let view = try PDFSource.document(doc.write()), stripper = PageStripper(doc, keep: .text), finder = PhotoFinder(doc: doc)
                let start = job.tool == "grayscale" ? 0.3 : 0
                for (n, i) in todo.enumerated() {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let page = view.pageIfAny(at: i) else { throw ToolError.damaged }
                        if !hasText { hasText = page.string?.contains { !$0.isWhitespace } ?? false }
                        let isDark: Bool = if case .dark = recipe { true } else { false }
                        let made = try Self.picture(page, recipe, dpi: dpi, quality: ImageCodec.factor(quality), photos: isDark ? finder.boxes(onPage: i) : [], doc.geometry(ofPage: i))
                        PagePicture.install(made.jpeg, width: made.width, height: made.height, isGray: made.isGray, on: i, of: doc, stripper)
                        try doc.check()
                    }
                    progress(start + (1 - start) * Double(n + 1) / Double(todo.count), "Page \(i + 1) of \(count)")
                }
            }
            total += count; pictures += todo.count
            urls.append(try job.save(doc.write(), "\(file.name) \(ending)"))
        }
        var tips: [String] = []
        if pictures > 0 {
            let what = pictures < total ? "\(PageWords.pages(pictures)) had colors that only convert well as a picture." : total == 1 ? "The page is a picture now." : "The pages are pictures now."
            tips = [hasText ? "\(what) The text can still be searched and copied." : what]
        }
        let what = job.tool == "grayscale" ? "gray" : job.tool == "dark-mode" ? (job.options.string("style") == "sepia" ? "sepia" : "dark") : "adjusted"
        return ToolResult(files: urls, message: "\(PageWords.pages(total)) \(total == 1 ? "is" : "are") \(what) now.", notes: facts.notes, tips: tips)
    }

    /// Draws a page, recolors it and packs it as JPEG.
    private static func picture(_ page: PDFPage, _ recipe: ColorRecipe, dpi: CGFloat, quality: Double, photos: [[Double]], _ g: PageGeometry) throws -> (jpeg: Data, width: Int, height: Int, isGray: Bool) {
        let drawn = try PageImage.render(page, dpi: dpi), w = drawn.width, h = drawn.height
        guard let c = PageImage.bitmap(width: w, height: h) else { throw noMemory }
        c.draw(drawn, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { throw noMemory }
        let p = data.assumingMemoryBound(to: UInt8.self)
        let kx = Double(w) / max(1, g.displayWidth), ky = Double(h) / max(1, g.displayHeight)
        let keep = photos.compactMap { box -> PictureRegions.Box? in
            let r = g.fromTop(box)
            let b = PictureRegions.Box(left: max(0, Int((r.left * kx).rounded())), top: max(0, Int((r.top * ky).rounded())),
                                       right: min(w, Int(((r.left + r.width) * kx).rounded())), bottom: min(h, Int(((r.top + r.height) * ky).rounded())))
            guard b.right > b.left, b.bottom > b.top else { return nil }
            return ColorRecipe.looksLikePaper(p, rowBytes: c.bytesPerRow, b) ? nil : b
        }
        let image: CGImage
        if case .gray = recipe { image = try gray(c) } else {
            recipe.apply(p, width: w, height: h, rowBytes: c.bytesPerRow, keep: keep)
            guard let i = c.makeImage() else { throw noMemory }
            image = i
        }
        let jpeg = try ImageCodec.encode(image, as: .jpg, quality: quality, dpi: Double(dpi))
        return (jpeg, w, h, PagePicture.channels(ofJPEG: jpeg) == 1)
    }
    /// A gray picture of an RGB bitmap, with the same formula the rest of the file uses.
    private static func gray(_ c: CGContext) throws -> CGImage {
        guard let out = PageImage.bitmap(width: c.width, height: c.height, gray: true), let from = c.data, let to = out.data else { throw noMemory }
        let p = from.assumingMemoryBound(to: UInt8.self), q = to.assumingMemoryBound(to: UInt8.self)
        for y in 0..<c.height {
            let a = p + y * c.bytesPerRow, b = q + y * out.bytesPerRow
            for x in 0..<c.width { b[x] = UInt8(ColorRecipe.luma(Int(a[x * 4]), Int(a[x * 4 + 1]), Int(a[x * 4 + 2]))) }
        }
        guard let image = out.makeImage() else { throw noMemory }
        return image
    }
    private static func grayJPEG(_ d: Data) -> Data? {
        guard PagePicture.channels(ofJPEG: d) == 3, let s = CGImageSourceCreateWithData(d as CFData, nil), let image = CGImageSourceCreateImageAtIndex(s, 0, nil),
              CGFloat(image.width) * CGFloat(image.height) <= PageImage.pixelLimit, let c = PageImage.bitmap(width: image.width, height: image.height) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let result = try? gray(c), let out = try? ImageCodec.encode(result, as: .jpg, quality: 0.88), PagePicture.channels(ofJPEG: out) == 1 else { return nil }
        return out
    }
    private static let noMemory = ToolError("Not enough memory", "Try a lower quality, or fewer pages at a time.")
}
