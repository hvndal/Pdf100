import Foundation

/// Decides how far to crop each page. Measured in points from the top left of the upright page.
enum TrimPlan {
    struct Edges: Equatable { var left, top, right, bottom: Double }

    /// `found` is where the content is, or nil for an empty page. With `uniform`, pages of the same size get the same box, large enough for all of them.
    /// Nil in the result means the page stays as it is.
    static func boxes(_ found: [Edges?], _ sizes: [(width: Double, height: Double)], padding: Double, uniform: Bool) -> [Edges?] {
        var shared: [String: Edges] = [:]
        func key(_ i: Int) -> String { "\(Int(sizes[i].width.rounded()))x\(Int(sizes[i].height.rounded()))" }
        if uniform {
            for (i, f) in found.enumerated() {
                guard let f else { continue }
                let o = shared[key(i)] ?? f
                shared[key(i)] = Edges(left: min(o.left, f.left), top: min(o.top, f.top), right: max(o.right, f.right), bottom: max(o.bottom, f.bottom))
            }
        }
        return found.indices.map { i in
            guard let f = uniform ? shared[key(i)] : found[i] else { return nil }
            let (w, h) = sizes[i]
            var b = Edges(left: max(0, f.left - padding), top: max(0, f.top - padding), right: min(w, f.right + padding), bottom: min(h, f.bottom + padding))
            // Readers refuse pages smaller than this.
            func widen(_ a: inout Double, _ z: inout Double, _ most: Double) {
                let least = min(most, 36)
                guard z - a < least else { return }
                a = min(max(0, (a + z - least) / 2), most - least); z = a + least
            }
            widen(&b.left, &b.right, w); widen(&b.top, &b.bottom, h)
            return b.left < 0.5 && b.top < 0.5 && b.right > w - 0.5 && b.bottom > h - 0.5 ? nil : b
        }
    }
}
