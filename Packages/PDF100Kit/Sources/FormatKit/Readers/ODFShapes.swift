import Foundation

/// Outlines of OpenDocument shapes.
enum ODFOutline {
    /// The points of a drawing, scaled from its own view box to points on the page.
    struct Fit {
        var x = 0.0, y = 0.0, kx = 1.0, ky = 1.0
        init(_ box: String?, _ w: Double, _ h: Double) {
            let v = (box ?? "").split { $0 == " " || $0 == "," }.compactMap { Double($0) }
            guard v.count == 4 else { return }
            x = v[0]; y = v[1]; kx = v[2] != 0 ? w / v[2] : 1; ky = v[3] != 0 ? h / v[3] : 1
        }
    }

    static func points(_ list: String, _ f: Fit, close: Bool) -> String {
        let v = list.split { $0 == " " || $0 == "," }.compactMap { Double($0) }
        guard v.count > 3 else { return "" }
        return stride(from: 0, to: v.count - 1, by: 2).map { ($0 == 0 ? "M" : "L") + HTML.n((v[$0] - f.x) * f.kx) + " " + HTML.n((v[$0 + 1] - f.y) * f.ky) }.joined() + (close ? "Z" : "")
    }

    /// An SVG path with every coordinate made absolute and scaled.
    static func path(_ d: String, _ f: Fit) -> String {
        var out = "", x = 0.0, y = 0.0, startX = 0.0, startY = 0.0, command: UInt8 = 0
        let u = Array(d.utf8)
        var i = 0
        func number() -> Double? {
            while i < u.count, [32, 44, 10, 13, 9].contains(u[i]) { i += 1 }
            let from = i
            if i < u.count, u[i] == 43 || u[i] == 45 { i += 1 }
            var dot = false
            while i < u.count {
                if u[i] == 46, !dot { dot = true; i += 1 } else if (48...57).contains(u[i]) { i += 1 } else if u[i] | 32 == 101, i > from, i + 1 < u.count, (48...57).contains(u[i + 1]) || (u[i + 1] == 45 && i + 2 < u.count) { i += 2 } else { break }
            }
            return i > from ? Double(String(decoding: u[from..<i], as: UTF8.self)) : nil
        }
        func p(_ a: Double, _ b: Double) -> String { HTML.n((a - f.x) * f.kx) + " " + HTML.n((b - f.y) * f.ky) }
        let counts: [UInt8: Int] = [109: 2, 108: 2, 104: 1, 118: 1, 99: 6, 115: 4, 113: 4, 116: 2, 97: 7]
        while i < u.count, out.utf8.count < 8 << 20 {
            if [32, 44, 10, 13, 9].contains(u[i]) { i += 1; continue }
            if (65...90).contains(u[i]) || (97...122).contains(u[i]) { command = u[i]; i += 1; if command | 32 == 122 { out += "Z"; x = startX; y = startY }; if command | 32 == 122 { continue } }
            guard let n = counts[command | 32] else { break }
            var v: [Double] = []
            for _ in 0..<n { guard let k = number(), k.isFinite else { return out }; v.append(k) }
            let relative = command >= 97, dx = relative ? x : 0, dy = relative ? y : 0
            switch command | 32 {
            case 104: x = v[0] + dx; out += "L" + p(x, y)
            case 118: y = v[0] + dy; out += "L" + p(x, y)
            case 97:
                x = v[5] + dx; y = v[6] + dy
                out += "A\(HTML.n(abs(v[0] * f.kx))) \(HTML.n(abs(v[1] * f.ky))) \(HTML.n(v[2])) \(v[3] != 0 ? 1 : 0) \((v[4] != 0) != (f.kx * f.ky < 0) ? 1 : 0) \(p(x, y))"
            default:
                let points = stride(from: 0, to: n, by: 2).map { p(v[$0] + dx, v[$0 + 1] + dy) }
                x = v[n - 2] + dx; y = v[n - 1] + dy
                out += String(UnicodeScalar(command & 0xDF)) + points.joined(separator: " ")
                if command | 32 == 109 { startX = x; startY = y; command = relative ? 108 : 76 }
            }
        }
        return out
    }

    /// A custom shape: a path whose numbers come from formulas and adjustable values.
    static func custom(_ g: XNode, _ w: Double, _ h: Double) -> Geometry.Outline {
        let type = g["draw:type"] ?? "rectangle"
        let plain = Geometry.Outline(path: "M0 0H\(HTML.n(w))V\(HTML.n(h))H0Z")
        if ["rectangle", "ooxml-rect", "mso-spt202"].contains(type) { return plain }
        guard let source = g["drawooo:enhanced-path"], !source.isEmpty else {
            return type == "ellipse" ? Geometry.preset("ellipse", w, h, [:]) : plain
        }
        // Logical sizes are in hundredths of a millimeter.
        let logW = w * 2540 / 72, logH = h * 2540 / 72
        var box = (g["svg:viewBox"] ?? "0 0 21600 21600").split(separator: " ").compactMap { Double($0) }
        if box.count != 4 { box = [0, 0, 21600, 21600] }
        if box[2] == 0 || box[3] == 0 { box = [0, 0, logW, logH] }
        // Freeforms from Office count in a grid of their own.
        if let own = g["drawooo:sub-view-size"]?.split(separator: " ").compactMap({ Double($0) }), own.count > 1, own[0] > 0, own[1] > 0 { box = [0, 0, own[0], own[1]] }
        let modifiers = (g["draw:modifiers"] ?? "").split(separator: " ").map { Double($0) ?? 0 }
        var formulas: [String: String] = [:], known: [String: Double] = [:]
        for e in g.all("equation") { if let n = e["draw:name"], let f = e["draw:formula"] { formulas[n] = f } }

        func value(_ name: String, _ depth: Int) -> Double {
            if let v = known[name] { return v }
            guard depth < 60, let f = formulas[name] else { return 0 }
            known[name] = 0
            let v = evaluate(f, depth + 1)
            known[name] = v.isFinite ? v : 0
            return known[name] ?? 0
        }
        func evaluate(_ f: String, _ depth: Int) -> Double {
            let c = Array(f.utf8)
            var i = 0, nesting = 0
            func space() { while i < c.count, c[i] == 32 { i += 1 } }
            func sum() -> Double {
                var v = product()
                while true { space(); if i < c.count, c[i] == 43 { i += 1; v += product() } else if i < c.count, c[i] == 45 { i += 1; v -= product() } else { return v } }
            }
            func product() -> Double {
                var v = atom()
                while true { space(); if i < c.count, c[i] == 42 { i += 1; v *= atom() } else if i < c.count, c[i] == 47 { i += 1; let d = atom(); v = d == 0 ? 0 : v / d } else { return v } }
            }
            func atom() -> Double {
                space()
                nesting += 1; defer { nesting -= 1 }
                guard i < c.count, nesting < 80 else { i = c.count; return 0 }
                switch c[i] {
                case 45: i += 1; return -atom()
                case 43: i += 1; return atom()
                case 40: i += 1; let v = sum(); space(); if i < c.count, c[i] == 41 { i += 1 }; return v
                case 36, 63:
                    let isModifier = c[i] == 36
                    i += 1
                    let from = i
                    while i < c.count, c[i] == 95 || (48...57).contains(c[i]) || (65...90).contains(c[i]) || (97...122).contains(c[i]) { i += 1 }
                    let name = String(decoding: c[from..<i], as: UTF8.self)
                    return isModifier ? modifiers[safe: Int(name) ?? -1] ?? 0 : value(name, depth)
                case 46, 48...57:
                    let from = i
                    while i < c.count, c[i] == 46 || (48...57).contains(c[i]) || ((c[i] | 32) == 101 && i > from && i + 1 < c.count && ((48...57).contains(c[i + 1]) || c[i + 1] == 45)) { i += (c[i] | 32) == 101 ? 2 : 1 }
                    return Double(String(decoding: c[from..<i], as: UTF8.self)) ?? 0
                default:
                    let from = i
                    while i < c.count, (48...57).contains(c[i]) || (65...90).contains(c[i]) || (97...122).contains(c[i]) { i += 1 }
                    guard i > from else { i += 1; return 0 }
                    let name = String(decoding: c[from..<i], as: UTF8.self)
                    space()
                    guard i < c.count, c[i] == 40 else {
                        switch name {
                        case "pi": return .pi
                        case "left": return box[0]; case "top": return box[1]; case "right": return box[0] + box[2]; case "bottom": return box[1] + box[3]
                        case "width": return box[2]; case "height": return box[3]
                        case "logwidth": return logW; case "logheight": return logH
                        case "hasstroke", "hasfill": return 1
                        default: return 0
                        }
                    }
                    i += 1
                    var a: [Double] = []
                    while i < c.count, a.count < 4 { a.append(sum()); space(); if i < c.count, c[i] == 44 { i += 1 } else { break } }
                    space(); if i < c.count, c[i] == 41 { i += 1 }
                    let x = a.first ?? 0, y = a.count > 1 ? a[1] : 0
                    switch name {
                    case "abs": return abs(x); case "sqrt": return x > 0 ? x.squareRoot() : 0
                    case "sin": return sin(x); case "cos": return cos(x); case "tan": return tan(x); case "atan": return atan(x); case "atan2": return atan2(x, y)
                    case "min": return min(x, y); case "max": return max(x, y)
                    case "if": return x > 0 ? y : a.count > 2 ? a[2] : 0
                    default: return 0
                    }
                }
            }
            return sum()
        }

        // Shapes can keep their proportions in the middle and only stretch at one point.
        let kx = w / box[2], ky = h / box[3], flipX = g["draw:mirror-horizontal"] == "true", flipY = g["draw:mirror-vertical"] == "true"
        func p(_ x: Double, _ y: Double) -> (Double, Double) { let a = (x - box[0]) * kx, b = (y - box[1]) * ky; return (flipX ? w - a : a, flipY ? h - b : b) }
        func s(_ q: (Double, Double)) -> String { HTML.n(q.0) + " " + HTML.n(q.1) }
        var out = "", at = (0.0, 0.0), isOpen = false, closed = false
        /// Part of an ellipse, from and to angles in degrees, clockwise on the page.
        func arc(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ from: Double, _ sweep: Double, connect: Bool) {
            guard rx.isFinite, ry.isFinite, sweep.isFinite, from.isFinite else { return }
            let n = Int(min(max((abs(sweep) / 90).rounded(.up), 1), 8)), step = min(max(sweep, -720), 720) / Double(n) * .pi / 180, k = 4 / 3 * tan(step / 4)
            var a = from * .pi / 180
            out += (connect ? "L" : "M") + s(p(cx + rx * cos(a), cy + ry * sin(a)))
            for _ in 0..<n {
                let e = a + step
                out += "C" + s(p(cx + rx * (cos(a) - k * sin(a)), cy + ry * (sin(a) + k * cos(a)))) + " " + s(p(cx + rx * (cos(e) + k * sin(e)), cy + ry * (sin(e) - k * cos(e)))) + " " + s(p(cx + rx * cos(e), cy + ry * sin(e)))
                a = e
            }
            at = (cx + rx * cos(a), cy + ry * sin(a))
        }
        let tokens = source.split { $0 == " " || $0 == "," }.prefix(200_000).map(String.init)
        var command = "", i = 0
        while i < tokens.count, out.utf8.count < 4 << 20 {
            if let c = tokens[i].first, c.isLetter {
                command = String(c); i += 1
                switch command { case "Z": out += "Z"; closed = true; continue; case "N", "F", "S", "H", "I", "J", "K": if command == "N" { isOpen = false }; continue; default: break }
            }
            let need = ["M": 2, "L": 2, "C": 6, "Q": 4, "X": 2, "Y": 2, "T": 6, "U": 6, "A": 8, "B": 8, "W": 8, "V": 8, "G": 4][command] ?? 0
            guard need > 0, i + need <= tokens.count else { i += 1; continue }
            let v = tokens[i..<(i + need)].map { evaluate($0, 0) }
            i += need
            switch command {
            case "M": at = (v[0], v[1]); out += "M" + s(p(v[0], v[1])); command = "L"; isOpen = true
            case "L": at = (v[0], v[1]); out += (isOpen || !out.isEmpty ? "L" : "M") + s(p(v[0], v[1]))
            case "C": out += "C" + s(p(v[0], v[1])) + " " + s(p(v[2], v[3])) + " " + s(p(v[4], v[5])); at = (v[4], v[5])
            case "Q": out += "Q" + s(p(v[0], v[1])) + " " + s(p(v[2], v[3])); at = (v[2], v[3])
            case "X", "Y":
                // A quarter of an ellipse that starts along one axis.
                let k = 0.5523, a = command == "X" ? (at.0 + (v[0] - at.0) * k, at.1) : (at.0, at.1 + (v[1] - at.1) * k), b = command == "X" ? (v[0], v[1] - (v[1] - at.1) * k) : (v[0] - (v[0] - at.0) * k, v[1])
                out += "C" + s(p(a.0, a.1)) + " " + s(p(b.0, b.1)) + " " + s(p(v[0], v[1])); at = (v[0], v[1]); command = command == "X" ? "Y" : "X"
            case "T", "U": arc(v[0], v[1], v[2], v[3], v[4], v[5] - v[4], connect: command == "T"); isOpen = true
            case "G": let a = v[2] * .pi / 180; arc(at.0 - v[0] * cos(a), at.1 - v[1] * sin(a), v[0], v[1], v[2], v[3], connect: isOpen); isOpen = true
            default:
                // Box, then the points where the arc starts and ends.
                let cx = (v[0] + v[2]) / 2, cy = (v[1] + v[3]) / 2, rx = abs(v[2] - v[0]) / 2, ry = abs(v[3] - v[1]) / 2
                guard rx > 0, ry > 0 else { continue }
                let from = atan2((v[5] - cy) / ry, (v[4] - cx) / rx) * 180 / .pi, to = atan2((v[7] - cy) / ry, (v[6] - cx) / rx) * 180 / .pi
                let clockwise = command == "W" || command == "V"
                var sweep = to - from
                if clockwise { while sweep <= 0 { sweep += 360 } } else { while sweep >= 0 { sweep -= 360 } }
                arc(cx, cy, rx, ry, from, sweep, connect: command == "A" || command == "W"); isOpen = true
            }
        }
        guard !out.isEmpty else { return plain }
        if out.first != "M" { out = "M0 0" + out }
        var result = Geometry.Outline(path: out, open: !closed)
        // Several text areas exist for shapes that mirror. The first is the usual one.
        let area = (g["draw:text-areas"] ?? "").split(separator: " ").prefix(4).map { evaluate(String($0), 0) }
        if area.count == 4 {
            let a = p(area[0], area[1]), b = p(area[2], area[3])
            let l = min(a.0, b.0), t = min(a.1, b.1), r = max(a.0, b.0), bottom = max(a.1, b.1)
            if r - l > 1, bottom - t > 1 { result.inset = (max(l, 0), max(t, 0), max(w - r, 0), max(h - bottom, 0)) }
        }
        return result
    }
}
