import CoreGraphics
import CWebP
import Foundation
import ImageIO
import ToolModel
import UniformTypeIdentifiers

public enum ImageCodec {
    public enum Format: String, Sendable { case jpg, png, heic, webp, tiff, bmp, gif
        var type: UTType { switch self { case .jpg: .jpeg; case .png: .png; case .heic: .heic; case .webp: .webP; case .tiff: .tiff; case .bmp: .bmp; case .gif: .gif } }
    }
    /// Maps the shared "quality" option to a compression factor.
    public static func factor(_ quality: String) -> Double { quality == "good" ? 0.55 : quality == "best" ? 0.92 : 0.75 }

    public static func encode(_ image: CGImage, as format: Format, quality: Double = 0.75, dpi: Double = 72) throws -> Data {
        if format == .webp { return try webp(image, quality: quality) }
        return try encode([image], as: format, quality: quality, dpi: dpi)
    }
    /// Several images in one file, for TIFF and GIF. `delay` is seconds per frame for GIF.
    public static func encode(_ images: [CGImage], as format: Format, quality: Double = 0.75, dpi: Double = 72, delay: Double? = nil) throws -> Data {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, images.count, nil) else { throw failed }
        if delay != nil { CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary) }
        var p: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if format == .tiff { p[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        if let delay { p[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFDelayTime: delay] }
        for i in images { CGImageDestinationAddImage(d, i, p as CFDictionary) }
        guard CGImageDestinationFinalize(d) else { throw failed }
        return data as Data
    }
    static let failed = ToolError("The image couldn't be saved", "Try another format or a lower sharpness.")

    /// ImageIO reads WebP but can't write it, so this uses libwebp.
    static func webp(_ image: CGImage, quality: Double) throws -> Data {
        guard image.width <= 16383, image.height <= 16383 else { throw ToolError("This page is too tall for WebP", "Choose JPG or PNG, or a lower sharpness.") }
        guard let c = PageImage.bitmap(width: image.width, height: image.height, alpha: true) else { throw failed }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = c.data else { throw failed }
        var out: UnsafeMutablePointer<UInt8>?
        let n = WebPEncodeRGBA(pixels.assumingMemoryBound(to: UInt8.self), Int32(image.width), Int32(image.height), Int32(c.bytesPerRow), Float(quality * 100), &out)
        guard n > 0, let out else { throw failed }
        defer { WebPFree(out) }
        return Data(bytes: out, count: n)
    }

    /// Every frame of an image file, upright, each no larger than `maxPixel` on its long side. Loads one frame at a time.
    public static func frames(_ url: URL, maxPixel: Int = 6000, _ body: (CGImage, Int, Int) throws -> Void) throws {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(s) > 0 else { throw ToolError.unreadable(url.lastPathComponent) }
        let count = CGImageSourceGetCount(s)
        let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let image = CGImageSourceCreateThumbnailAtIndex(s, i, o) else { throw ToolError.unreadable(url.lastPathComponent) }
                try body(image, i, count)
            }
        }
    }
}
