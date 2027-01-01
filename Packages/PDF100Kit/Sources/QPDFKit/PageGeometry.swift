import Foundation

/// A PDF transform: x' = a*x + c*y + e, y' = b*x + d*y + f.
public struct PDFMatrix: Equatable, Sendable {
    public var a, b, c, d, e, f: Double
    public init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) { self.a = a; self.b = b; self.c = c; self.d = d; self.e = e; self.f = f }
    public static let identity = PDFMatrix(1, 0, 0, 1, 0, 0)
    public func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) { (a * x + c * y + e, b * x + d * y + f) }
    /// This transform first, then `next`.
    public func then(_ n: PDFMatrix) -> PDFMatrix {
        PDFMatrix(a * n.a + b * n.c, a * n.b + b * n.d, c * n.a + d * n.c, c * n.b + d * n.d, e * n.a + f * n.c + n.e, e * n.b + f * n.d + n.f)
    }
    public var inverse: PDFMatrix {
        let det = a * d - b * c
        guard abs(det) > 1e-12 else { return .identity }
        return PDFMatrix(d / det, -b / det, -c / det, a / det, (c * f - d * e) / det, (b * e - a * f) / det)
    }
    /// The `cm` operator for a content stream.
    public var operatorText: String { [a, b, c, d, e, f].map(PDFNumber.text).joined(separator: " ") + " cm" }
}

public enum PDFNumber {
    /// A number as PDF syntax: no exponent, no locale, at most five decimals.
    public static func text(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let scaled = (v * 100_000).rounded() / 100_000
        if scaled == scaled.rounded(), abs(scaled) < 1e15 { return String(Int64(scaled)) }
        var s = String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), scaled)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }
}

/// Where a page's visible area sits and how it is turned.
///
/// "Display space" is what a person sees: upright, origin at the bottom left, in points.
/// `PageMark` uses the same space with y measured from the top; see `fromTop`.
public struct PageGeometry: Equatable, Sendable {
    public var x, y, width, height: Double
    /// 0, 90, 180 or 270, clockwise.
    public var rotation: Int
    public init(x: Double, y: Double, width: Double, height: Double, rotation: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
        self.rotation = ((rotation % 360) + 360) % 360 / 90 * 90
    }
    /// Reads the crop box (falling back to the media box, then Letter) and rotation of a page object.
    public init(page: PDFObject) {
        func box(_ key: String) -> [Double]? {
            guard let n = page.inherited(key)?.numbers, n.count == 4 else { return nil }
            let b = [min(n[0], n[2]), min(n[1], n[3]), max(n[0], n[2]), max(n[1], n[3])]
            return b[2] - b[0] > 0.01 && b[3] - b[1] > 0.01 ? b : nil
        }
        let media = box("/MediaBox") ?? [0, 0, 612, 792]
        var use = media
        if let crop = box("/CropBox") {
            let i = [max(crop[0], media[0]), max(crop[1], media[1]), min(crop[2], media[2]), min(crop[3], media[3])]
            if i[2] - i[0] > 0.01, i[3] - i[1] > 0.01 { use = i }
        }
        self.init(x: use[0], y: use[1], width: use[2] - use[0], height: use[3] - use[1], rotation: page.inherited("/Rotate")?.int ?? 0)
    }
    public var isSideways: Bool { rotation == 90 || rotation == 270 }
    public var displayWidth: Double { isSideways ? height : width }
    public var displayHeight: Double { isSideways ? width : height }

    /// Page (user) space to display space.
    public var toDisplay: PDFMatrix {
        switch rotation {
        case 90: PDFMatrix(0, -1, 1, 0, -y, x + width)
        case 180: PDFMatrix(-1, 0, 0, -1, x + width, y + height)
        case 270: PDFMatrix(0, 1, -1, 0, y + height, -x)
        default: PDFMatrix(1, 0, 0, 1, -x, -y)
        }
    }
    public var toPage: PDFMatrix { toDisplay.inverse }

    /// Converts a rectangle measured from the top left (as in `PageMark`) to page space, as [left, bottom, right, top].
    public func pageRect(left: Double, top: Double, width w: Double, height h: Double) -> [Double] {
        let p = toPage.apply(left, displayHeight - top), q = toPage.apply(left + w, displayHeight - top - h)
        return [min(p.x, q.x), min(p.y, q.y), max(p.x, q.x), max(p.y, q.y)]
    }
    /// Converts a page space rectangle [left, bottom, right, top] to one measured from the top left of the upright page.
    public func fromTop(_ r: [Double]) -> (left: Double, top: Double, width: Double, height: Double) {
        let p = toDisplay.apply(r[0], r[1]), q = toDisplay.apply(r[2], r[3])
        return (min(p.x, q.x), displayHeight - max(p.y, q.y), abs(p.x - q.x), abs(p.y - q.y))
    }
}

extension QPDFDocument {
    public func geometry(ofPage index: Int) -> PageGeometry { PageGeometry(page: page(index)) }

    /// Draws a page of `overlay` on top of (or under) a page of this document, keeping the original's text, links and forms.
    /// The overlay page should be as large as the target's display size; its bottom left lands on the visible bottom left, upright.
    public func stamp(page index: Int, with overlay: QPDFDocument, overlayPage: Int = 0, under: Bool = false) throws {
        let target = page(index)
        let drawing = try pageAsXObject(from: overlay, index: overlayPage)
        let name = addResource(drawing, category: "/XObject", prefix: "P100", toPage: index)
        let place = geometry(ofPage: index).toPage
        appendContent(Data("\(place.operatorText) \(name) Do".utf8), toPage: target, under: under)
        try check()
    }

    /// Adds content in page space without disturbing what is there. The existing content is wrapped so its state can't leak.
    public func appendContent(_ content: Data, toPage page: PDFObject, under: Bool = false) {
        let old: [PDFObject]
        if let c = page["/Contents"] { old = c.array ?? [c] } else { old = [] }
        let block = newStream(Data("q\n".utf8) + content + Data("\nQ\n".utf8))
        if under { page["/Contents"] = newArray([block] + old); return }
        // Some writers leave states open. New content after them would land somewhere else, in another size.
        let states = ContentLexer.balance(page.pageContent ?? Data())
        page["/Contents"] = newArray([newStream(Data(String(repeating: "q\n", count: 1 + states.extra).utf8))] + old + [newStream(Data(("\n" + String(repeating: "Q\n", count: 1 + states.open)).utf8)), block])
    }

    /// Puts an object in a page's resources under a fresh name and returns that name, for example "/P1000".
    /// Shared or inherited resources are copied first, so other pages don't change.
    public func addResource(_ object: PDFObject, category: String, prefix: String, toPage index: Int) -> String {
        let page = page(index)
        let resources = copyDictionary(page.inherited("/Resources"))
        let group = copyDictionary(resources[category])
        var n = 0
        while group.has("/\(prefix)\(n)") { n += 1 }
        let name = "/\(prefix)\(n)"
        group[name] = object
        resources[category] = group
        page["/Resources"] = resources
        return name
    }
    private func copyDictionary(_ source: PDFObject?) -> PDFObject {
        let copy = newDictionary()
        if let source { for key in source.keys { copy[key] = source[key] } }
        return copy
    }
}
