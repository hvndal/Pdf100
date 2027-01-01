import CoreGraphics
import PDFKit
import PDFTools
import QPDFKit
import ToolModel
import UIKit

/// A line of text or a picture that is already on a page.
struct PageItem: Identifiable, Equatable, Sendable {
    let id: String
    /// Nil for a picture.
    let text: String?
    let rect: PageMark.Rect
    var size: Double = 12
    var isBold = false
}

/// Draws and reads pages away from the main thread. Has its own copy of the document, because PDFKit documents can't be shared between threads.
actor PageWorker {
    private let file: InputFile
    private var opened: PDFDocument?
    init(file: InputFile) { self.file = file }

    private func document() -> PDFDocument? {
        if opened == nil { opened = try? PDFSource.document(file) }
        return opened
    }

    /// A part of a page as a picture, `scale` pixels per point.
    func tile(page n: Int, rect: PageMark.Rect, scale: CGFloat) -> CGImage? {
        guard !Task.isCancelled, let page = document()?.page(at: n) else { return nil }
        return autoreleasepool { () -> CGImage? in
            let size = page.displaySize
            let area = CGFloat(rect.width * rect.height) * scale * scale
            // Twelve million pixels are more than any iPhone shows at once.
            let s = area > 12_000_000 ? scale * (12_000_000 / area).squareRoot() : scale
            let w = max(1, Int((CGFloat(rect.width) * s).rounded())), h = max(1, Int((CGFloat(rect.height) * s).rounded()))
            guard let c = PageImage.bitmap(width: w, height: h) else { return nil }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.interpolationQuality = .high
            let below = size.height - CGFloat(rect.maxY)
            page.drawUpright(in: c, rect: CGRect(x: -CGFloat(rect.x) * s, y: -below * s, width: size.width * s, height: size.height * s))
            return c.makeImage()
        }
    }

    /// Pages on top of each other, as if printed on glass. Shows what a crop would cut off anywhere in the file.
    /// With `most`, that many pages spread over the file, which shows nearly every margin and stays quick in a long book.
    func ghost(size: CGSize, scale: CGFloat, most: Int? = nil) -> CGImage? {
        guard let doc = document(), size.width > 0, size.height > 0 else { return nil }
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let c = PageImage.bitmap(width: w, height: h) else { return nil }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setBlendMode(.multiply)
        let count = doc.pageCount, shown = min(most ?? count, count)
        let strength = max(0.12, 1 / Double(shown).squareRoot())
        for i in 0..<shown {
            guard !Task.isCancelled else { return nil }
            let n = shown == count ? i : i * (count - 1) / max(1, shown - 1)
            autoreleasepool {
                guard let page = doc.page(at: n) else { return }
                let p = page.displaySize
                let dpi = min(144, 72 * scale)
                guard let picture = try? PageImage.render(page, dpi: dpi) else { return }
                c.setAlpha(strength)
                // Pages line up at their top left corner, which is where crop positions are measured from.
                c.draw(picture, in: CGRect(x: 0, y: CGFloat(h) - p.height * scale, width: p.width * scale, height: p.height * scale))
            }
        }
        return c.makeImage()
    }

    /// Lines drawn on the page that a signature could rest on.
    func ruledLines(page n: Int) -> [RuledLine] {
        guard let page = document()?.page(at: n) else { return [] }
        return autoreleasepool { () -> [RuledLine] in
            let scale: CGFloat = 2, size = page.displaySize
            guard size.width * size.height < 4_000_000, let image = try? PageImage.render(page, dpi: 72 * scale, gray: true) else { return [] }
            guard let gray = Pixels.gray(image, width: image.width, height: image.height) else { return [] }
            let points = Double(size.width) / Double(max(1, image.width))
            return LineFinder.lines(gray: gray, width: image.width, height: image.height).map { RuledLine(x: $0.x * points, y: $0.y * points, length: $0.length * points) }
        }
    }

    /// Lines of text on a page, for VoiceOver and for pages where every line can be tapped.
    func textLines(page n: Int) -> [PageItem] {
        guard let page = document()?.page(at: n) else { return [] }
        let frame = page.editorFrame
        guard let all = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        return all.selectionsByLine().enumerated().compactMap { i, line -> PageItem? in
            let text = CJKRadicals.fold(line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rect = frame.display(line.bounds(for: page))
            guard !text.isEmpty, rect.width > 1, rect.height > 1 else { return nil }
            return PageItem(id: "line-\(i)", text: text, rect: rect)
        }
    }

    /// Every place where some words appear, one box per line of text. Also says whether any page has no text at all.
    func find(_ words: String) -> (hits: [Int: [PageMark.Rect]], hasPictures: Bool) {
        guard let doc = document() else { return ([:], false) }
        var hasPictures = false
        var out: [Int: [PageMark.Rect]] = [:]
        for match in doc.findString(CJKRadicals.fold(words), withOptions: [.caseInsensitive, .diacriticInsensitive]) {
            for line in match.selectionsByLine() {
                for page in line.pages {
                    let rect = page.editorFrame.display(line.bounds(for: page)), n = doc.index(for: page)
                    if rect.width > 0.5, rect.height > 0.5, n != NSNotFound { out[n, default: []].append(rect) }
                }
            }
        }
        // PDFs can store radicals in place of the characters that look the same. The search above can miss those, and a missed name stays readable.
        for n in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: n), let text = page.string, !text.isEmpty else { hasPictures = true; return }
                guard CJKRadicals.fold(text) != text else { return }
                for range in CJKRadicals.ranges(of: words, in: text) {
                    let known = out[n] ?? []
                    out[n] = known + TextPick.fresh(Self.boxes(range, of: text, on: page), notIn: known)
                }
            }
        }
        return (out.filter { !$0.value.isEmpty }, hasPictures)
    }
    /// One box per line for a range of a page's text.
    private static func boxes(_ range: NSRange, of text: String, on page: PDFPage) -> [PageMark.Rect] {
        let frame = page.editorFrame
        func letters(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        // The selection can start elsewhere in files with odd fonts, so its text is checked.
        if let s = page.selection(for: range), letters(s.string ?? "") == letters((text as NSString).substring(with: range)) {
            let lines = s.selectionsByLine().map { frame.display($0.bounds(for: page)) }.filter { $0.width > 0.5 && $0.height > 0.5 }
            if !lines.isEmpty { return lines }
        }
        return TextPick.lines((range.location..<NSMaxRange(range)).map { frame.display(page.characterBounds(at: $0)) })
    }

    /// The colors of the paper and the letters in a part of a page.
    func colors(page: Int, rect: PageMark.Rect) -> (paper: String, ink: String)? {
        guard rect.width > 0, rect.height > 0, let image = tile(page: page, rect: rect, scale: 3), let data = Pixels.rgba(image) else { return nil }
        return ColorSample.paperAndInk(rgba: data)
    }
}

extension PDFPage {
    /// Maps this page's own coordinates to the upright page.
    var editorFrame: PageFrame { PageFrame(box: bounds(for: .cropBox), rotation: rotation) }
}

/// Reads the pixels of a picture, top row first.
enum Pixels {
    static func gray(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0 else { return nil }
        var out = [UInt8](repeating: 255, count: width * height)
        let done = out.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return done ? out : nil
    }
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let done = out.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return done ? out : nil
    }
    /// Ink of one color with the given transparency.
    static func ink(_ mask: InkMask.Result, color: (r: UInt8, g: UInt8, b: UInt8)) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        guard let c = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: mask.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = c.data else { return nil }
        let out = raw.bindMemory(to: UInt8.self, capacity: mask.width * mask.height * 4)
        for i in mask.alpha.indices {
            let a = Int(mask.alpha[i])
            out[i * 4] = UInt8(Int(color.r) * a / 255)
            out[i * 4 + 1] = UInt8(Int(color.g) * a / 255)
            out[i * 4 + 2] = UInt8(Int(color.b) * a / 255)
            out[i * 4 + 3] = UInt8(a)
        }
        return c.makeImage()
    }
}
