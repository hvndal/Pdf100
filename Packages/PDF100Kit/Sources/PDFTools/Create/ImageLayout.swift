import Foundation

/// Works out how large a page to give a picture and where to put it. All sizes are points.
struct ImageLayout: Equatable {
    var pageWidth, pageHeight: Double
    var x, y, width, height: Double

    enum Page: Equatable {
        /// The page takes the picture's shape.
        case fit
        /// Like `fit`, but pages of a book share one height so spreads and single pages match.
        case comic
        /// Portrait size. Wide pictures get the paper turned sideways.
        case paper(width: Double, height: Double)
    }

    static func margin(_ id: String) -> Double { id == "small" ? 24 : id == "big" ? 56 : 0 }

    init(pixelWidth: Int, pixelHeight: Int, dpi: Double?, page: Page, margin: Double) {
        let w = Double(max(1, pixelWidth)), h = Double(max(1, pixelHeight))
        switch page {
        case .fit, .comic:
            var scale = 1.0
            if page == .comic {
                // Long vertical strips keep a readable width instead.
                scale = h > w * 2.5 ? 595 / w : 842 / h
            } else if let dpi, dpi >= 100 {
                // Scanners write the real size. Cameras write 72, which means nothing.
                scale = 72 / dpi
            } else {
                scale = min(1, 595 / min(w, h))
            }
            // The PDF format allows pages from 3 to 14400 points.
            scale = min(scale, (14_400 - 2 * margin) / max(w, h))
            width = max(3, w * scale); height = max(3, h * scale)
            pageWidth = width + 2 * margin; pageHeight = height + 2 * margin
            x = margin; y = margin
        case let .paper(paperWidth, paperHeight):
            let wide = w > h
            pageWidth = wide ? max(paperWidth, paperHeight) : min(paperWidth, paperHeight)
            pageHeight = wide ? min(paperWidth, paperHeight) : max(paperWidth, paperHeight)
            let scale = min((pageWidth - 2 * margin) / w, (pageHeight - 2 * margin) / h)
            width = w * scale; height = h * scale
            x = (pageWidth - width) / 2; y = (pageHeight - height) / 2
        }
    }
}
