import Foundation

/// Draws charts from the values saved in the file. The look follows the file's colors, not every last setting.
enum Chart {
    struct Point { var value: Double?; var label = "" }
    struct Series { var name = ""; var values: [Double?] = []; var labels: [String] = []; var x: [Double?] = []; var sizes: [Double?] = []; var color: RGBA; var line: Drawing.Stroke?; var colors: [Int: RGBA] = [:]; var showsValues = false; var format = "General"; var smooth = false; var fills = true }

    static func svg(_ x: XNode, _ w: Double, _ h: Double, drawing d: Drawing) -> String? {
        guard w > 20, h > 20, let chart = x.first("chart"), let plot = chart.first("plotArea") else { return nil }
        let groups = plot.elements.filter { $0.name.hasSuffix("Chart") }
        guard !groups.isEmpty else { return nil }
        var out = ""
        func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, anchor: String = "middle", bold: Bool = false, color: String = "#595959", rotate: Double = 0) -> String {
            "<text x=\"\(HTML.n(x))\" y=\"\(HTML.n(y))\" font-size=\"\(HTML.n(size))\" text-anchor=\"\(anchor)\" fill=\"\(color)\"\(bold ? " font-weight=\"bold\"" : "")\(rotate == 0 ? "" : " transform=\"rotate(\(HTML.n(rotate)) \(HTML.n(x)) \(HTML.n(y)))\"")>\(HTML.escape(s))</text>"
        }
        func title(_ t: XNode?) -> String {
            let s = t?.findAll("t").map(\.string).joined() ?? ""
            return s.isEmpty ? t?.findAll("v").first?.string ?? t?.findAll("f").first.flatMap { d.cells?($0.string).first?.text } ?? "" : s
        }
        let width = { (s: String, size: Double) in Double(s.count) * size * 0.52 }
        let small = min(9, max(6, h / 22))

        // Data
        var all: [(group: XNode, series: [Series])] = [], count = 0
        let total = groups.reduce(0) { $0 + $1.all("ser").count }, style = x.first("style")?.int("val") ?? x.at("AlternateContent", "Fallback", "style")?.int("val") ?? 2
        for g in groups {
            var list: [Series] = []
            let isPie = g.name.lowercased().contains("pie") || g.name.hasPrefix("doughnut")
            for s in g.all("ser") {
                let index = s.first("idx")?.int("val") ?? count
                let accent = seriesColor(index, of: total, style: style, d.theme)
                let pr = s.first("spPr")
                let isLine = g.name.hasPrefix("line") || g.name.hasPrefix("scatter") || g.name.hasPrefix("radar")
                var one = Series(color: accent)
                let paint = d.paint(pr?.elements.first { Drawing.fillNames.contains($0.name) })
                one.line = d.stroke(pr?.first("ln"), style: nil)
                if let c = isLine ? one.line?.color ?? s.at("marker", "spPr").flatMap({ d.color($0.first("solidFill")) }) ?? paint?.solid : paint?.solid { one.color = c }
                one.fills = pr?.first("noFill") == nil
                one.name = title(s.first("tx"))
                (one.values, _) = numbers(d, s.first("val") ?? s.first("yVal")); (one.x, _) = numbers(d, s.first("xVal")); (one.sizes, _) = numbers(d, s.first("bubbleSize"))
                one.labels = strings(d, s.first("cat") ?? s.first("xVal"))
                one.format = NumberFormat.stored((s.first("val") ?? s.first("yVal"))?.findAll("formatCode").first?.string ?? "General")
                one.smooth = s.first("smooth")?.isOn ?? false
                let labels = s.first("dLbls") ?? g.first("dLbls")
                one.showsValues = labels.map { ($0.first("showVal")?.isOn ?? false) || ($0.first("showPercent")?.isOn ?? false) } ?? false
                for p in s.all("dPt") { if let i = p.first("idx")?.int("val"), let c = d.paint(p.first("spPr")?.elements.first { Drawing.fillNames.contains($0.name) })?.solid { one.colors[i] = c } }
                if isPie { for i in one.values.indices where one.colors[i] == nil { one.colors[i] = pieColor(i, one.values.count, d.theme) } }
                list.append(one); count += 1
            }
            all.append((g, list))
        }
        guard all.contains(where: { $0.series.contains { $0.values.contains { $0 != nil } } }) else { return nil }

        // Frame, title and legend
        let frame = x.first("spPr")
        if let f = frame == nil ? RGBA(r: 1, g: 1, b: 1) : d.fillPaint(frame, style: nil)?.solid { out += "<rect width=\"\(HTML.n(w))\" height=\"\(HTML.n(h))\" fill=\"\(f.css)\"/>" }
        if let s = d.stroke(frame?.first("ln"), style: nil) { out += "<rect x=\".5\" y=\".5\" width=\"\(HTML.n(w - 1))\" height=\"\(HTML.n(h - 1))\" fill=\"none\" stroke=\"\(s.color.hex)\" stroke-width=\"\(HTML.n(s.width))\"/>" }
        var top = 8.0, bottom = h - 8, left = 8.0, right = w - 8
        var heading = title(chart.first("title"))
        if heading.isEmpty, chart.first("title") != nil, count == 1 { heading = all[0].series.first?.name ?? "" }
        if !heading.isEmpty, chart.first("autoTitleDeleted")?.isOn != true || chart.first("title") != nil {
            let size = min(14, max(8, h / 16))
            out += text(heading, w / 2, top + size, size)
            top += size * 1.7
        }
        let isRound = { (g: XNode) in g.name.lowercased().contains("pie") || g.name.hasPrefix("doughnut") }
        let round = all.first.map { isRound($0.group) } ?? false
        if let legend = chart.first("legend") {
            var entries: [(String, RGBA)] = []
            if round, let s = all.first?.series.first { entries = s.values.indices.map { ($0 < s.labels.count ? s.labels[$0] : "\($0 + 1)", s.colors[$0] ?? s.color) } } else { entries = all.flatMap(\.series).map { ($0.name, $0.color) } }
            entries = entries.filter { !$0.0.isEmpty }
            let position = legend.first("legendPos")?["val"] ?? "r"
            if position == "b" || position == "t" {
                var rows: [[(String, RGBA)]] = [[]], used = 0.0
                for e in entries {
                    let need = width(e.0, small) + 20
                    if used + need > right - left, !(rows.last?.isEmpty ?? true) { rows.append([]); used = 0 }
                    rows[rows.count - 1].append(e); used += need
                }
                rows = Array(rows.prefix(4))
                let line = small * 1.6
                var y = position == "t" ? top + small : bottom - line * Double(rows.count - 1)
                for row in rows {
                    var px = w / 2 - row.reduce(0) { $0 + width($1.0, small) + 20 } / 2
                    for e in row { out += "<rect x=\"\(HTML.n(px))\" y=\"\(HTML.n(y - small * 0.75))\" width=\"7\" height=\"7\" fill=\"\(e.1.css)\"/>" + text(e.0, px + 10, y, small, anchor: "start"); px += width(e.0, small) + 20 }
                    y += line
                }
                if position == "t" { top += line * Double(rows.count) + 4 } else { bottom -= line * Double(rows.count) + 4 }
            } else {
                let shown = entries.prefix(Int(min(max((bottom - top) / (small * 1.6), 1), 1000)))
                let need = min((shown.map { width($0.0, small) }.max() ?? 0) + 16, w * 0.4)
                var y = (top + bottom) / 2 - Double(shown.count - 1) * small * 0.8 + small / 2
                let px = position == "l" ? left : right - need
                for e in shown { out += "<rect x=\"\(HTML.n(px))\" y=\"\(HTML.n(y - small * 0.75))\" width=\"7\" height=\"7\" fill=\"\(e.1.css)\"/>" + text(e.0, px + 10, y, small, anchor: "start"); y += small * 1.6 }
                if position == "l" { left += need + 6 } else { right -= need + 6 }
            }
        }
        guard right - left > 20, bottom - top > 20 else { return nil }

        if round {
            let g = all[0].group, rings = g.name.hasPrefix("doughnut") ? all[0].series : Array(all[0].series.prefix(1))
            let r = min(right - left, bottom - top) / 2 - 2, cx = (left + right) / 2, cy = (top + bottom) / 2
            let hole = g.name.hasPrefix("doughnut") ? (g.first("holeSize")?.double("val") ?? 50) / 100 * r : 0
            for (k, s) in rings.enumerated() {
                let sum = s.values.compactMap { $0 }.map(abs).reduce(0, +)
                guard sum > 0 else { continue }
                let ring = (r - hole) / Double(rings.count), r0 = hole + ring * Double(k), r1 = r0 + ring
                var a = ((g.first("firstSliceAng")?.double("val") ?? 0) - 90) * .pi / 180
                for (i, v) in s.values.enumerated() {
                    guard let v, v != 0 else { continue }
                    let part = abs(v) / sum, b = a + part * 2 * .pi * 0.99999, big = part > 0.5 ? 1 : 0
                    func p(_ r: Double, _ a: Double) -> String { "\(HTML.n(cx + r * cos(a))) \(HTML.n(cy + r * sin(a)))" }
                    let path = r0 > 0 ? "M\(p(r1, a))A\(HTML.n(r1)) \(HTML.n(r1)) 0 \(big) 1 \(p(r1, b))L\(p(r0, b))A\(HTML.n(r0)) \(HTML.n(r0)) 0 \(big) 0 \(p(r0, a))Z" : "M\(HTML.n(cx)) \(HTML.n(cy))L\(p(r1, a))A\(HTML.n(r1)) \(HTML.n(r1)) 0 \(big) 1 \(p(r1, b))Z"
                    out += "<path d=\"\(path)\" fill=\"\((s.colors[i] ?? s.color).css)\" stroke=\"#fff\" stroke-width=\".75\"/>"
                    if s.showsValues, part > 0.03 {
                        let m = (a + b) / 2, at = r0 > 0 ? (r0 + r1) / 2 : r1 * 0.66, percent = (g.first("dLbls") ?? g.first("ser")?.first("dLbls"))?.first("showPercent")?.isOn ?? false
                        out += text(percent ? "\(Int((part * 100).rounded()))%" : NumberFormat.text(v, s.format), cx + at * cos(m), cy + at * sin(m) + small / 3, small, color: (s.colors[i] ?? s.color).luminance < 0.6 ? "#ffffff" : "#404040")
                    }
                    a = b
                }
            }
            return wrap(out, w, h)
        }

        if all[0].group.name.hasPrefix("radar") {
            let series = all.flatMap(\.series), labels = series.map(\.labels).max { $0.count < $1.count } ?? []
            let spokes = series.map(\.values.count).max() ?? 0, filled = all[0].group.first("radarStyle")?["val"] == "filled"
            guard spokes > 2 else { return nil }
            let values = series.flatMap(\.values).compactMap { $0 }, axis = Scale(values.min() ?? 0, values.max() ?? 1, min: nil, max: nil, step: nil, zero: true)
            let r = max(min(right - left, bottom - top) / 2 - small * 1.8, 5), cx = (left + right) / 2, cy = (top + bottom) / 2
            func corner(_ i: Int, _ v: Double) -> String {
                let a = Double(i) / Double(spokes) * 2 * .pi - .pi / 2, k = (v - axis.lo) / (axis.hi - axis.lo) * r
                return "\(HTML.n(cx + k * cos(a))) \(HTML.n(cy + k * sin(a)))"
            }
            for t in axis.ticks {
                out += "<path d=\"M\((0..<spokes).map { corner($0, t) }.joined(separator: "L"))Z\" fill=\"none\" stroke=\"#d9d9d9\" stroke-width=\".5\"/>"
                out += text(NumberFormat.text(t, series[0].format), cx - 3, cy - (t - axis.lo) / (axis.hi - axis.lo) * r + small / 3, small * 0.85, anchor: "end")
            }
            for (i, l) in labels.enumerated() where i < spokes {
                let a = Double(i) / Double(spokes) * 2 * .pi - .pi / 2
                out += text(l, cx + (r + 5) * cos(a), cy + (r + small) * sin(a) + small / 3, small, anchor: abs(cos(a)) < 0.2 ? "middle" : cos(a) > 0 ? "start" : "end")
            }
            for s in series {
                let points = s.values.indices.map { corner($0, s.values[$0] ?? axis.lo) }
                guard !points.isEmpty else { continue }
                out += "<path d=\"M\(points.joined(separator: "L"))Z\" fill=\"\(filled ? s.color.css : "none")\" fill-opacity=\".6\" stroke=\"\(s.color.css)\" stroke-width=\"1.5\"/>"
            }
            return wrap(out, w, h)
        }

        // Axes. A second value axis gets its own scale on the right.
        let horizontal = all.contains { $0.group.name.hasPrefix("bar") && $0.group.first("barDir")?["val"] == "bar" }
        let scatter = all.contains { $0.group.name.hasPrefix("scatter") || $0.group.name.hasPrefix("bubble") }
        func axis(_ g: XNode) -> XNode? { let ids = g.all("axId").compactMap { $0["val"] }; let list = plot.all("valAx").filter { a in ids.contains(a.first("axId")?["val"] ?? "") }; return scatter ? list.first { ["l", "r"].contains($0.first("axPos")?["val"]) } ?? list.last : list.first }
        let firstAxis = all.lazy.compactMap { axis($0.group) }.first
        let firstID = firstAxis?.first("axId")?["val"]
        func grouping(_ g: XNode) -> String { g.first("grouping")?["val"] ?? "" }
        func range(_ list: [(group: XNode, series: [Series])], _ a: XNode?) -> Scale {
            var lo = 0.0, hi = 0.0, any = false
            for (g, series) in list {
                let mode = grouping(g)
                if mode == "percentStacked" { lo = min(lo, series.contains { $0.values.contains { ($0 ?? 0) < 0 } } ? -1 : 0); hi = 1; any = true; continue }
                let n = series.map(\.values.count).max() ?? 0
                for i in 0..<n {
                    let v = series.compactMap { i < $0.values.count ? $0.values[i] : nil }
                    if v.isEmpty { continue }
                    let l = mode == "stacked" ? v.filter { $0 < 0 }.reduce(0, +) : v.min() ?? 0, u = mode == "stacked" ? v.filter { $0 > 0 }.reduce(0, +) : v.max() ?? 0
                    if any { lo = min(lo, l); hi = max(hi, u) } else { lo = l; hi = u; any = true }
                }
            }
            let flat = list.allSatisfy { $0.group.name.hasPrefix("line") || $0.group.name.hasPrefix("scatter") }
            return Scale(lo, hi, min: a?.first("scaling")?.first("min")?.double("val"), max: a?.first("scaling")?.first("max")?.double("val"), step: a?.first("majorUnit")?.double("val"), zero: !(flat && lo > 0 && (hi - lo) < lo * 0.2))
        }
        let main = all.filter { axis($0.group)?.first("axId")?["val"] == firstID }, second = all.filter { axis($0.group)?.first("axId")?["val"] != firstID }
        let scale = range(main, firstAxis), secondAxis = second.lazy.compactMap { axis($0.group) }.first, scale2 = second.isEmpty ? nil : range(second, secondAxis)
        let percent = main.contains { grouping($0.group) == "percentStacked" }
        func format(_ a: XNode?, _ list: [(group: XNode, series: [Series])]) -> String {
            let f = a?.first("numFmt"); let code = NumberFormat.stored(f?["formatCode"] ?? "General")
            return code == "General" || f?["sourceLinked"] == "1" ? list.first?.series.first?.format ?? "General" : code
        }
        let code = percent ? "0%" : format(firstAxis, main)
        let ticks = scale.ticks.map { NumberFormat.text($0, code) }
        let categories = all.flatMap(\.series).map(\.labels).max { $0.count < $1.count } ?? []
        let n = max(all.flatMap(\.series).map(\.values.count).max() ?? 0, 1)
        let hidden = { (a: XNode?) in a?.first("delete")?.isOn ?? false }
        let catAxis = plot.first("catAx") ?? plot.first("dateAx") ?? (scatter ? plot.all("valAx").first { ["b", "t"].contains($0.first("axPos")?["val"]) } : nil)
        // Axis titles
        let valueTitle = title(firstAxis?.first("title")), catTitle = title(catAxis?.first("title"))
        let bottomTitle = horizontal ? valueTitle : catTitle, leftTitle = horizontal ? catTitle : valueTitle
        if !bottomTitle.isEmpty { out += text(bottomTitle, (left + right) / 2, bottom, small); bottom -= small * 1.6 }
        if !leftTitle.isEmpty { out += text(leftTitle, left + small, (top + bottom) / 2, small, rotate: -90); left += small * 1.6 }
        let xs = scatter ? Scale(all.flatMap(\.series).flatMap(\.x).compactMap { $0 }.min() ?? 1, all.flatMap(\.series).flatMap(\.x).compactMap { $0 }.max() ?? Double(n), min: catAxis?.first("scaling")?.first("min")?.double("val"), max: catAxis?.first("scaling")?.first("max")?.double("val"), step: nil, zero: true) : Scale(0, 1, min: 0, max: 1, step: 1, zero: true)
        let labelsLeft = horizontal ? categories : ticks
        if !(horizontal ? hidden(catAxis) : hidden(firstAxis)) { left += min((labelsLeft.map { width($0, small) }.max() ?? 0) + 5, w * 0.35) }
        if let scale2, !hidden(secondAxis) { right -= (scale2.ticks.map { width(NumberFormat.text($0, format(secondAxis, second)), small) }.max() ?? 0) + 5 }
        let slot = (right - left) / Double(n)
        let longest = categories.map { width($0, small) }.max() ?? 0
        let slanted = !horizontal && !scatter && longest > slot * 1.05 && longest > 0 && slot < 60
        if !hidden(catAxis) || horizontal { bottom -= slanted ? min(longest * 0.72, h * 0.3) + small : small * 1.6 }
        guard right - left > 10, bottom - top > 10 else { return nil }
        top += small / 2
        func along(_ v: Double, _ s: Scale) -> Double { let k = (min(max(v, s.lo), s.hi) - s.lo) / (s.hi - s.lo); return horizontal ? left + k * (right - left) : bottom - k * (bottom - top) }

        // Grid and labels
        for (t, label) in zip(scale.ticks, ticks) {
            let p = along(t, scale)
            if firstAxis?.first("majorGridlines") != nil || t == 0 { out += horizontal ? "<path d=\"M\(HTML.n(p)) \(HTML.n(top))V\(HTML.n(bottom))\" stroke=\"#d9d9d9\" stroke-width=\".5\"/>" : "<path d=\"M\(HTML.n(left)) \(HTML.n(p))H\(HTML.n(right))\" stroke=\"#d9d9d9\" stroke-width=\".5\"/>" }
            if !hidden(firstAxis) { out += horizontal ? text(label, p, bottom + small * 1.3, small) : text(label, left - 4, p + small / 3, small, anchor: "end") }
        }
        if let scale2, !hidden(secondAxis) { for t in scale2.ticks { out += text(NumberFormat.text(t, format(secondAxis, second)), right + 4, along(t, scale2) + small / 3, small, anchor: "start") } }
        if scatter {
            for t in xs.ticks { out += text(NumberFormat.text(t, "General"), left + (t - xs.lo) / (xs.hi - xs.lo) * (right - left), bottom + small * 1.3, small) }
        } else if !hidden(catAxis) {
            let every = horizontal || slanted ? max(1, Int((small * 1.2 / max((horizontal ? (bottom - top) / Double(n) : slot), 0.1)).rounded(.up))) : max(1, Int(((longest + 4) / max(slot, 0.1) / 1.6).rounded(.up)))
            for (i, c) in categories.enumerated() where i % every == 0 && !c.isEmpty {
                if horizontal { out += text(c, left - 4, bottom - (Double(i) + 0.5) * (bottom - top) / Double(n) + small / 3, small, anchor: "end") }
                else if slanted { let px = left + (Double(i) + 0.5) * slot; out += text(c, px + small / 2, bottom + small, small, anchor: "end", rotate: -45) }
                else if longest > slot, c.contains(" "), slot > 30 {
                    // Two lines at most, broken near the middle.
                    let words = c.split(separator: " "), cut = words.indices.dropFirst().min { abs(words[..<$0].joined(separator: " ").count - c.count / 2) < abs(words[..<$1].joined(separator: " ").count - c.count / 2) } ?? 1
                    out += text(words[..<cut].joined(separator: " "), left + (Double(i) + 0.5) * slot, bottom + small * 1.1, small * 0.9) + text(words[cut...].joined(separator: " "), left + (Double(i) + 0.5) * slot, bottom + small * 2.1, small * 0.9)
                } else { out += text(c, left + (Double(i) + 0.5) * slot, bottom + small * 1.3, small) }
            }
        }

        // Series
        for (g, series) in all.sorted(by: { order($0.group) < order($1.group) }) {
            let s2 = second.contains { $0.group === g } ? scale2 ?? scale : scale, mode = grouping(g), stacked = mode == "stacked" || mode == "percentStacked"
            var plus = [Double](repeating: 0, count: n), minus = plus
            let totals = (0..<n).map { i in series.reduce(0.0) { $0 + abs((i < $1.values.count ? $1.values[i] : nil) ?? 0) } }
            for (k, s) in series.enumerated() {
                var points: [(Double, Double)] = [], base: [(Double, Double)] = []
                for i in 0..<n {
                    guard i < s.values.count, var v = s.values[i] else { continue }
                    let shown = v
                    if mode == "percentStacked" { v = totals[i] > 0 ? v / totals[i] : 0 }
                    var from = 0.0
                    if stacked { if v >= 0 { from = plus[i]; plus[i] += v } else { from = minus[i]; minus[i] += v } }
                    let a = along(from, s2), b = along(from + v, s2)
                    if g.name.hasPrefix("bar") {
                        let gap = (g.first("gapWidth")?.double("val") ?? 150) / 100, overlap = stacked ? 1 : (g.first("overlap")?.double("val") ?? 0) / 100
                        let m = Double(stacked ? 1 : series.count), room = (horizontal ? bottom - top : right - left) / Double(n)
                        let bar = room / (m - (m - 1) * overlap + gap), offset = room * Double(i) + bar * gap / 2 + (stacked ? 0 : Double(k) * bar * (1 - overlap))
                        let fill = s.fills ? (s.colors[i] ?? s.color).css : "none"
                        out += horizontal ? "<rect x=\"\(HTML.n(min(a, b)))\" y=\"\(HTML.n(bottom - offset - bar))\" width=\"\(HTML.n(abs(b - a)))\" height=\"\(HTML.n(bar))\" fill=\"\(fill)\"/>" : "<rect x=\"\(HTML.n(left + offset))\" y=\"\(HTML.n(min(a, b)))\" width=\"\(HTML.n(bar))\" height=\"\(HTML.n(abs(b - a)))\" fill=\"\(fill)\"/>"
                        if s.showsValues, s.fills {
                            let label = NumberFormat.text(shown, s.format), inside = stacked
                            let color = inside && s.color.luminance < 0.6 ? "#ffffff" : "#404040"
                            out += horizontal ? text(label, inside ? (a + b) / 2 : b + (v < 0 ? -3 : 3), bottom - offset - bar / 2 + small / 3, small, anchor: inside ? "middle" : v < 0 ? "end" : "start", color: color) : text(label, left + offset + bar / 2, inside ? (a + b) / 2 + small / 3 : v < 0 ? b + small : b - 3, small, color: color)
                        }
                    } else {
                        let px = scatter ? left + ((i < s.x.count ? s.x[i] : nil) ?? Double(i + 1) - xs.lo) * 0 + (((i < s.x.count ? s.x[i] : nil) ?? Double(i + 1)) - xs.lo) / (xs.hi - xs.lo) * (right - left) : left + (Double(i) + 0.5) * slot
                        points.append((px, b)); base.append((px, a))
                        if s.showsValues { out += text(NumberFormat.text(shown, s.format), px, b - 5, small, color: "#404040") }
                        if g.name.hasPrefix("bubble") {
                            let largest = series.flatMap(\.sizes).compactMap { $0 }.max() ?? 1, size = (i < s.sizes.count ? s.sizes[i] : nil) ?? 1
                            out += "<circle cx=\"\(HTML.n(px))\" cy=\"\(HTML.n(b))\" r=\"\(HTML.n(min(right - left, bottom - top) / 8 * (max(size, 0) / max(largest, 0.0001)).squareRoot()))\" fill=\"\(s.color.css)\" fill-opacity=\".7\"/>"
                        }
                    }
                }
                guard !points.isEmpty, !g.name.hasPrefix("bubble") else { continue }
                func path(_ p: [(Double, Double)], smooth: Bool) -> String {
                    var s = "M\(HTML.n(p[0].0)) \(HTML.n(p[0].1))"
                    for i in p.indices.dropFirst() {
                        if smooth {
                            let a = p[max(i - 2, 0)], b = p[i - 1], c = p[i], d = p[min(i + 1, p.count - 1)]
                            s += "C\(HTML.n(b.0 + (c.0 - a.0) / 6)) \(HTML.n(b.1 + (c.1 - a.1) / 6)) \(HTML.n(c.0 - (d.0 - b.0) / 6)) \(HTML.n(c.1 - (d.1 - b.1) / 6)) \(HTML.n(c.0)) \(HTML.n(c.1))"
                        } else { s += "L\(HTML.n(p[i].0)) \(HTML.n(p[i].1))" }
                    }
                    return s
                }
                if g.name.hasPrefix("area") {
                    out += "<path d=\"\(path(points + base.reversed(), smooth: false))Z\" fill=\"\(s.color.css)\"/>"
                } else if g.name.hasPrefix("line") || g.name.hasPrefix("scatter") || g.name.hasPrefix("stock") {
                    let source = g.all("ser").dropFirst(k).first
                    let drawn = source?.at("spPr", "ln", "noFill") == nil && !(g.name.hasPrefix("scatter") && g.first("scatterStyle")?["val"] == "marker") && !g.name.hasPrefix("stock")
                    if drawn { out += "<path d=\"\(path(points, smooth: s.smooth))\" fill=\"none\" stroke=\"\(s.color.css)\" stroke-width=\"\(HTML.n(min(s.line?.width ?? 2, 4)))\" stroke-linejoin=\"round\"/>" }
                    let marker = (source?.first("marker")?.first("symbol"))?["val"]
                    if marker != "none", marker != nil || !drawn || (g.first("marker")?.isOn ?? false) && points.count < 40 { for p in points { out += "<circle cx=\"\(HTML.n(p.0))\" cy=\"\(HTML.n(p.1))\" r=\"2.4\" fill=\"\(s.color.css)\"/>" } }
                }
            }
        }
        return wrap(out, w, h)
    }

    private static func wrap(_ body: String, _ w: Double, _ h: Double) -> String {
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(HTML.n(w)) \(HTML.n(h))\" style=\"display:block;width:\(HTML.pt(w));height:auto\" font-family=\"-apple-system,Helvetica,Arial,sans-serif\">\(body)</svg>"
    }
    private static func order(_ g: XNode) -> Int { g.name.hasPrefix("area") ? 0 : g.name.hasPrefix("bar") ? 1 : 2 }
    private static func pieColor(_ i: Int, _ n: Int, _ theme: Theme) -> RGBA {
        let base = theme.colors["accent\(i % 6 + 1)"] ?? RGBA(r: 0.27, g: 0.45, b: 0.77)
        return i < 6 ? base : base.tinted(i / 6 % 2 == 1 ? -0.4 : 0.4)
    }
    /// Chart styles come in rows of eight: gray, all accents, then one for each accent in several shades.
    private static func seriesColor(_ index: Int, of total: Int, style: Int, _ theme: Theme) -> RGBA {
        let column = (max(style, 1) - 1) % 8, i = max(index, 0)
        if column == 1 {
            let c = theme.colors["accent\(i % 6 + 1)"] ?? RGBA(r: 0.27, g: 0.45, b: 0.77), round = i / 6
            return round == 0 ? c : c.tinted(round % 2 == 1 ? -0.4 : 0.4)
        }
        let base = column == 0 ? RGBA(r: 0.35, g: 0.35, b: 0.35) : theme.colors["accent\(column - 1)"] ?? RGBA(r: 0.27, g: 0.45, b: 0.77)
        return total < 2 ? base : base.tinted(-0.45 + 1.05 * Double(min(i, total - 1)) / Double(total - 1))
    }
    private static func points(_ d: Drawing, _ n: XNode?) -> (count: Int, points: [(Int, String)]) {
        if let ref = n?.elements.first, !ref.elements.contains(where: { $0.name.hasSuffix("Cache") }), let f = ref.first("f")?.string, let cells = d.cells?(f) {
            return (cells.count, cells.enumerated().map { ($0.offset, ref.name == "numRef" && n?.name != "cat" ? $0.element.number.map { "\($0)" } ?? "" : $0.element.text) })
        }
        guard let c = n?.elements.first.flatMap({ $0.name.hasSuffix("Ref") ? $0.elements.first { $0.name.hasSuffix("Cache") } : $0 }) else { return (0, []) }
        // Categories on several levels: the innermost level names each point.
        let source = c.first("lvl") ?? c
        let list = source.all("pt").prefix(20_000).compactMap { p in p.int("idx").flatMap { i in (0..<20_000).contains(i) ? (i, p.first("v")?.string ?? "") : nil } }
        return (min(max(c.first("ptCount")?.int("val") ?? 0, (list.map(\.0).max() ?? -1) + 1), 20_000), list)
    }
    private static func numbers(_ d: Drawing, _ n: XNode?) -> ([Double?], Int) {
        let p = points(d, n)
        var out = [Double?](repeating: nil, count: p.count)
        for (i, v) in p.points { out[i] = Double(v).flatMap { $0.isFinite ? $0 : nil } }
        return (out, p.count)
    }
    private static func strings(_ d: Drawing, _ n: XNode?) -> [String] {
        let p = points(d, n)
        var out = [String](repeating: "", count: p.count)
        let code = (n?.findAll("formatCode").first?.string).map(NumberFormat.stored)
        for (i, v) in p.points { out[i] = code.flatMap { c in Double(v).map { NumberFormat.text($0, c) } } ?? v }
        return out
    }

    /// A value range with round steps.
    struct Scale {
        var lo, hi, step: Double
        init(_ low: Double, _ high: Double, min fixedLow: Double?, max fixedHigh: Double?, step fixedStep: Double?, zero: Bool) {
            var a = zero ? Swift.min(low, 0) : low, b = zero ? Swift.max(high, 0) : high
            if let fixedLow { a = fixedLow }
            if let fixedHigh { b = fixedHigh }
            if !(b > a) { b = a + 1 }
            let raw = (b - a) / 5, power = pow(10, log10(raw).rounded(.down)), f = raw / power
            var s = (f < 1.5 ? 1 : f < 3 ? 2 : f < 7 ? 5 : 10) * power
            if let fixedStep, fixedStep > 0, (b - a) / fixedStep <= 50 { s = fixedStep }
            if !(s > 0 && s.isFinite) { s = 1 }
            lo = fixedLow ?? (a / s).rounded(.down) * s
            hi = fixedHigh ?? { let t = (b / s).rounded(.up) * s; return b > 0 && t - b < s * 0.05 && b != t ? t + s : t }()
            step = s
            if !(hi > lo && lo.isFinite && hi.isFinite) { lo = 0; hi = 1; step = 1 }
        }
        var ticks: [Double] { (0...Int(Swift.min(((hi - lo) / step + 1e-6).rounded(.down), 60))).map { let v = lo + Double($0) * step; return abs(v) < step * 1e-9 ? 0 : v } }
    }
}
