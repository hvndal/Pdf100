import Foundation

/// Outlines of DrawingML shapes as SVG paths, in points.
enum Geometry {
    struct Outline {
        var path: String
        /// Lines and brackets are stroked but never filled.
        var open = false
        /// Space between the shape's edge and its text, as left, top, right, bottom.
        var inset: (Double, Double, Double, Double) = (0, 0, 0, 0)
    }

    static func outline(_ spPr: XNode?, _ w: Double, _ h: Double) -> Outline {
        if let c = spPr?.first("custGeom") { return custom(c, w, h) }
        let g = spPr?.first("prstGeom")
        var adjust: [String: Double] = [:]
        for d in g?.first("avLst")?.all("gd") ?? [] {
            if let n = d["name"], let f = d["fmla"], f.hasPrefix("val "), let v = Double(f.dropFirst(4)) { adjust[n] = v }
        }
        return preset(g?["prst"] ?? "rect", w, h, adjust)
    }

    private static func n(_ v: Double) -> String { HTML.n(v) }
    static func polygon(_ p: [(Double, Double)], close: Bool = true) -> String {
        p.enumerated().map { ($0.offset == 0 ? "M" : "L") + n($0.element.0) + " " + n($0.element.1) }.joined() + (close ? "Z" : "")
    }
    static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> String {
        "M\(n(cx - rx)) \(n(cy))A\(n(rx)) \(n(ry)) 0 1 1 \(n(cx + rx)) \(n(cy))A\(n(rx)) \(n(ry)) 0 1 1 \(n(cx - rx)) \(n(cy))Z"
    }
    /// Rectangle with a radius for each corner, clockwise from the top left.
    private static func rounded(_ w: Double, _ h: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> String {
        func arc(_ r: Double, _ x: Double, _ y: Double) -> String { r > 0 ? "A\(n(r)) \(n(r)) 0 0 1 \(n(x)) \(n(y))" : "" }
        return "M\(n(a)) 0L\(n(w - b)) 0\(arc(b, w, b))L\(n(w)) \(n(h - c))\(arc(c, w - c, h))L\(n(d)) \(n(h))\(arc(d, 0, h - d))L0 \(n(a))\(arc(a, a, 0))Z"
    }
    private static func star(_ points: Int, _ w: Double, _ h: Double, _ inner: Double) -> String {
        polygon((0..<(points * 2)).map { i in
            let r = i % 2 == 0 ? 0.5 : inner, a = Double(i) * .pi / Double(points) - .pi / 2
            return (w / 2 + w * r * cos(a), h / 2 + h * r * sin(a))
        })
    }
    /// Turns an outline drawn left to right into one for another direction.
    private static func turned(_ p: [(Double, Double)], _ w: Double, _ h: Double, _ direction: String) -> String {
        polygon(p.map { x, y in
            switch direction {
            case "left": return (w - x, y)
            case "down": return (y * w, x * h)
            case "up": return (y * w, h - x * h)
            default: return (x, y)
            }
        })
    }

    static func preset(_ name: String, _ w: Double, _ h: Double, _ adjust: [String: Double]) -> Outline {
        if let rare = rarePreset(name, w, h, adjust) { return rare }
        let s = min(w, h)
        func a(_ key: String, _ standard: Double) -> Double { (adjust[key] ?? standard) / 100_000 }
        switch name {
        case "line", "straightConnector1": return Outline(path: "M0 0L\(n(w)) \(n(h))", open: true)
        case "bentConnector2": return Outline(path: "M0 0L\(n(w)) 0L\(n(w)) \(n(h))", open: true)
        case "bentConnector3", "bentConnector4", "bentConnector5":
            let x = w * a("adj1", 50000)
            return Outline(path: "M0 0L\(n(x)) 0L\(n(x)) \(n(h))L\(n(w)) \(n(h))", open: true)
        case "curvedConnector2": return Outline(path: "M0 0Q\(n(w)) 0 \(n(w)) \(n(h))", open: true)
        case "curvedConnector3", "curvedConnector4", "curvedConnector5":
            let x = w * a("adj1", 50000)
            return Outline(path: "M0 0C\(n(x)) 0 \(n(x)) \(n(h)) \(n(w)) \(n(h))", open: true)
        case "ellipse", "flowChartConnector":
            return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2), inset: (w * 0.146, h * 0.146, w * 0.146, h * 0.146))
        case "roundRect", "flowChartAlternateProcess":
            let r = s * min(max(a("adj", 16667), 0), 0.5)
            return Outline(path: rounded(w, h, r, r, r, r), inset: (r * 0.29, r * 0.29, r * 0.29, r * 0.29))
        case "flowChartTerminator": let r = s / 2; return Outline(path: rounded(w, h, r, r, r, r), inset: (r * 0.29, r * 0.29, r * 0.29, r * 0.29))
        case "round1Rect": return Outline(path: rounded(w, h, 0, s * min(a("adj", 16667), 0.5), 0, 0))
        case "round2SameRect":
            let r = s * min(a("adj1", 16667), 0.5), q = s * min(a("adj2", 0), 0.5)
            return Outline(path: rounded(w, h, r, r, q, q))
        case "round2DiagRect":
            let r = s * min(a("adj1", 16667), 0.5), q = s * min(a("adj2", 0), 0.5)
            return Outline(path: rounded(w, h, r, q, r, q))
        case "snip1Rect": let c = s * min(a("adj", 16667), 0.5); return Outline(path: polygon([(0, 0), (w - c, 0), (w, c), (w, h), (0, h)]))
        case "snip2SameRect": let c = s * min(a("adj1", 16667), 0.5); return Outline(path: polygon([(c, 0), (w - c, 0), (w, c), (w, h), (0, h), (0, c)]))
        case "snip2DiagRect": let c = s * min(a("adj2", 16667), 0.5); return Outline(path: polygon([(0, 0), (w - c, 0), (w, c), (w, h), (c, h), (0, h - c)]))
        case "octagon", "bevel":
            let c = s * min(a("adj", name == "octagon" ? 29289 : 16667), 0.5)
            if name == "bevel" { return Outline(path: polygon([(0, 0), (w, 0), (w, h), (0, h)]) + polygon([(c, c), (w - c, c), (w - c, h - c), (c, h - c)]), inset: (c, c, c, c)) }
            return Outline(path: polygon([(c, 0), (w - c, 0), (w, c), (w, h - c), (w - c, h), (c, h), (0, h - c), (0, c)]), inset: (c / 2, c / 2, c / 2, c / 2))
        case "triangle", "flowChartExtract":
            let x = w * a("adj", 50000)
            return Outline(path: polygon([(x, 0), (w, h), (0, h)]), inset: (w * 0.25, h * 0.5, w * 0.25, 0))
        case "flowChartMerge": return Outline(path: polygon([(0, 0), (w, 0), (w / 2, h)]), inset: (w * 0.25, 0, w * 0.25, h * 0.5))
        case "rtTriangle": return Outline(path: polygon([(0, 0), (w, h), (0, h)]), inset: (w * 0.08, h * 0.58, w * 0.42, h * 0.08))
        case "diamond", "flowChartDecision": return Outline(path: polygon([(w / 2, 0), (w, h / 2), (w / 2, h), (0, h / 2)]), inset: (w / 4, h / 4, w / 4, h / 4))
        case "parallelogram", "flowChartInputOutput":
            let d = name == "parallelogram" ? s * a("adj", 25000) : w * 0.2
            return Outline(path: polygon([(d, 0), (w, 0), (w - d, h), (0, h)]), inset: (d * 0.6, 0, d * 0.6, 0))
        case "trapezoid": let d = s * a("adj", 25000); return Outline(path: polygon([(d, 0), (w - d, 0), (w, h), (0, h)]), inset: (d * 0.6, 0, d * 0.6, 0))
        case "flowChartManualOperation": return Outline(path: polygon([(0, 0), (w, 0), (w * 0.8, h), (w * 0.2, h)]), inset: (w * 0.2, 0, w * 0.2, 0))
        case "hexagon", "flowChartPreparation":
            let d = name == "hexagon" ? s * a("adj", 25000) : w * 0.2
            return Outline(path: polygon([(d, 0), (w - d, 0), (w, h / 2), (w - d, h), (d, h), (0, h / 2)]), inset: (d * 0.6, h * 0.08, d * 0.6, h * 0.08))
        case "pentagon": return Outline(path: polygon([(w / 2, 0), (w, h * 0.382), (w * 0.809, h), (w * 0.191, h), (0, h * 0.382)]), inset: (w * 0.19, h * 0.2, w * 0.19, 0))
        case "homePlate", "chevron":
            let d = min(s * a("adj", 50000), w)
            return Outline(path: polygon(name == "chevron" ? [(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h), (d, h / 2)] : [(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h)]), inset: (name == "chevron" ? d : 0, 0, d / 2, 0))
        case "rightArrow", "leftArrow", "notchedRightArrow", "stripedRightArrow":
            let t = h * (1 - min(a("adj1", 50000), 1)) / 2, d = min(s * a("adj2", 50000), w)
            var p = [(0, t), (w - d, t), (w - d, 0), (w, h / 2), (w - d, h), (w - d, h - t), (0, h - t)]
            if name == "notchedRightArrow" { p.append((d * (1 - 2 * t / h), h / 2)) }
            return Outline(path: turned(p, w, h, name == "leftArrow" ? "left" : "right"), inset: (name == "leftArrow" ? d / 2 : 0, t, name == "leftArrow" ? 0 : d / 2, t))
        case "upArrow", "downArrow":
            let t = (1 - min(a("adj1", 50000), 1)) / 2, d = min(s * a("adj2", 50000) / max(h, 1), 1)
            return Outline(path: turned([(0, t), (1 - d, t), (1 - d, 0), (1, 0.5), (1 - d, 1), (1 - d, 1 - t), (0, 1 - t)], w, h, name == "upArrow" ? "up" : "down"), inset: (w * t, 0, w * t, 0))
        case "leftRightArrow":
            let t = h * (1 - min(a("adj1", 50000), 1)) / 2, d = min(s * a("adj2", 50000), w / 2)
            return Outline(path: polygon([(0, h / 2), (d, 0), (d, t), (w - d, t), (w - d, 0), (w, h / 2), (w - d, h), (w - d, h - t), (d, h - t), (d, h)]), inset: (d / 2, t, d / 2, t))
        case "upDownArrow":
            let t = w * (1 - min(a("adj1", 50000), 1)) / 2, d = min(s * a("adj2", 50000), h / 2)
            return Outline(path: polygon([(w / 2, 0), (w, d), (w - t, d), (w - t, h - d), (w, h - d), (w / 2, h), (0, h - d), (t, h - d), (t, d), (0, d)]), inset: (t, d / 2, t, d / 2))
        case "plus", "mathPlus":
            let d = name == "mathPlus" ? s * 0.38 : s * a("adj", 25000)
            return Outline(path: polygon([(d, 0), (w - d, 0), (w - d, d), (w, d), (w, h - d), (w - d, h - d), (w - d, h), (d, h), (d, h - d), (0, h - d), (0, d), (d, d)]))
        case "mathMinus": return Outline(path: polygon([(w * 0.13, h * 0.38), (w * 0.87, h * 0.38), (w * 0.87, h * 0.62), (w * 0.13, h * 0.62)]))
        case "star4": return Outline(path: star(4, w, h, a("adj", 12500)))
        case "star5": return Outline(path: star(5, w, h, a("adj", 19098)), inset: (w * 0.3, h * 0.35, w * 0.3, h * 0.25))
        case "star6": return Outline(path: star(6, w, h, a("adj", 28868)), inset: (w * 0.2, h * 0.25, w * 0.2, h * 0.25))
        case "star7", "star8", "star10", "star12", "star16", "star24", "star32", "irregularSeal1", "irregularSeal2":
            let count = Int(name.dropFirst(4)) ?? 12
            return Outline(path: star(count, w, h, a("adj", 37500)), inset: (w * 0.2, h * 0.2, w * 0.2, h * 0.2))
        case "donut": let d = s * min(a("adj", 25000), 0.5); return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2) + ellipse(w / 2, h / 2, w / 2 - d, h / 2 - d))
        case "frame": let d = s * min(a("adj1", 12500), 0.5); return Outline(path: polygon([(0, 0), (w, 0), (w, h), (0, h)]) + polygon([(d, d), (w - d, d), (w - d, h - d), (d, h - d)]))
        case "corner": let x = s * a("adj2", 50000), y = s * a("adj1", 50000); return Outline(path: polygon([(0, 0), (x, 0), (x, h - y), (w, h - y), (w, h), (0, h)]))
        case "can", "flowChartMagneticDisk":
            let r = name == "can" ? s * a("adj", 25000) / 2 : h / 6
            return Outline(path: "M0 \(n(r))A\(n(w / 2)) \(n(r)) 0 0 1 \(n(w)) \(n(r))L\(n(w)) \(n(h - r))A\(n(w / 2)) \(n(r)) 0 0 1 0 \(n(h - r))ZM0 \(n(r))A\(n(w / 2)) \(n(r)) 0 0 0 \(n(w)) \(n(r))", inset: (0, 2 * r, 0, r / 2))
        case "cube": let d = s * a("adj", 25000); return Outline(path: polygon([(0, d), (d, 0), (w, 0), (w, h - d), (w - d, h), (0, h)]) + "M0 \(n(d))L\(n(w - d)) \(n(d))L\(n(w)) 0M\(n(w - d)) \(n(d))L\(n(w - d)) \(n(h))", inset: (0, d, d, 0))
        case "flowChartDocument": return Outline(path: "M0 0L\(n(w)) 0L\(n(w)) \(n(h * 0.8))C\(n(w / 2)) \(n(h * 0.8)) \(n(w / 2)) \(n(h * 1.1)) 0 \(n(h * 0.93))Z", inset: (0, 0, 0, h * 0.2))
        case "flowChartPredefinedProcess": return Outline(path: polygon([(0, 0), (w, 0), (w, h), (0, h)]) + "M\(n(w / 8)) 0L\(n(w / 8)) \(n(h))M\(n(w * 7 / 8)) 0L\(n(w * 7 / 8)) \(n(h))", inset: (w / 8, 0, w / 8, 0))
        case "flowChartDelay": return Outline(path: "M0 0L\(n(w / 2)) 0A\(n(w / 2)) \(n(h / 2)) 0 0 1 \(n(w / 2)) \(n(h))L0 \(n(h))Z", inset: (0, h * 0.146, w * 0.146, h * 0.146))
        case "heart":
            return Outline(path: "M\(n(w / 2)) \(n(h / 4))C\(n(w * 0.7)) \(n(-h / 3)) \(n(w * 1.45)) \(n(h / 4)) \(n(w / 2)) \(n(h))C\(n(-w * 0.45)) \(n(h / 4)) \(n(w * 0.3)) \(n(-h / 3)) \(n(w / 2)) \(n(h / 4))Z", inset: (w * 0.2, h * 0.25, w * 0.2, h * 0.33))
        case "cloud", "cloudCallout":
            func p(_ x: Double, _ y: Double) -> String { "\(n(x * w)) \(n(y * h))" }
            return Outline(path: "M\(p(0.1, 0.68))C\(p(-0.04, 0.62)) \(p(-0.02, 0.36)) \(p(0.1, 0.35))C\(p(0.08, 0.12)) \(p(0.28, 0.02)) \(p(0.36, 0.13))C\(p(0.42, -0.02)) \(p(0.6, -0.02)) \(p(0.64, 0.1))C\(p(0.76, -0.02)) \(p(0.92, 0.1)) \(p(0.89, 0.29))C\(p(1.03, 0.36)) \(p(1.02, 0.64)) \(p(0.9, 0.7))C\(p(0.9, 0.88)) \(p(0.74, 0.94)) \(p(0.67, 0.84))C\(p(0.6, 1.02)) \(p(0.42, 1.03)) \(p(0.37, 0.9))C\(p(0.26, 1)) \(p(0.08, 0.9)) \(p(0.1, 0.68))Z", inset: (w * 0.12, h * 0.17, w * 0.12, h * 0.17))
        case "wedgeRectCallout", "wedgeRoundRectCallout", "wedgeEllipseCallout":
            let tx = w / 2 + w * a("adj1", -20833), ty = h / 2 + h * a("adj2", 62500)
            if name == "wedgeEllipseCallout" {
                let angle = atan2((ty - h / 2) * w, (tx - w / 2) * h), one = angle - 0.19, two = angle + 0.19
                let p1 = (w / 2 + w / 2 * cos(one), h / 2 + h / 2 * sin(one)), p2 = (w / 2 + w / 2 * cos(two), h / 2 + h / 2 * sin(two))
                return Outline(path: "M\(n(p2.0)) \(n(p2.1))A\(n(w / 2)) \(n(h / 2)) 0 1 1 \(n(p1.0)) \(n(p1.1))L\(n(tx)) \(n(ty))Z", inset: (w * 0.146, h * 0.146, w * 0.146, h * 0.146))
            }
            let r = name == "wedgeRoundRectCallout" ? s * a("adj3", 16667) : 0
            let dx = tx - w / 2, dy = ty - h / 2
            // The tail leaves from the side it points at.
            var tail: [(Double, Double)]
            if abs(dy) * w >= abs(dx) * h {
                let x = dx < 0 ? w / 6 : w * 7 / 12, y = dy < 0 ? 0 : h
                tail = [(x, y), (tx, ty), (x + w / 4, y)]
            } else {
                let y = dy < 0 ? h / 6 : h * 7 / 12, x = dx < 0 ? 0 : w
                tail = [(x, y), (tx, ty), (x, y + h / 4)]
            }
            return Outline(path: rounded(w, h, r, r, r, r) + polygon(tail, close: false), inset: (r * 0.29, r * 0.29, r * 0.29, r * 0.29))
        case "arc", "chord", "pie", "blockArc":
            let start = (adjust["adj1"] ?? (name == "arc" ? 16_200_000 : 0)) / 60000 * .pi / 180
            let end = (adjust["adj2"] ?? (name == "arc" ? 0 : 16_200_000)) / 60000 * .pi / 180
            var sweep = end - start
            while sweep <= 0 { sweep += 2 * .pi }
            let p1 = (w / 2 + w / 2 * cos(start), h / 2 + h / 2 * sin(start)), p2 = (w / 2 + w / 2 * cos(end), h / 2 + h / 2 * sin(end))
            let arc = "M\(n(p1.0)) \(n(p1.1))A\(n(w / 2)) \(n(h / 2)) 0 \(sweep > .pi ? 1 : 0) 1 \(n(p2.0)) \(n(p2.1))"
            if name == "arc" { return Outline(path: arc, open: true) }
            if name == "blockArc" {
                let d = s * min(a("adj3", 25000), 0.5), q1 = (w / 2 + (w / 2 - d) * cos(start), h / 2 + (h / 2 - d) * sin(start)), q2 = (w / 2 + (w / 2 - d) * cos(end), h / 2 + (h / 2 - d) * sin(end))
                return Outline(path: arc + "L\(n(q2.0)) \(n(q2.1))A\(n(w / 2 - d)) \(n(h / 2 - d)) 0 \(sweep > .pi ? 1 : 0) 0 \(n(q1.0)) \(n(q1.1))Z")
            }
            return Outline(path: arc + (name == "pie" ? "L\(n(w / 2)) \(n(h / 2))Z" : "Z"))
        case "leftBracket", "rightBracket", "bracketPair":
            let r = min(s * a(name == "bracketPair" ? "adj" : "adj", name == "bracketPair" ? 16667 : 8333), h / 2)
            let x = name == "bracketPair" ? r : w
            let left = "M\(n(x)) 0Q0 0 0 \(n(r))L0 \(n(h - r))Q0 \(n(h)) \(n(x)) \(n(h))"
            let right = "M\(n(w - x)) 0Q\(n(w)) 0 \(n(w)) \(n(r))L\(n(w)) \(n(h - r))Q\(n(w)) \(n(h)) \(n(w - x)) \(n(h))"
            return Outline(path: name == "leftBracket" ? left : name == "rightBracket" ? right : left + right, open: true)
        case "leftBrace", "rightBrace", "bracePair":
            let r = min(s * a("adj1", 8333), h / 4), m = h * a("adj2", 50000), x = name == "bracePair" ? min(w / 4, r * 2) : w
            func brace(_ f: (Double) -> Double) -> String {
                "M\(n(f(x))) 0Q\(n(f(x / 2))) 0 \(n(f(x / 2))) \(n(r))L\(n(f(x / 2))) \(n(m - r))Q\(n(f(x / 2))) \(n(m)) \(n(f(0))) \(n(m))Q\(n(f(x / 2))) \(n(m)) \(n(f(x / 2))) \(n(m + r))L\(n(f(x / 2))) \(n(h - r))Q\(n(f(x / 2))) \(n(h)) \(n(f(x))) \(n(h))"
            }
            let left = brace { $0 }, right = brace { w - $0 }
            return Outline(path: name == "leftBrace" ? left : name == "rightBrace" ? right : left + right, open: true)
        default: return Outline(path: polygon([(0, 0), (w, 0), (w, h), (0, h)]))
        }
    }

    // MARK: Free-form shapes

    private static func custom(_ g: XNode, _ w: Double, _ h: Double) -> Outline {
        // Guides are formulas over the size of the shape in EMU.
        let ew = w * 12700, eh = h * 12700
        var v: [String: Double] = ["w": ew, "h": eh, "l": 0, "t": 0, "r": ew, "b": eh, "hc": ew / 2, "vc": eh / 2, "ss": min(ew, eh), "ls": max(ew, eh),
                                   "cd2": 10_800_000, "cd4": 5_400_000, "cd8": 2_700_000, "3cd4": 16_200_000, "3cd8": 8_100_000, "5cd8": 13_500_000, "7cd8": 18_900_000]
        for k in [2, 3, 4, 5, 6, 8, 10, 12, 16, 32] { v["wd\(k)"] = ew / Double(k); v["hd\(k)"] = eh / Double(k); v["ssd\(k)"] = min(ew, eh) / Double(k) }
        func value(_ s: String?) -> Double {
            guard let s else { return 0 }
            let r = v[s] ?? Double(s) ?? 0
            return r.isFinite ? r : 0
        }
        for d in (g.first("avLst")?.all("gd") ?? []) + (g.first("gdLst")?.all("gd") ?? []) {
            guard let name = d["name"], let f = d["fmla"]?.split(separator: " ").map(String.init), let op = f.first else { continue }
            let x = value(f.count > 1 ? f[1] : nil), y = value(f.count > 2 ? f[2] : nil), z = value(f.count > 3 ? f[3] : nil)
            let radians = Double.pi / 10_800_000
            let result: Double = switch op {
            case "*/": z == 0 ? 0 : x * y / z
            case "+-": x + y - z
            case "+/": z == 0 ? 0 : (x + y) / z
            case "?:": x > 0 ? y : z
            case "abs": abs(x)
            case "at2": atan2(y, x) / radians
            case "cat2": x * cos(atan2(z, y))
            case "sat2": x * sin(atan2(z, y))
            case "cos": x * cos(y * radians)
            case "sin": x * sin(y * radians)
            case "tan": x * tan(y * radians)
            case "max": max(x, y)
            case "min": min(x, y)
            case "mod": (x * x + y * y + z * z).squareRoot()
            case "pin": y < x ? x : y > z ? z : y
            case "sqrt": max(x, 0).squareRoot()
            default: x
            }
            v[name] = result.isFinite ? result : 0
        }
        var out = "", filled = false
        for p in g.first("pathLst")?.all("path") ?? [] {
            let pw = p.double("w") ?? 0, ph = p.double("h") ?? 0
            let kx = pw > 0 ? w / pw : 1 / 12700, ky = ph > 0 ? h / ph : 1 / 12700
            var current = (0.0, 0.0)
            func point(_ q: XNode) -> (Double, Double) { (value(q["x"]) * kx, value(q["y"]) * ky) }
            func text(_ q: (Double, Double)) -> String { n(q.0) + " " + n(q.1) }
            if p["fill"] != "none" { filled = true }
            for c in p.elements {
                let points = c.all("pt").map(point)
                switch c.name {
                case "moveTo": if let q = points.first { out += "M" + text(q); current = q }
                case "lnTo": if let q = points.first { out += "L" + text(q); current = q }
                case "cubicBezTo": if points.count >= 3 { out += "C" + points[..<3].map(text).joined(separator: " "); current = points[2] }
                case "quadBezTo": if points.count >= 2 { out += "Q" + points[..<2].map(text).joined(separator: " "); current = points[1] }
                case "arcTo":
                    let rx = value(c["wR"]) * kx, ry = value(c["hR"]) * ky, start = value(c["stAng"]) / 10_800_000 * .pi, sweep = min(max(value(c["swAng"]) / 10_800_000 * .pi, -2 * .pi), 2 * .pi)
                    let center = (current.0 - rx * cos(start), current.1 - ry * sin(start))
                    // SVG can't draw a full turn in one arc.
                    for part in 1...2 {
                        let end = start + sweep * Double(part) / 2
                        current = (center.0 + rx * cos(end), center.1 + ry * sin(end))
                        out += "A\(n(rx)) \(n(ry)) 0 0 \(sweep > 0 ? 1 : 0) \(text(current))"
                    }
                case "close": out += "Z"
                default: break
                }
            }
        }
        return Outline(path: out, open: !filled)
    }
}
