import ImageIO
import PDFKit
import PDFTools
import SwiftUI
import ToolModel
import UIKit

/// Page pictures for lists, strips and grids. Rendered in the background, kept in memory, and redrawn if the file changes.
@MainActor final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSString, UIImage>()
    private let renderer = PageRenderer()
    private init() { cache.totalCostLimit = 80 * 1024 * 1024 }

    /// `width` is in points. Returns nil for files that have no pages to show, or if the view that asked has gone away.
    func image(for file: InputFile, page: Int, width: CGFloat) async -> UIImage? {
        let key = Self.key(file, page, width)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let scale = max(2, UITraitCollection.current.displayScale)
        guard let cg = await renderer.render(file, page: page, pixels: width * scale, stamp: Self.stamp(file.url)) else { return nil }
        let image = UIImage(cgImage: cg, scale: scale, orientation: .up)
        cache.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        return image
    }
    /// The picture if it is already in memory, so scrolling back never flickers.
    func cached(_ file: InputFile, page: Int, width: CGFloat) -> UIImage? { cache.object(forKey: Self.key(file, page, width) as NSString) }

    private static func key(_ file: InputFile, _ page: Int, _ width: CGFloat) -> String { "\(file.url.path)|\(stamp(file.url))|\(page)|\(Int(width.rounded()))" }
    private static func stamp(_ url: URL) -> Double {
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (values?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
    }
}

/// Draws one page at a time, away from the main thread, and keeps the last few documents open.
private actor PageRenderer {
    private var open: [(key: String, document: PDFDocument)] = []

    func render(_ file: InputFile, page: Int, pixels: CGFloat, stamp: Double) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        guard file.kind == .pdf else { return picture(file.url, pixels: pixels) }
        return autoreleasepool { () -> CGImage? in
            guard let document = opened(file, stamp: stamp), let p = document.page(at: page) else { return nil }
            let size = p.displaySize
            guard size.width > 0 else { return nil }
            return try? PageImage.render(p, dpi: min(300, 72 * pixels / size.width))
        }
    }
    private func opened(_ file: InputFile, stamp: Double) -> PDFDocument? {
        let key = "\(file.url.path)|\(stamp)|\(file.password ?? "")"
        if let i = open.firstIndex(where: { $0.key == key }) {
            let hit = open.remove(at: i); open.append(hit); return hit.document
        }
        guard let document = try? PDFSource.document(file) else { return nil }
        open.append((key: key, document: document))
        if open.count > 4 { open.removeFirst() }
        return document
    }
    private func picture(_ url: URL, pixels: CGFloat) -> CGImage? {
        guard let kind = FileKind.of(extension: url.pathExtension), FileKind.images.contains(kind),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int(pixels * 1.5)]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A page as a small sheet of paper. Shows a grey block only if drawing takes longer than 150 ms, and an icon for files without pages.
struct PageThumb: View {
    let file: InputFile
    var page = 0
    let width: CGFloat
    /// Fixed height, or nil to follow the page's own shape.
    var height: CGFloat?
    var rotation = 0
    var radius: CGFloat = 4
    @State private var image: UIImage?
    @State private var failed = false
    @State private var slow = false

    private var request: String { "\(file.url.path)|\(file.password ?? "")|\(page)|\(Int(width))" }
    private var shown: UIImage? { image ?? Thumbnails.shared.cached(file, page: page, width: width) }
    private var icon: String {
        guard let kind = file.kind else { return file.url.pathExtension.lowercased() == "zip" ? "doc.zipper" : "doc.text" }
        return FileKind.images.contains(kind) ? "photo" : "doc.text"
    }
    private var sideways: Bool { rotation % 180 != 0 }

    var body: some View {
        content
            .frame(width: width, height: height)
            .task(id: request) { await load() }
            .accessibilityHidden(true)
    }
    @ViewBuilder private var content: some View {
        if let shown {
            let fitted = shown.size.width > 0 ? shown.size.height / shown.size.width : 1.3
            let box = height ?? width * fitted
            Image(uiImage: shown).resizable().interpolation(.high).scaledToFit()
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
                .rotationEffect(.degrees(Double(rotation)))
                // A sideways page has to shrink to stay inside its own slot.
                .scaleEffect(sideways ? min(width / box, box / width, 1) : 1)
                .animation(Motion.settle, value: rotation)
                .transition(.opacity)
        } else if failed {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.soft)
                .overlay { Image(systemName: icon).font(.system(size: min(24, width * 0.4))).foregroundStyle(Theme.inkSoft) }
                .frame(height: height ?? width * 1.3)
        } else if slow {
            Skeleton(radius: radius).frame(height: height ?? width * 1.3)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.card).frame(height: height ?? width * 1.3)
        }
    }
    private func load() async {
        failed = false; slow = false
        if let hit = Thumbnails.shared.cached(file, page: page, width: width) { image = hit; return }
        image = nil
        let timer = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { slow = true } }
        let result = await Thumbnails.shared.image(for: file, page: page, width: width)
        timer.cancel()
        guard !Task.isCancelled else { return }
        withAnimation(Motion.quick) { image = result; failed = result == nil }
    }
}
