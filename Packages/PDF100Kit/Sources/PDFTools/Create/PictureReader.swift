import CoreGraphics
import Foundation
import ImageIO
import ToolModel

/// Reads picture files and adds each picture as a page.
enum PictureReader {
    /// Larger pictures are scaled down to this many pixels, so that an iPhone has enough memory for them.
    static let pixelLimit = 50_000_000.0

    /// Adds the picture, or every frame of a TIFF or GIF. Returns things the person should know.
    static func add(_ data: Data, name: String, to builder: PageBuilder, page: ImageLayout.Page, margin: Double, report: ((Int, Int) -> Void)? = nil) throws -> [String] {
        let unreadable = ToolError.unreadable(name)
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw unreadable }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw unreadable }
        // The JPEG isn't compressed again, so it keeps its full quality. Its hidden notes, such as the place where it was taken, stay out of the PDF.
        // If they can't be told apart from the picture, it is drawn anew below.
        if let info = JPEGInfo(data), info.canEmbed, let jpeg = JPEGFile.withoutHiddenData(data)?.data ?? (info.hasNotes ? nil : data) {
            guard thumbnail(source, 0, 64) != nil else { throw unreadable }
            let layout = ImageLayout(pixelWidth: info.uprightWidth, pixelHeight: info.uprightHeight, dpi: info.dpi, page: page, margin: margin)
            try builder.add(jpeg: jpeg, info, layout: layout)
            report?(1, 1)
            return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete ? [] : ["\(name) is cut off, so part of the picture may be missing."]
        }
        let type = (CGImageSourceGetType(source) as String?) ?? ""
        let isSeries = type == "public.tiff" || type == "com.compuserve.gif"
        let isPhoto = ["public.heic", "public.heif", "org.webmproject.webp", "public.avif", "public.jpeg"].contains(type)
        let frames = isSeries ? Array(0..<count) : [min(count - 1, CGImageSourceGetPrimaryImageIndex(source))]
        var notes: [String] = []
        var missing: [Int] = []
        if !isSeries, count > 1, type != "public.heic", type != "public.heif" { notes.append("\(name) moves. The PDF shows its first picture.") }
        for (n, index) in frames.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let facts = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]) ?? [:]
                let width = (facts[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
                let height = (facts[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
                let dpi = (facts[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
                var longest = max(width, height)
                if width * height > pixelLimit {
                    longest *= (pixelLimit / (width * height)).squareRoot()
                    notes.append("\(name) is very large, so it was scaled down a little.")
                }
                guard longest >= 1, let image = thumbnail(source, index, Int(longest.rounded())) else { missing.append(n + 1); return }
                let layout = ImageLayout(pixelWidth: image.width, pixelHeight: image.height, dpi: width * height > pixelLimit ? nil : dpi, page: page, margin: margin)
                if isPhoto, isOpaque(image) {
                    let jpeg = try ImageCodec.encode(image, as: .jpg, quality: 0.9)
                    if let info = JPEGInfo(jpeg), info.canEmbed {
                        try builder.add(jpeg: jpeg, info, layout: layout)
                        report?(n + 1, frames.count)
                        return
                    }
                }
                let canvas = try PDFCanvas()
                canvas.page(CGSize(width: layout.pageWidth, height: layout.pageHeight)) { context in
                    context.draw(image, in: CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height))
                }
                try builder.add(pdf: canvas.finish())
                report?(n + 1, frames.count)
            }
        }
        guard missing.count < frames.count else { throw unreadable }
        if !missing.isEmpty { notes.append("\(name): \(missing.count == 1 ? "picture" : "pictures") \(missing.map(String.init).joined(separator: ", ")) couldn't be read.") }
        return notes
    }

    /// An upright copy no larger than `longest` on its long side.
    static func thumbnail(_ source: CGImageSource, _ index: Int, _ longest: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest, kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }
    private static func isOpaque(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        default: break
        }
        // Many files carry transparency they don't use. A small copy shows whether any of it is real.
        let side = 128
        guard let context = PageImage.bitmap(width: side, height: side, alpha: true) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        for y in 0..<side { for x in 0..<side where pixels[y * context.bytesPerRow + x * 4 + 3] < 250 { return false } }
        return true
    }
}
