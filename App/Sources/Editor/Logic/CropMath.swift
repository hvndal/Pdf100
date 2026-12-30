import Foundation
import ToolModel

/// The crop frame: which part is grabbed, how it changes shape, and how it stays on the page.
enum CropMath {
    enum Handle: CaseIterable, Equatable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
        var isLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var isRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var isTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var isBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    }
    /// Width divided by height. Nil lets both change freely.
    struct Preset: Identifiable, Equatable { let id, title: String; let ratio: Double? }
    static func presets(page: CGSize) -> [Preset] {
        let own = page.height > 0 ? Double(page.width / page.height) : 1, wide = own > 1
        func turned(_ r: Double) -> Double { wide ? 1 / r : r }
        return [Preset(id: "free", title: "Free", ratio: nil), Preset(id: "original", title: "Same shape", ratio: own), Preset(id: "square", title: "Square", ratio: 1),
                Preset(id: "a4", title: "A4", ratio: turned(210.0 / 297)), Preset(id: "letter", title: "Letter", ratio: turned(8.5 / 11)),
                Preset(id: "34", title: "3:4", ratio: turned(3.0 / 4)), Preset(id: "916", title: "9:16", ratio: turned(9.0 / 16))]
    }

    static func point(_ h: Handle, of r: PageMark.Rect) -> PageMark.Point {
        PageMark.Point(h.isLeft ? r.x : h.isRight ? r.maxX : r.midX, h.isTop ? r.y : h.isBottom ? r.maxY : r.midY)
    }
    /// The handle under a finger. Corners win over sides.
    static func handle(at p: PageMark.Point, of r: PageMark.Rect, reach: Double) -> Handle? {
        let corners: [Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        func away(_ h: Handle) -> Double { let q = point(h, of: r); return hypot(q.x - p.x, q.y - p.y) }
        if let c = corners.min(by: { away($0) < away($1) }), away(c) <= reach { return c }
        guard r.grown(reach).contains(p) else { return nil }
        let sides: [(Handle, Double)] = [(.left, abs(p.x - r.x)), (.right, abs(p.x - r.maxX)), (.top, abs(p.y - r.y)), (.bottom, abs(p.y - r.maxY))]
        guard let s = sides.min(by: { $0.1 < $1.1 }), s.1 <= reach * 0.8 else { return nil }
        return s.0
    }

    static func dragged(_ r: PageMark.Rect, _ h: Handle, by d: PageMark.Point, page: CGSize, ratio: Double?, minimum: Double = 36) -> PageMark.Rect {
        let w = Double(page.width), hh = Double(page.height), least = min(minimum, w, hh)
        var x0 = r.x, y0 = r.y, x1 = r.maxX, y1 = r.maxY
        if h.isLeft { x0 = min(max(0, x0 + d.x), x1 - least) }
        if h.isRight { x1 = max(min(w, x1 + d.x), x0 + least) }
        if h.isTop { y0 = min(max(0, y0 + d.y), y1 - least) }
        if h.isBottom { y1 = max(min(hh, y1 + d.y), y0 + least) }
        guard let ratio, ratio > 0 else { return PageMark.Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) }
        // The pulled side leads, the other one follows, and both stop at the edge of the page.
        var nw = x1 - x0, nh = y1 - y0
        if h == .top || h == .bottom { nw = nh * ratio } else if h == .left || h == .right { nh = nw / ratio } else if nw / nh > ratio { nw = nh * ratio } else { nh = nw / ratio }
        let ax = h.isLeft ? r.maxX : h.isRight ? r.x : r.midX, ay = h.isTop ? r.maxY : h.isBottom ? r.y : r.midY
        let roomX = h.isLeft ? ax : h.isRight ? w - ax : 2 * min(ax, w - ax), roomY = h.isTop ? ay : h.isBottom ? hh - ay : 2 * min(ay, hh - ay)
        let shrink = min(1, roomX / nw, roomY / nh), grow = max(1, least / min(nw, nh))
        let f = shrink < 1 ? shrink : (nw * grow <= roomX && nh * grow <= roomY ? grow : 1)
        nw *= f; nh *= f
        return PageMark.Rect(x: h.isLeft ? ax - nw : h.isRight ? ax : ax - nw / 2, y: h.isTop ? ay - nh : h.isBottom ? ay : ay - nh / 2, width: nw, height: nh)
    }
    static func moved(_ r: PageMark.Rect, by d: PageMark.Point, page: CGSize) -> PageMark.Rect {
        PageMark.Rect(x: min(max(0, r.x + d.x), max(0, Double(page.width) - r.width)), y: min(max(0, r.y + d.y), max(0, Double(page.height) - r.height)), width: r.width, height: r.height)
    }
    /// The largest frame of a shape, as close as possible to where the frame is now.
    static func shaped(_ r: PageMark.Rect, ratio: Double, page: CGSize) -> PageMark.Rect {
        let w = Double(page.width), h = Double(page.height)
        guard ratio > 0, w > 0, h > 0 else { return r }
        let nw = min(w, h * ratio), box = PageMark.Rect(center: r.center, width: nw, height: nw / ratio)
        return moved(box, by: PageMark.Point(0, 0), page: page)
    }
    /// Typed or spoken changes: pulls every side in or out by the same amount.
    static func inset(_ r: PageMark.Rect, by d: Double, page: CGSize, minimum: Double = 36) -> PageMark.Rect {
        let x0 = max(0, r.x + d), y0 = max(0, r.y + d), x1 = min(Double(page.width), r.maxX - d), y1 = min(Double(page.height), r.maxY - d)
        guard x1 - x0 >= minimum, y1 - y0 >= minimum else { return r }
        return PageMark.Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    /// Whether anything is cut off at all.
    static func cuts(_ r: PageMark.Rect, page: CGSize) -> Bool {
        r.x > 0.5 || r.y > 0.5 || r.maxX < Double(page.width) - 0.5 || r.maxY < Double(page.height) - 0.5
    }
}
