import Foundation
import ToolModel
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Maps between the canvas on screen and a page.
///
/// Page side: `PageMark` points, origin at the top left, y down, the page's own rotation already applied.
/// View side: points of the canvas. All marks are stored on the page side, so zooming never changes them.
struct PageSpace: Equatable {
    /// Size of the page as people see it, in PDF points.
    var page: CGSize
    /// Size of the canvas.
    var view: CGSize
    /// Empty space kept around the page when it is fully zoomed out.
    var margin: CGFloat = 16
    private(set) var zoom: CGFloat = 1
    /// How far the page's center is from the canvas's center.
    private(set) var shift: CGPoint = .zero

    static let zoomRange: ClosedRange<CGFloat> = 1...8

    init(page: CGSize, view: CGSize, margin: CGFloat = 16) { self.page = page; self.view = view; self.margin = margin }

    /// Canvas points per page point when the whole page is visible.
    var fit: CGFloat {
        guard page.width > 0, page.height > 0 else { return 1 }
        let w = max(1, view.width - margin * 2), h = max(1, view.height - margin * 2)
        return max(0.01, min(w / page.width, h / page.height))
    }
    var scale: CGFloat { fit * zoom }

    /// The page on the canvas.
    var frame: CGRect {
        let w = page.width * scale, h = page.height * scale
        return CGRect(x: view.width / 2 + shift.x - w / 2, y: view.height / 2 + shift.y - h / 2, width: w, height: h)
    }

    // MARK: Mapping

    func toView(_ p: PageMark.Point) -> CGPoint {
        let f = frame
        return CGPoint(x: f.minX + CGFloat(p.x) * scale, y: f.minY + CGFloat(p.y) * scale)
    }
    func toPage(_ p: CGPoint) -> PageMark.Point {
        let f = frame
        return PageMark.Point(Double((p.x - f.minX) / scale), Double((p.y - f.minY) / scale))
    }
    func toView(_ r: PageMark.Rect) -> CGRect {
        let o = toView(PageMark.Point(r.x, r.y))
        return CGRect(x: o.x, y: o.y, width: CGFloat(r.width) * scale, height: CGFloat(r.height) * scale)
    }
    func toPage(_ r: CGRect) -> PageMark.Rect {
        let o = toPage(CGPoint(x: r.minX, y: r.minY))
        return PageMark.Rect(x: o.x, y: o.y, width: Double(r.width / scale), height: Double(r.height / scale))
    }
    /// A length on the canvas in page points, for example the reach of a finger.
    func toPage(length: CGFloat) -> Double { Double(length / scale) }

    /// The part of the page that can be seen, in page points. Nil if none of it can.
    var visible: PageMark.Rect? {
        let a = toPage(CGPoint.zero), b = toPage(CGPoint(x: view.width, y: view.height))
        let x0 = max(0, a.x), y0 = max(0, a.y), x1 = min(Double(page.width), b.x), y1 = min(Double(page.height), b.y)
        guard x1 > x0, y1 > y0 else { return nil }
        return PageMark.Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    // MARK: Zoom and pan

    /// Zooms so that whatever is under `anchor` stays under it.
    mutating func magnify(by factor: CGFloat, around anchor: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let held = toPage(anchor)
        zoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let now = toView(held)
        shift.x += anchor.x - now.x; shift.y += anchor.y - now.y
        settle()
    }
    mutating func pan(by d: CGPoint) { shift.x += d.x; shift.y += d.y; settle() }
    mutating func reset() { zoom = 1; shift = .zero }
    /// Another canvas size, for example when the keyboard appears. Keeps the zoom and the middle of the view.
    mutating func resize(to size: CGSize) {
        guard size != view else { return }
        let middle = toPage(CGPoint(x: view.width / 2, y: view.height / 2))
        view = size
        let now = toView(middle)
        shift.x += size.width / 2 - now.x; shift.y += size.height / 2 - now.y
        settle()
    }
    /// Pans just enough to bring a part of the page into view.
    mutating func reveal(_ r: PageMark.Rect, inset: CGFloat = 24) {
        let box = toView(r)
        var d = CGPoint.zero
        if box.maxY > view.height - inset { d.y = view.height - inset - box.maxY }
        if box.minY + d.y < inset { d.y = inset - box.minY }
        if box.maxX > view.width - inset { d.x = view.width - inset - box.maxX }
        if box.minX + d.x < inset { d.x = inset - box.minX }
        // Goes past the usual limits on purpose, so a line near the bottom edge can still rise above the keyboard.
        shift.x += d.x; shift.y += d.y
    }

    /// Keeps the page from being pushed off the canvas. A side that fits stays centered.
    private mutating func settle() {
        func limit(_ value: CGFloat, page: CGFloat, view: CGFloat) -> CGFloat {
            let spare = (page * scale - (view - margin * 2)) / 2
            return spare <= 0 ? 0 : min(max(value, -spare), spare)
        }
        shift.x = limit(shift.x, page: page.width, view: view.width)
        shift.y = limit(shift.y, page: page.height, view: view.height)
    }
}

/// Maps between a PDF page's own coordinates (origin at the bottom left, before rotation, as PDFKit reports text)
/// and the upright page people see.
struct PageFrame: Equatable {
    /// The crop box in the page's own coordinates.
    var box: CGRect
    /// 0, 90, 180 or 270, clockwise.
    var rotation: Int
    init(box: CGRect, rotation: Int) { self.box = box; self.rotation = ((rotation % 360) + 360) % 360 }

    var size: CGSize { rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width) }

    func display(_ p: CGPoint) -> PageMark.Point {
        let x = Double(p.x - box.minX), y = Double(p.y - box.minY), w = Double(box.width), h = Double(box.height)
        switch rotation {
        case 90: return PageMark.Point(y, x)
        case 180: return PageMark.Point(w - x, y)
        case 270: return PageMark.Point(h - y, w - x)
        default: return PageMark.Point(x, h - y)
        }
    }
    func user(_ p: PageMark.Point) -> CGPoint {
        let w = Double(box.width), h = Double(box.height)
        let (x, y): (Double, Double)
        switch rotation {
        case 90: (x, y) = (p.y, p.x)
        case 180: (x, y) = (w - p.x, p.y)
        case 270: (x, y) = (w - p.y, h - p.x)
        default: (x, y) = (p.x, h - p.y)
        }
        return CGPoint(x: CGFloat(x) + box.minX, y: CGFloat(y) + box.minY)
    }
    func display(_ r: CGRect) -> PageMark.Rect { PageMark.Rect(display(CGPoint(x: r.minX, y: r.minY)), display(CGPoint(x: r.maxX, y: r.maxY))) }
    func user(_ r: PageMark.Rect) -> CGRect {
        let a = user(PageMark.Point(r.x, r.y)), b = user(PageMark.Point(r.maxX, r.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension PageMark.Rect {
    /// The box between two corners, in any order.
    init(_ a: PageMark.Point, _ b: PageMark.Point) { self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    init(center c: PageMark.Point, width: Double, height: Double) { self.init(x: c.x - width / 2, y: c.y - height / 2, width: width, height: height) }
    /// The smallest box around some points.
    init?(around points: [PageMark.Point]) {
        guard let first = points.first else { return nil }
        var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
        for p in points { x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y) }
        self.init(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
    var center: PageMark.Point { PageMark.Point(midX, midY) }
    func grown(_ d: Double) -> PageMark.Rect { PageMark.Rect(x: x - d, y: y - d, width: max(0, width + d * 2), height: max(0, height + d * 2)) }
    func moved(_ dx: Double, _ dy: Double) -> PageMark.Rect { PageMark.Rect(x: x + dx, y: y + dy, width: width, height: height) }
    func contains(_ p: PageMark.Point) -> Bool { p.x >= x && p.x <= maxX && p.y >= y && p.y <= maxY }
    func overlaps(_ r: PageMark.Rect) -> Bool { x < r.maxX && r.x < maxX && y < r.maxY && r.y < maxY }
    func joined(_ r: PageMark.Rect) -> PageMark.Rect {
        PageMark.Rect(PageMark.Point(min(x, r.x), min(y, r.y)), PageMark.Point(max(maxX, r.maxX), max(maxY, r.maxY)))
    }
    /// The part inside a page of this size, or nil if nothing is.
    func clipped(to size: CGSize) -> PageMark.Rect? {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(Double(size.width), maxX), y1 = min(Double(size.height), maxY)
        return x1 > x0 && y1 > y0 ? PageMark.Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
    }
}
