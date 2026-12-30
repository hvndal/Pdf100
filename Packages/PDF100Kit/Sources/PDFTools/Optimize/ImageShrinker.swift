import CoreGraphics
import Foundation
import ImageIO
import QPDFKit
import ToolModel

/// How strongly pictures are compressed.
struct ShrinkLevel: Equatable {
    /// Pictures sharper than this, as placed on the page, get fewer dots.
    var dpi: Double
    /// JPEG quality, 0 to 1.
    var quality: Double
}

/// Makes a document smaller without changing how its pages are built.
struct DocumentShrinker {
    private let document: QPDFDocument
    init(_ document: QPDFDocument) { self.document = document }

    // MARK: Lossless

    /// Drops private data and page previews, and stores things that appear several times only once.
    func tidy() throws {
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            let page = document.page(i)
            page["/Thumb"] = nil; page["/PieceInfo"] = nil
            // Pages cut from a larger file often still list all of its fonts and pictures.
            do { try document.removeUnusedResources(ofPage: i) } catch { _ = document.takeWarnings() }
        }
        document.root["/PieceInfo"] = nil
        // Twice, because pictures only become equal once their masks are the same object.
        for _ in 0..<2 where try mergeEqual() == 0 { break }
        try document.check()
    }

    private struct Key: Hashable { var length: Int; var details: String; var hash: Int }

    /// Covers every byte. The hash that Data brings along looks only at the first few.
    private func hash(_ data: Data) -> Int {
        var h = Hasher()
        data.withUnsafeBytes { h.combine(bytes: $0) }
        return h.finalize()
    }

    private func mergeEqual() throws -> Int {
        var seen = Set<Int>(), first: [Key: PDFObject] = [:], same: [Int: PDFObject] = [:]
        var stack = [document.root], steps = 0
        var containers: [PDFObject] = []
        while let o = stack.popLast() {
            steps += 1
            if steps % 500 == 0 { try Task.checkCancellation() }
            if o.isIndirect, !seen.insert(o.objectID).inserted { continue }
            if o.isArray { containers.append(o); stack += (o.array ?? []).filter { $0.isArray || $0.isDictionary || $0.isStream }; continue }
            guard o.isDictionary || o.isStream else { continue }
            containers.append(o)
            if o.isStream, let raw = autoreleasepool(invoking: { o.streamData(.raw) }), raw.count > 200 {
                let key = Key(length: raw.count, details: o.dictionary.syntax, hash: hash(raw))
                if let other = first[key] { if other.streamData(.raw) == raw { same[o.objectID] = other } } else { first[key] = o }
            }
            for key in o.keys { if let v = o[key], v.isArray || v.isDictionary || v.isStream { stack.append(v) } }
        }
        guard !same.isEmpty else { return 0 }
        for c in containers {
            if c.isArray {
                for i in 0..<c.count { let v = c[i]; if v.isIndirect, let other = same[v.objectID] { c.set(other, at: i) } }
            } else {
                for key in c.keys { if let v = c[key], v.isIndirect, let other = same[v.objectID] { c[key] = other } }
            }
        }
        return same.count
    }

    // MARK: Pictures

    /// Returns how many pictures got smaller.
    func shrinkPictures(_ level: ShrinkLevel, report: (Double) -> Void) throws -> Int {
        // The largest size at which each picture is shown decides how many dots it needs.
        var found: [Int: (image: PDFObject, dpi: Double)] = [:], elsewhere = Set<Int>()
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            let page = document.page(i)
            for p in PageSurvey(page).pictures where p.image.isIndirect && p.width > 0 && p.height > 0 {
                let dpi = min(Double(p.pixelWidth) / p.width, Double(p.pixelHeight) / p.height) * 72
                let id = p.image.objectID
                found[id] = (p.image, min(dpi, found[id]?.dpi ?? .infinity))
            }
            if let patterns = page.inherited("/Resources")?["/Pattern"] { collect(patterns, 0, &elsewhere) }
            for a in page["/Annots"]?.array ?? [] { if let looks = a["/AP"] { collect(looks, 0, &elsewhere) } }
        }
        var changed = 0, masks = Set<Int>()
        let items = found.filter { !elsewhere.contains($0.key) }.sorted { $0.key < $1.key }
        for (n, item) in items.enumerated() {
            try Task.checkCancellation()
            if autoreleasepool(invoking: { shrink(item.value.image, dpi: item.value.dpi, level, &masks) }) { changed += 1 }
            report(Double(n + 1) / Double(items.count))
        }
        try document.check()
        return changed
    }

    /// Pictures used in patterns or comments have a size that can't be told from the page, so they stay as they are.
    private func collect(_ o: PDFObject, _ depth: Int, _ out: inout Set<Int>) {
        guard depth < 8 else { return }
        if o.isStream, o["/Subtype"]?.name == "/Image" { out.insert(o.objectID); return }
        for key in o.keys where key != "/Parent" && key != "/P" { if let v = o[key], v.isDictionary || v.isStream { collect(v, depth + 1, &out) } }
    }

    private func shrink(_ o: PDFObject, dpi: Double, _ level: ShrinkLevel, _ masks: inout Set<Int>) -> Bool {
        guard let width = o["/Width"]?.int, let height = o["/Height"]?.int, Self.isSane(width, height), width * height >= 64 * 64,
              o["/ImageMask"]?.bool != true, o["/BitsPerComponent"]?.int ?? 8 == 8,
              o["/Mask"]?.isArray != true, o["/SMask"]?["/Matte"] == nil, o["/SMaskInData"]?.int ?? 0 == 0, isPlain(o["/Decode"]) else { return false }
        let size = (o.streamData(.raw)?.count) ?? 0
        guard size > 6000 else { return false }
        // Taking away only a few dots blurs a picture without saving much.
        let wanted = level.dpi / max(1, dpi), scale = wanted < 0.8 ? wanted : 1
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        guard let channels = channels(o), let picture = decode(o, width, height, channels, longSide: scale < 1 ? max(w, h) : nil),
              let sized = fit(picture, w, h, channels, exact: scale < 1),
              let encoded = try? ImageCodec.encode(sized, as: .jpg, quality: level.quality),
              let header = JPEGFile.header(encoded), header.components == channels else { return false }
        // The PDF says itself which colors the numbers mean, so a second description inside the picture is only weight.
        let data = JPEGFile.withoutHiddenData(encoded, keepProfile: false)?.data ?? encoded
        guard Double(data.count) < Double(size) * 0.92 else { return false }
        o.setStream(data, filter: "/DCTDecode")
        o["/Width"] = document.newInt(header.width); o["/Height"] = document.newInt(header.height)
        o["/BitsPerComponent"] = document.newInt(8)
        o["/Decode"] = nil
        if scale < 1, let mask = o["/SMask"], mask.isStream, masks.insert(mask.objectID).inserted { shrinkMask(mask, scale) }
        return true
    }

    /// A damaged file can claim any size. Multiplying those numbers would crash.
    private static func isSane(_ width: Int, _ height: Int) -> Bool { width > 0 && height > 0 && width < 100_000 && height < 100_000 }
    private func isPlain(_ decode: PDFObject?) -> Bool {
        guard let v = decode?.numbers else { return true }
        return v.enumerated().allSatisfy { $0.element == Double($0.offset % 2) }
    }
    /// 1 for gray and 3 for color. Print colors and palettes give nil, because converting them could change how they look.
    private func channels(_ o: PDFObject) -> Int? {
        guard let space = o["/ColorSpace"] else { return nil }
        let name = space.name ?? (space.count > 0 ? space[0].name : nil)
        switch name {
        case "/DeviceGray", "/CalGray", "/G": return 1
        case "/DeviceRGB", "/CalRGB", "/RGB": return 3
        case "/ICCBased": let n = space[1]["/N"]?.int; return n == 1 || n == 3 ? n : nil
        default: return nil
        }
    }

    private func decode(_ o: PDFObject, _ width: Int, _ height: Int, _ channels: Int, longSide: Int?) -> CGImage? {
        let filters = o.filters
        if filters == ["/DCTDecode"] || filters == ["/JPXDecode"] {
            guard let data = o.streamData(.raw), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            if let header = JPEGFile.header(data), header.components != channels { return nil }
            if let longSide {
                // Orientation notes inside a JPEG don't count in a PDF, so the picture must not be turned here.
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: false, kCGImageSourceThumbnailMaxPixelSize: longSide] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard !filters.contains(where: { ["/DCTDecode", "/JPXDecode", "/CCITTFaxDecode", "/JBIG2Decode"].contains($0) }), let data = o.streamData() else { return nil }
        let row = width * channels
        guard data.count >= row * height, looksLikePhoto(data, row, height, channels) else { return nil }
        let space = channels == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * channels, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Drawings and screenshots have few colors. JPEG would smear their edges, so they stay lossless.
    private func looksLikePhoto(_ data: Data, _ row: Int, _ height: Int, _ channels: Int) -> Bool {
        var colors = Set<Int>()
        let dots = row / channels * height, step = max(1, dots / 6000)
        data.withUnsafeBytes { p in
            for i in stride(from: 0, to: dots, by: step) {
                var c = 0
                for k in 0..<channels { c = c << 8 | Int(p[i * channels + k]) }
                colors.insert(c)
            }
        }
        return colors.count > (channels == 1 ? 60 : 200)
    }

    /// Brings a picture to its new size and to one or three channels, without changing what its numbers mean.
    private func fit(_ image: CGImage, _ w: Int, _ h: Int, _ channels: Int, exact: Bool) -> CGImage? {
        let isGray = image.colorSpace?.model == .monochrome
        if isGray == (channels == 1), !exact || (image.width == w && image.height == h) { return image }
        let space: CGColorSpace
        if channels == 1 { space = isGray ? image.colorSpace ?? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceGray() } else { space = isGray ? CGColorSpaceCreateDeviceRGB() : image.colorSpace ?? CGColorSpaceCreateDeviceRGB() }
        let info = channels == 1 ? CGImageAlphaInfo.none : CGImageAlphaInfo.noneSkipLast
        guard space.model == (channels == 1 ? .monochrome : .rgb),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    /// See-through areas are resized along with their picture, without loss in their values.
    private func shrinkMask(_ mask: PDFObject, _ scale: Double) {
        guard let width = mask["/Width"]?.int, let height = mask["/Height"]?.int, Self.isSane(width, height), mask["/BitsPerComponent"]?.int == 8, isPlain(mask["/Decode"]),
              let data = mask.streamData(), data.count >= width * height, let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        guard let c = PageImage.bitmap(width: w, height: h, gray: true) else { return }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let map = try? GrayMap(c) else { return }
        mask.setStream(Data(map.pixels))
        mask["/Width"] = document.newInt(w); mask["/Height"] = document.newInt(h); mask["/Decode"] = nil
    }
}
