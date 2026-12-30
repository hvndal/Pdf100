import Foundation

/// Places a new picture where an old one was.
public enum PictureFit {
    /// Turns or mirrors the unit square so that a picture drawn through `shown` looks upright and not mirrored.
    /// - Parameter shown: Where the unit square lands on the upright page.
    public static func upright(_ shown: PDFMatrix) -> PDFMatrix {
        let ways = [PDFMatrix(1, 0, 0, 1, 0, 0), PDFMatrix(0, 1, -1, 0, 1, 0), PDFMatrix(-1, 0, 0, -1, 1, 1), PDFMatrix(0, -1, 1, 0, 0, 1),
                    PDFMatrix(-1, 0, 0, 1, 1, 0), PDFMatrix(1, 0, 0, -1, 0, 1), PDFMatrix(0, 1, 1, 0, 0, 0), PDFMatrix(0, -1, -1, 0, 1, 1)]
        func score(_ w: PDFMatrix) -> Double {
            let m = w.then(shown)
            return (m.scaleX > 0 ? m.a / m.scaleX : 0) + (m.scaleY > 0 ? m.d / m.scaleY : 0)
        }
        return ways.max { score($0) < score($1) } ?? .identity
    }
    /// Centers a picture inside a box without stretching it. The result maps the picture's unit square into the box's.
    /// - Parameter picture: Width divided by height.
    public static func inside(width: Double, height: Double, picture: Double) -> PDFMatrix {
        guard width > 0, height > 0, picture > 0 else { return .identity }
        let box = width / height
        if picture > box { let h = box / picture; return PDFMatrix(1, 0, 0, h, 0, (1 - h) / 2) }
        let w = picture / box
        return PDFMatrix(w, 0, 0, 1, (1 - w) / 2, 0)
    }
}
