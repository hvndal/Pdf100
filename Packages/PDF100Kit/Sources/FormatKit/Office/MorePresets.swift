import Foundation

/// The less common preset shapes, drawn in a unit square or with their own proportions.
extension Geometry {
    static func rarePreset(_ name: String, _ w: Double, _ h: Double, _ adjust: [String: Double]) -> Outline? {
        let s = min(w, h)
        func a(_ key: String, _ standard: Double) -> Double { min(max((adjust[key] ?? standard) / 100_000, -5), 5) }
        /// Scales a path written for a 100 by 100 square. Letters are commands, arcs have radii in the same units.
        func unit(_ path: String) -> String {
            var out = "", command: Character = "M", index = 0
            for token in path.split(separator: " ") {
                if let c = token.first, c.isLetter { command = c; index = 0; out.append(c); continue }
                guard let v = Double(token) else { continue }
                let scale: Double = switch command {
                case "A": [w, h, 0, 0, 0, w, h][index % 7]
                case "H": w
                case "V": h
                default: index % 2 == 0 ? w : h
                }
                out += (index > 0 ? " " : "") + HTML.n(scale == 0 ? v : v * scale / 100)
                index += 1
            }
            return out
        }
        func regular(_ sides: Int, _ turn: Double = 0) -> String { polygon((0..<sides).map { i in let t = (Double(i) + turn) * 2 * .pi / Double(sides) - .pi / 2; return (w / 2 + w / 2 * cos(t), h / 2 + h / 2 * sin(t)) }) }
        let round = (w * 0.146, h * 0.146, w * 0.146, h * 0.146)

        switch name {
        case "sun":
            let r = 0.5 - min(max(a("adj", 25000), 0.125), 0.46875)
            var path = ellipse(w / 2, h / 2, w * r, h * r)
            for i in 0..<8 {
                let t = Double(i) * .pi / 4, near = r + 0.44 * (0.5 - r), width = 0.72 * (0.5 - r)
                func p(_ d: Double, _ side: Double) -> (Double, Double) { (w * (0.5 + d * cos(t) - side * sin(t)), h * (0.5 + d * sin(t) + side * cos(t))) }
                path += polygon([p(0.5, 0), p(near, width / 2), p(near, -width / 2)])
            }
            return Outline(path: path, inset: (w * (0.5 - r * 0.7), h * (0.5 - r * 0.7), w * (0.5 - r * 0.7), h * (0.5 - r * 0.7)))
        case "moon":
            let d = min(max(a("adj", 50000), 0.01), 0.875)
            return Outline(path: unit("M 100 0 A 100 50 0 0 0 100 100 A \(100 * (1 - d)) 55 0 0 1 100 0 Z"), inset: (w * 0.25, h * 0.2, w * 0.35, h * 0.2))
        case "lightningBolt": return Outline(path: unit("M 39 0 L 59 28 L 51 31 L 77 56 L 69 59 L 100 100 L 47 71 L 57 66 L 23 45 L 36 38 L 0 18 Z"))
        case "smileyFace":
            let bend = 80.5 + (a("adj", 4653) * 100 * 2)
            return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2) + ellipse(w * 0.34, h * 0.35, w * 0.052, h * 0.052) + ellipse(w * 0.66, h * 0.35, w * 0.052, h * 0.052) + unit("M 23 \(76 - (bend - 80.5) / 2) Q 50 \(bend + 6) 77 \(76 - (bend - 80.5) / 2) Q 50 \(bend + 7) 23 \(76 - (bend - 80.5) / 2) Z"), inset: round)
        case "foldedCorner":
            let d = s * min(a("adj", 16667), 0.5)
            return Outline(path: polygon([(0, 0), (w, 0), (w, h - d), (w - d, h), (0, h)]) + polygon([(w - d, h), (w - d * 0.8, h - d * 0.8), (w, h - d)], close: false), inset: (0, 0, 0, d))
        case "noSmoking":
            let d = s * min(a("adj", 18750), 0.5), rx = w / 2 - d, ry = h / 2 - d, k = 0.7071, t = d * 0.7071 / 2
            return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2) + "M\(HTML.n(w / 2 - rx * k + t)) \(HTML.n(h / 2 - ry * k - t))A\(HTML.n(rx)) \(HTML.n(ry)) 0 0 1 \(HTML.n(w / 2 + rx * k + t)) \(HTML.n(h / 2 + ry * k - t))ZM\(HTML.n(w / 2 + rx * k - t)) \(HTML.n(h / 2 + ry * k + t))A\(HTML.n(rx)) \(HTML.n(ry)) 0 0 1 \(HTML.n(w / 2 - rx * k - t)) \(HTML.n(h / 2 - ry * k + t))Z", inset: round)
        case "teardrop":
            let k = 50 + 50 * a("adj", 100_000)
            return Outline(path: unit("M 0 50 A 50 50 0 0 1 50 0 Q \(25 + k / 2) 0 \(k) \(100 - k) Q 100 \(75 - k / 2) 100 50 A 50 50 0 0 1 50 100 A 50 50 0 0 1 0 50 Z"), inset: round)
        case "heptagon": return Outline(path: regular(7), inset: round)
        case "decagon": return Outline(path: regular(10, 0.5), inset: round)
        case "dodecagon": return Outline(path: regular(12, 0.5), inset: round)
        case "diagStripe": let d = a("adj", 50000) * 100; return Outline(path: unit("M 0 \(d) L \(d) 0 L 100 0 L 0 100 Z"))
        case "halfFrame":
            let x = s * a("adj2", 33333), y = s * a("adj1", 33333)
            return Outline(path: polygon([(0, 0), (w, 0), (w - y * w / h, y), (x, y), (x, h - x * h / w), (0, h)]))
        case "quadArrow":
            let t = s * a("adj1", 22500) / 2, b = s * a("adj2", 22500), d = s * a("adj3", 22500), x = w / 2, y = h / 2
            return Outline(path: polygon([(0, y), (d, y - b), (d, y - t), (x - t, y - t), (x - t, d), (x - b, d), (x, 0), (x + b, d), (x + t, d), (x + t, y - t), (w - d, y - t), (w - d, y - b), (w, y), (w - d, y + b), (w - d, y + t), (x + t, y + t), (x + t, h - d), (x + b, h - d), (x, h), (x - b, h - d), (x - t, h - d), (x - t, y + t), (d, y + t), (d, y + b)]))
        case "leftRightUpArrow":
            let t = s * a("adj1", 25000) / 2, b = s * a("adj2", 25000), d = s * a("adj3", 25000), x = w / 2, y = h - b
            return Outline(path: polygon([(0, y), (d, y - b), (d, y - t), (x - t, y - t), (x - t, d), (x - b, d), (x, 0), (x + b, d), (x + t, d), (x + t, y - t), (w - d, y - t), (w - d, y - b), (w, y), (w - d, h), (w - d, y + t), (d, y + t), (d, h)]))
        case "leftUpArrow":
            let t = s * a("adj1", 25000) / 2, b = s * a("adj2", 25000), d = s * a("adj3", 25000), x = w - b, y = h - b
            return Outline(path: polygon([(0, y), (d, y - b), (d, y - t), (x - t, y - t), (x - t, d), (x - b, d), (x, 0), (w, d), (x + t, d), (x + t, y + t), (d, y + t), (d, h)]))
        case "bentUpArrow":
            let t = s * a("adj1", 25000), b = s * a("adj2", 25000), d = s * a("adj3", 25000), x = w - b
            return Outline(path: polygon([(0, h - t), (x - t / 2, h - t), (x - t / 2, d), (x - b, d), (x, 0), (w, d), (x + t / 2, d), (x + t / 2, h), (0, h)]))
        case "bentArrow":
            let t = s * a("adj1", 25000), b = s * a("adj2", 25000), d = s * a("adj3", 25000), r = max(min(s * a("adj4", 43750), h - (b - t / 2)), t), y = b - t / 2, q = r - t, v = HTML.n
            return Outline(path: "M0 \(v(h))V\(v(y + r))A\(v(r)) \(v(r)) 0 0 1 \(v(r)) \(v(y))H\(v(w - d))V0L\(v(w)) \(v(b))L\(v(w - d)) \(v(2 * b))V\(v(y + t))H\(v(r))A\(v(q)) \(v(q)) 0 0 0 \(v(t)) \(v(y + r))V\(v(h))Z")
        case "uturnArrow":
            let t = s * a("adj1", 25000), b = s * a("adj2", 25000), d = s * a("adj3", 25000), end = h * a("adj5", 75000), right = w - b + t / 2, r = min(max(s * a("adj4", 43750), t), right / 2), q = r - t, v = HTML.n
            return Outline(path: "M0 \(v(h))V\(v(r))A\(v(r)) \(v(r)) 0 0 1 \(v(r)) 0H\(v(right - r))A\(v(r)) \(v(r)) 0 0 1 \(v(right)) \(v(r))V\(v(end - d))H\(v(w))L\(v(w - b)) \(v(end))L\(v(w - 2 * b)) \(v(end - d))H\(v(right - t))V\(v(r))A\(v(q)) \(v(q)) 0 0 0 \(v(right - r)) \(v(t))H\(v(r))A\(v(q)) \(v(q)) 0 0 0 \(v(t)) \(v(r))V\(v(h))Z")
        case "curvedRightArrow": return Outline(path: unit("M 0 38 A 100 38 0 0 1 100 0 V 25 A 100 38 0 0 0 0 50 M 0 38 A 100 38 0 0 0 75 74 V 62 L 100 87 L 75 100 V 98 A 100 38 0 0 1 0 62 Z"))
        case "curvedLeftArrow": return Outline(path: unit("M 100 38 A 100 38 0 0 0 0 0 V 25 A 100 38 0 0 1 100 50 M 100 38 A 100 38 0 0 1 25 74 V 62 L 0 87 L 25 100 V 98 A 100 38 0 0 0 100 62 Z"))
        case "curvedDownArrow": return Outline(path: unit("M 38 0 A 38 100 0 0 0 0 100 H 25 A 38 100 0 0 1 50 0 M 38 0 A 38 100 0 0 1 74 75 H 62 L 87 100 L 100 75 H 98 A 38 100 0 0 0 62 0 Z"))
        case "curvedUpArrow": return Outline(path: unit("M 38 100 A 38 100 0 0 1 0 0 H 25 A 38 100 0 0 0 50 100 M 38 100 A 38 100 0 0 0 74 25 H 62 L 87 0 L 100 25 H 98 A 38 100 0 0 1 62 100 Z"))
        case "circularArrow", "leftCircularArrow":
            let path = unit("M 6 50 A 44 44 0 0 1 88 34 L 97 30 L 86 58 L 64 44 L 75 39 A 30 30 0 0 0 20 50 Z")
            return Outline(path: path)
        case "wave", "doubleWave":
            let d = min(max(a("adj1", name == "wave" ? 12500 : 6250), 0), 0.2) * 100, low = 100 - d, x = d * 10 / 3
            let top = name == "wave" ? "M 0 \(d) C 33 \(d - x) 67 \(d + x) 100 \(d)" : "M 0 \(d) C 17 \(d - x) 33 \(d + x) 50 \(d) C 67 \(d - x) 83 \(d + x) 100 \(d)"
            let bottom = name == "wave" ? "L 100 \(low) C 67 \(low + x) 33 \(low - x) 0 \(low) Z" : "L 100 \(low) C 83 \(low + x) 67 \(low - x) 50 \(low) C 33 \(low + x) 17 \(low - x) 0 \(low) Z"
            return Outline(path: unit(top + " " + bottom), inset: (0, h * d / 50, 0, h * d / 50))
        case "ribbon", "ribbon2", "ellipseRibbon", "ellipseRibbon2", "leftRightRibbon":
            let up = name.hasSuffix("2"), side = 50 * (1 - min(max(a("adj2", 50000), 0.25), 0.75)), d = min(max(a("adj1", 16667), 0), 0.33333) * 100
            func y(_ v: Double) -> Double { up ? 100 - v : v }
            let path = "M 0 \(y(d)) L \(side) \(y(d)) L \(side) \(y(0)) L \(100 - side) \(y(0)) L \(100 - side) \(y(d)) L 100 \(y(d)) L 90 \(y((100 + d) / 2)) L 100 \(y(100)) L \(100 - side - 8) \(y(100)) L \(100 - side - 8) \(y(100 - d)) L \(side + 8) \(y(100 - d)) L \(side + 8) \(y(100)) L 0 \(y(100)) L 10 \(y((100 + d) / 2)) Z"
            return Outline(path: unit(path), inset: (w * side / 100, up ? h * d / 100 : 0, w * side / 100, up ? 0 : h * d / 100))
        case "horizontalScroll": return Outline(path: unit("M 0 19 A 6 6 0 0 1 6 13 H 88 V 6 A 6 6 0 0 1 100 6 V 81 A 6 6 0 0 1 94 87 H 12 V 94 A 6 6 0 0 1 0 94 Z M 12 87 V 19 A 6 6 0 0 1 0 19"), inset: (w * 0.12, h * 0.13, 0, h * 0.13))
        case "verticalScroll": return Outline(path: unit("M 19 0 A 6 6 0 0 0 13 6 V 88 H 6 A 6 6 0 0 0 6 100 H 81 A 6 6 0 0 0 87 94 V 12 H 94 A 6 6 0 0 0 94 0 Z M 87 12 H 19 A 6 6 0 0 0 19 0"), inset: (w * 0.13, h * 0.12, w * 0.13, 0))
        case "mathMultiply": return Outline(path: unit("M 31 17 L 50 36 L 69 17 L 83 31 L 64 50 L 83 69 L 69 83 L 50 64 L 31 83 L 17 69 L 36 50 L 17 31 Z"))
        case "mathDivide": return Outline(path: unit("M 13 38 H 87 V 62 H 13 Z") + ellipse(w / 2, h * 0.21, s * 0.12, s * 0.12) + ellipse(w / 2, h * 0.79, s * 0.12, s * 0.12))
        case "mathEqual": return Outline(path: unit("M 13 20 H 87 V 44 H 13 Z M 13 56 H 87 V 80 H 13 Z"))
        case "mathNotEqual": return Outline(path: unit("M 13 20 H 49 L 57 0 L 74 7 L 69 20 H 87 V 44 H 60 L 55 56 H 87 V 80 H 46 L 38 100 L 21 93 L 26 80 H 13 V 56 H 36 L 40 44 H 13 Z"))
        case "flowChartOr": return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2) + unit("M 50 0 V 100 M 0 50 H 100"), inset: round)
        case "flowChartSummingJunction": return Outline(path: ellipse(w / 2, h / 2, w / 2, h / 2) + unit("M 14.6 14.6 L 85.4 85.4 M 85.4 14.6 L 14.6 85.4"), inset: round)
        case "flowChartCollate": return Outline(path: unit("M 0 0 H 100 L 50 50 L 100 100 H 0 L 50 50 Z"))
        case "flowChartSort": return Outline(path: unit("M 0 50 L 50 0 L 100 50 L 50 100 Z M 0 50 H 100"), inset: (w / 4, h / 4, w / 4, h / 4))
        case "flowChartMultidocument": return Outline(path: unit("M 0 17 H 86 V 84 C 43 84 43 108 0 97 Z M 7 17 V 8 H 93 V 77 H 86 M 14 8 V 0 H 100 V 68 H 93"), inset: (0, h * 0.17, w * 0.14, h * 0.17))
        case "flowChartInternalStorage": return Outline(path: unit("M 0 0 H 100 V 100 H 0 Z M 12.5 0 V 100 M 0 12.5 H 100"), inset: (w / 8, h / 8, 0, 0))
        case "flowChartOffpageConnector": return Outline(path: unit("M 0 0 H 100 V 80 L 50 100 L 0 80 Z"), inset: (0, 0, 0, h * 0.2))
        case "flowChartPunchedCard": return Outline(path: unit("M 0 20 L 20 0 H 100 V 100 H 0 Z"), inset: (0, h * 0.2, 0, 0))
        case "flowChartPunchedTape": return Outline(path: unit("M 0 10 C 17 23 33 23 50 10 C 67 -3 83 -3 100 10 V 90 C 83 77 67 77 50 90 C 33 103 17 103 0 90 Z"), inset: (0, h * 0.2, 0, h * 0.2))
        case "flowChartOnlineStorage", "flowChartOfflineStorage": return Outline(path: name == "flowChartOnlineStorage" ? unit("M 16.7 0 H 100 A 16.7 50 0 0 0 100 100 H 16.7 A 16.7 50 0 0 1 16.7 0 Z") : unit("M 0 0 H 100 L 50 100 Z M 40 80 H 60"), inset: (w / 6, 0, w / 6, 0))
        case "flowChartMagneticDrum": return Outline(path: unit("M 16.7 0 H 83.3 A 16.7 50 0 0 1 83.3 100 H 16.7 A 16.7 50 0 0 1 16.7 0 Z M 83.3 0 A 16.7 50 0 0 0 83.3 100"), inset: (w / 6, 0, w / 3, 0))
        case "flowChartMagneticTape": return Outline(path: unit("M 50 100 A 50 50 0 1 1 85 86 H 100 V 100 Z"), inset: round)
        case "flowChartDisplay": return Outline(path: unit("M 0 50 L 16.7 0 H 83.3 A 16.7 50 0 0 1 83.3 100 H 16.7 Z"), inset: (w / 6, 0, w / 6, 0))
        case "flowChartManualInput": return Outline(path: unit("M 0 20 L 100 0 V 100 H 0 Z"), inset: (0, h * 0.2, 0, 0))
        case "flowChartProcess": return Outline(path: unit("M 0 0 H 100 V 100 H 0 Z"))
        case "plaque":
            let r = s * min(a("adj", 16667), 0.5), v = HTML.n
            return Outline(path: "M0 \(v(r))A\(v(r)) \(v(r)) 0 0 0 \(v(r)) 0H\(v(w - r))A\(v(r)) \(v(r)) 0 0 0 \(v(w)) \(v(r))V\(v(h - r))A\(v(r)) \(v(r)) 0 0 0 \(v(w - r)) \(v(h))H\(v(r))A\(v(r)) \(v(r)) 0 0 0 0 \(v(h - r))Z", inset: (r * 0.7, r * 0.7, r * 0.7, r * 0.7))
        case "gear6", "gear9":
            let teeth = name == "gear6" ? 6 : 9, step = 2 * Double.pi / Double(teeth)
            let points = (0..<teeth).flatMap { i -> [(Double, Double)] in
                let t = Double(i) * step - .pi / 2
                return [(0.37, -0.32), (0.5, -0.17), (0.5, 0.17), (0.37, 0.32)].map { r, o in (w * (0.5 + r * cos(t + o * step)), h * (0.5 + r * sin(t + o * step))) }
            }
            return Outline(path: polygon(points), inset: (w * 0.22, h * 0.22, w * 0.22, h * 0.22))
        case "funnel": return Outline(path: unit("M 0 25 A 50 25 0 0 1 100 25 L 62 82 V 92 A 12 8 0 0 1 38 92 V 82 Z M 6 25 A 44 19 0 0 0 94 25 A 44 19 0 0 0 6 25 Z"))
        case "swooshArrow": return Outline(path: unit("M 0 100 Q 25 25 83 17 L 80 0 L 100 25 L 87 58 L 84 42 Q 38 42 0 100 Z"))
        case "chartPlus": return Outline(path: unit("M 50 0 V 100 M 0 50 H 100"), open: true)
        case "chartX": return Outline(path: unit("M 0 0 L 100 100 M 100 0 L 0 100"), open: true)
        case "lineInv": return Outline(path: unit("M 0 100 L 100 0"), open: true)
        case "nonIsoscelesTrapezoid":
            let l = s * a("adj1", 25000), r = s * a("adj2", 25000)
            return Outline(path: polygon([(l, 0), (w - r, 0), (w, h), (0, h)]), inset: (l * 0.6, 0, r * 0.6, 0))
        case "snipRoundRect": let r = s * a("adj1", 16667), v = HTML.n; return Outline(path: "M0 \(v(h))V\(v(r))A\(v(r)) \(v(r)) 0 0 1 \(v(r)) 0H\(v(w - r))L\(v(w)) \(v(r))V\(v(h))Z")
        case "pie", "pieWedge": return name == "pieWedge" ? Outline(path: unit("M 0 100 A 100 100 0 0 1 100 0 V 100 Z"), inset: (w * 0.29, h * 0.29, 0, 0)) : nil
        case "borderCallout1", "callout1", "accentCallout1", "accentBorderCallout1", "borderCallout2", "callout2", "accentCallout2", "accentBorderCallout2", "borderCallout3", "callout3", "accentCallout3", "accentBorderCallout3":
            let count = name.last.flatMap { $0.wholeNumberValue } ?? 1
            let standard: [Double] = count == 1 ? [18750, -8333, 112_500, -38333] : count == 2 ? [18750, -8333, 18750, -16667, 112_500, -46667] : [18750, -8333, 18750, -16667, 100_000, -16667, 112_963, -8333]
            let line = (0...count).map { i in (w * a("adj\(i * 2 + 2)", standard[i * 2 + 1]), h * a("adj\(i * 2 + 1)", standard[i * 2])) }
            var path = polygon([(0, 0), (w, 0), (w, h), (0, h)]) + polygon(line, close: false)
            if name.hasPrefix("accent") { path += polygon([(line[0].0, 0), (line[0].0, h)], close: false) }
            return Outline(path: path)
        case "wedgeRRectCallout": return preset("wedgeRoundRectCallout", w, h, adjust)
        case "rightArrowCallout", "leftArrowCallout", "upArrowCallout", "downArrowCallout":
            let turned = name.hasPrefix("up") || name.hasPrefix("down"), length = turned ? h : w, across = turned ? w : h
            let t = s * a("adj1", 25000) / 2, b = s * a("adj2", 25000), d = s * a("adj3", 25000), box = length * a("adj4", 64977), m = across / 2
            let points = [(0, 0), (box, 0), (box, m - t), (length - d, m - t), (length - d, m - b), (length, m), (length - d, m + b), (length - d, m + t), (box, m + t), (box, across), (0, across)].map { (x: Double, y: Double) -> (Double, Double) in
                switch name { case "leftArrowCallout": return (w - x, y); case "downArrowCallout": return (y, x); case "upArrowCallout": return (y, h - x); default: return (x, y) }
            }
            let rest = length - box
            return Outline(path: polygon(points), inset: (name.hasPrefix("left") ? rest : 0, name.hasPrefix("up") ? rest : 0, name.hasPrefix("right") ? rest : 0, name.hasPrefix("down") ? rest : 0))
        case "leftRightArrowCallout":
            let t = s * a("adj1", 25000) / 2, b = s * a("adj2", 25000), d = s * a("adj3", 25000), box = w * a("adj4", 48123) / 2, m = h / 2, c = w / 2
            return Outline(path: polygon([(0, m), (d, m - b), (d, m - t), (c - box, m - t), (c - box, 0), (c + box, 0), (c + box, m - t), (w - d, m - t), (w - d, m - b), (w, m), (w - d, m + b), (w - d, m + t), (c + box, m + t), (c + box, h), (c - box, h), (c - box, m + t), (d, m + t), (d, m + b)]), inset: (c - box, 0, c - box, 0))
        case "actionButtonForwardNext", "actionButtonBackPrevious", "actionButtonHome", "actionButtonBlank", "actionButtonBeginning", "actionButtonEnd", "actionButtonReturn", "actionButtonInformation", "actionButtonHelp", "actionButtonDocument", "actionButtonSound", "actionButtonMovie":
            let edge = polygon([(0, 0), (w, 0), (w, h), (0, h)]), x = w / 2, y = h / 2, r = s * 0.375
            let sign: String = switch name {
            case "actionButtonForwardNext": polygon([(x - r, y - r), (x + r, y), (x - r, y + r)])
            case "actionButtonBackPrevious": polygon([(x + r, y - r), (x - r, y), (x + r, y + r)])
            case "actionButtonBeginning": polygon([(x + r, y - r), (x - r * 0.5, y), (x + r, y + r)]) + polygon([(x - r, y - r), (x - r * 0.7, y - r), (x - r * 0.7, y + r), (x - r, y + r)])
            case "actionButtonEnd": polygon([(x - r, y - r), (x + r * 0.5, y), (x - r, y + r)]) + polygon([(x + r, y - r), (x + r * 0.7, y - r), (x + r * 0.7, y + r), (x + r, y + r)])
            case "actionButtonHome": polygon([(x, y - r), (x + r, y), (x + r * 0.7, y), (x + r * 0.7, y + r), (x - r * 0.7, y + r), (x - r * 0.7, y), (x - r, y)])
            case "actionButtonDocument": polygon([(x - r * 0.7, y - r), (x + r * 0.3, y - r), (x + r * 0.7, y - r * 0.6), (x + r * 0.7, y + r), (x - r * 0.7, y + r)])
            case "actionButtonBlank": ""
            default: ellipse(x, y, r, r)
            }
            return Outline(path: edge + sign)
        default: return nil
        }
    }
}
