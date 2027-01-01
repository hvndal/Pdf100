import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Opens input files and turns failures into messages people can act on.
public enum PDFSource {
    /// For structural work. Encrypted files need `file.password`.
    public static func structure(_ file: InputFile) throws -> QPDFDocument {
        do { return try QPDFDocument(url: file.url, password: file.password) } catch let e as QPDFError {
            throw e.code == .wrongPassword ? ToolError.locked : ToolError.damaged
        } catch { throw ToolError.unreadable(file.url.lastPathComponent) }
    }
    /// For rendering, text and annotations.
    public static func document(_ file: InputFile) throws -> PDFDocument {
        guard let d = PDFDocument(url: file.url) else { throw ToolError.damaged }
        if d.isLocked, !(file.password.map { d.unlock(withPassword: $0) } ?? false) { throw ToolError.locked }
        guard d.pageCount > 0 else { throw ToolError.damaged }
        return d
    }
    public static func document(_ data: Data) throws -> PDFDocument {
        guard let d = PDFDocument(data: data), d.pageCount > 0 else { throw ToolError.damaged }
        return d
    }
    /// The pages chosen in the shared "pages" option.
    public static func selection(_ job: ToolJob, count: Int, option: String = "pages") throws -> [Int] {
        do {
            let pages = try PageSelection.parse(job.options.string(option), pageCount: count)
            guard !pages.isEmpty else { throw ToolError.noPages }
            return pages
        } catch let p as PageSelection.Problem { throw ToolError("Check the page numbers", p.message) }
    }
}

extension PDFDocument {
    /// Nil past the end. A damaged file can hold more pages than PDFKit counts, and asking PDFKit for one of those may crash.
    func pageIfAny(at index: Int) -> PDFPage? { index >= 0 && index < pageCount ? page(at: index) : nil }
}

extension PDFPage {
    /// Size as people see it, with the page's rotation applied.
    public var displaySize: CGSize {
        let b = bounds(for: .cropBox)
        return rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    }
    /// Draws the page upright, annotations included, to fill `rect` of a bottom-left origin context.
    public func drawUpright(in context: CGContext, rect: CGRect) {
        let size = displaySize
        guard size.width > 0, size.height > 0 else { return }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
        draw(with: .cropBox, to: context)
        context.restoreGState()
    }
}

/// Turns pages into bitmaps without running out of memory.
public enum PageImage {
    /// No bitmap gets more pixels than this, whatever the page size and sharpness.
    public static let pixelLimit: CGFloat = 40_000_000

    public static func render(_ page: PDFPage, dpi: CGFloat, transparent: Bool = false, gray: Bool = false) throws -> CGImage {
        let size = page.displaySize
        var scale = dpi / 72
        let pixels = size.width * size.height * scale * scale
        if pixels > pixelLimit { scale *= (pixelLimit / pixels).squareRoot() }
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let c = bitmap(width: w, height: h, gray: gray, alpha: transparent) else { throw ToolError("Not enough memory", "Try a lower sharpness, or fewer pages at a time.") }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        if !transparent { c.setFillColor(gray: 1, alpha: 1); c.fill(full) }
        c.interpolationQuality = .high
        page.drawUpright(in: c, rect: full)
        guard let image = c.makeImage() else { throw ToolError("Not enough memory", "Try a lower sharpness, or fewer pages at a time.") }
        return image
    }
    public static func bitmap(width: Int, height: Int, gray: Bool = false, alpha: Bool = false) -> CGContext? {
        if gray { return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
    }
}
