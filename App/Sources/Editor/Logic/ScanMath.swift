import Foundation

/// The outline of a sheet of paper in a camera picture. Corners are fractions of the picture, origin at the top left.
struct ScanQuad: Equatable {
    var topLeft, topRight, bottomRight, bottomLeft: CGPoint
    static let full = ScanQuad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 1, y: 0), bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) { self.topLeft = topLeft; self.topRight = topRight; self.bottomRight = bottomRight; self.bottomLeft = bottomLeft }
    /// Puts four corners given in any order in their places.
    init?(corners: [CGPoint]) {
        guard corners.count == 4 else { return nil }
        let cx = corners.reduce(0) { $0 + $1.x } / 4, cy = corners.reduce(0) { $0 + $1.y } / 4
        let round = corners.sorted { atan2($0.y - cy, $0.x - cx) < atan2($1.y - cy, $1.x - cx) }
        // Clockwise on screen from here. The one closest to the top left corner starts.
        guard let start = round.indices.min(by: { round[$0].x + round[$0].y < round[$1].x + round[$1].y }) else { return nil }
        let o = (0..<4).map { round[(start + $0) % 4] }
        self.init(topLeft: o[0], topRight: o[1], bottomRight: o[2], bottomLeft: o[3])
    }
    var corners: [CGPoint] {
        get { [topLeft, topRight, bottomRight, bottomLeft] }
        set { if newValue.count == 4 { topLeft = newValue[0]; topRight = newValue[1]; bottomRight = newValue[2]; bottomLeft = newValue[3] } }
    }
    /// Share of the picture inside the outline.
    var area: Double {
        let c = corners
        var sum = 0.0
        for i in 0..<4 { let a = c[i], b = c[(i + 1) % 4]; sum += Double(a.x * b.y - b.x * a.y) }
        return abs(sum) / 2
    }
    var isConvex: Bool {
        let c = corners
        var sign = 0.0
        for i in 0..<4 {
            let a = c[i], b = c[(i + 1) % 4], d = c[(i + 2) % 4]
            let cross = Double((b.x - a.x) * (d.y - b.y) - (b.y - a.y) * (d.x - b.x))
            if abs(cross) < 1e-7 { return false }
            if sign == 0 { sign = cross } else if sign * cross < 0 { return false }
        }
        return true
    }
    /// How far the corner that moved most has moved.
    func distance(to q: ScanQuad) -> Double { zip(corners, q.corners).map { Double(hypot($0.x - $1.x, $0.y - $1.y)) }.max() ?? 0 }
    /// Part of the way to another outline. Keeps the live outline from trembling.
    func mixed(with q: ScanQuad, _ t: CGFloat) -> ScanQuad {
        var n = self
        n.corners = zip(corners, q.corners).map { CGPoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t) }
        return n
    }
    /// Moves one corner. It stays in the picture, and the outline never folds over itself.
    func moving(_ i: Int, to p: CGPoint) -> ScanQuad {
        guard (0..<4).contains(i) else { return self }
        var n = self, c = corners
        c[i] = CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
        n.corners = c
        return n.isConvex && n.area > 0.01 ? n : self
    }
    /// Clockwise quarter turn of the whole picture.
    var turned: ScanQuad {
        func t(_ p: CGPoint) -> CGPoint { CGPoint(x: 1 - p.y, y: p.x) }
        return ScanQuad(topLeft: t(bottomLeft), topRight: t(topLeft), bottomRight: t(topRight), bottomLeft: t(bottomRight))
    }
}

/// Decides when a page has been held still for long enough to take the picture by itself.
struct SteadyHand {
    var hold = 0.5
    /// Corners may drift this much, as a fraction of the picture.
    var tolerance = 0.02
    var smallest = 0.12
    private var anchor: ScanQuad?
    private var since = 0.0
    /// The page that was just taken. It has to change or go away before the next one counts.
    private var taken: ScanQuad?
    private var goneSince: Double?
    init() {}

    enum Step: Equatable { case searching, holding(Double), capture, waiting }

    mutating func see(_ quad: ScanQuad?, at time: Double) -> Step {
        guard let quad, quad.isConvex, quad.area >= smallest else {
            anchor = nil
            if taken != nil {
                if let gone = goneSince { if time - gone >= 0.4 { taken = nil; goneSince = nil } } else { goneSince = time }
            }
            return .searching
        }
        goneSince = nil
        if let t = taken {
            if quad.distance(to: t) < 0.09 { return .waiting }
            taken = nil
        }
        guard let a = anchor, quad.distance(to: a) <= tolerance else { anchor = quad; since = time; return .holding(0) }
        let share = (time - since) / hold
        if share >= 1 { taken = quad; anchor = nil; return .capture }
        return .holding(max(0, share))
    }
    /// After a picture taken by hand, so Auto doesn't take the same page again.
    mutating func took(_ quad: ScanQuad?) { taken = quad; anchor = nil; goneSince = nil }
    /// Something covers the camera. Holding still starts over afterwards, but the page that was just taken stays known.
    mutating func rest() { anchor = nil; goneSince = nil }
    mutating func forget() { taken = nil; anchor = nil; goneSince = nil }
}
