import Foundation

/// Rewrites an OpenDocument chart in the terms of the Office one, so both are drawn by the same code.
enum ODFChart {
    static func svg(_ c: XNode, styles: ODFStyles, _ w: Double, _ h: Double, drawing: Drawing) -> String? {
        guard let plot = c.first("plot-area") else { return nil }
        func value(_ name: String, _ v: String) -> XNode { XNode(name, [], [("val", v)]) }
        func chartLook(_ n: XNode?) -> ODFStyles.Look { styles.look("chart", n?["chart:style-name"], "chart-properties") }
        func solid(_ v: String?) -> XNode? { v.flatMap { RGBA(hex: $0) }.map { XNode("solidFill", [value("srgbClr", String($0.hex.dropFirst()))]) } }
        func shape(_ n: XNode?) -> XNode {
            let g = styles.look("chart", n?["chart:style-name"], "graphic-properties")
            var parts: [XNode] = []
            if g["draw:fill"] == "none" { parts.append(XNode("noFill")) } else if let f = solid(g["draw:fill-color"]) { parts.append(f) }
            if g["draw:stroke"] == "none" { parts.append(XNode("ln", [XNode("noFill")])) } else if let l = solid(g["svg:stroke-color"]) { parts.append(XNode("ln", [l], [("w", "\(Int((g["svg:stroke-width"].flatMap(ODFStyles.points) ?? 0.75) * 12700))")])) }
            return XNode("spPr", parts)
        }
        func words(_ n: XNode?) -> XNode? { n.map { t in XNode("title", [XNode("tx", [XNode("t", t.all("p").flatMap { [XNode(text: $0.string)] })])]) } }

        // The values are kept in a table next to the chart.
        var grid: [[(value: String?, text: String)]] = []
        if let t = c.first("table") {
            func rows(_ n: XNode) {
                for e in n.elements {
                    if e.name == "table-row" {
                        var line: [(String?, String)] = []
                        for x in e.elements where x.name.hasSuffix("table-cell") { for _ in 0..<min(max(x.int("table:number-columns-repeated") ?? 1, 1), 1000) where line.count < 5000 { line.append((x["office:value"], x.all("p").map(\.string).joined(separator: " "))) } }
                        if grid.count < 20_000 { grid.append(line) }
                    } else if ["table-header-rows", "table-rows"].contains(e.name) { rows(e) }
                }
            }
            rows(t)
        }
        func cells(_ ref: String?) -> [(value: String?, text: String)]? {
            // Only addresses in the chart's own table can be looked up. Others follow the order of the columns.
            guard let ref, ref.hasPrefix("local-table"), let first = ref.split(separator: " ").first else { return nil }
            let clean = first.replacingOccurrences(of: "local-table", with: "").filter { $0 != "." && $0 != "$" }
            guard let a = Workbook.area(clean) else { return nil }
            return (a.top...min(a.bottom, a.top + 20_000)).flatMap { r in (a.left...min(a.right, a.left + 1000)).map { grid[safe: r]?[safe: $0] ?? (nil, "") } }
        }
        func column(_ i: Int) -> [(value: String?, text: String)] { grid.dropFirst().map { $0[safe: i] ?? (nil, "") } }
        func points(_ list: [(value: String?, text: String)], numbers: Bool) -> XNode {
            let pts = list.enumerated().compactMap { i, p -> XNode? in
                let v = numbers ? p.value ?? (Double(p.text) != nil ? p.text : nil) : p.text
                return v.flatMap { $0 == "NaN" ? nil : XNode("pt", [XNode("v", [XNode(text: $0)])], [("idx", "\(i)")]) }
            }
            return XNode(numbers ? "numRef" : "strRef", [XNode(numbers ? "numCache" : "strCache", [value("ptCount", "\(list.count)")] + pts)])
        }

        let kind = (c["chart:class"] ?? "").split(separator: ":").last.map(String.init) ?? "bar", look = chartLook(plot)
        let categories = cells(plot.all("axis").lazy.compactMap { $0.first("categories")?["table:cell-range-address"] }.first) ?? column(0)
        let grouping = look["chart:percentage"] == "true" ? "percentStacked" : look["chart:stacked"] == "true" ? "stacked" : "clustered"
        var byKind: [(String, [XNode])] = [], next = 1
        for (i, s) in plot.all("series").enumerated() {
            let own = s["chart:class"].flatMap { $0.split(separator: ":").last.map(String.init) } ?? kind
            let domains = s.all("domain")
            var parts = [value("idx", "\(i)")]
            var xs: [(value: String?, text: String)]?
            if own == "scatter" || own == "bubble" { xs = cells(domains.last?["table:cell-range-address"]) ?? (domains.isEmpty ? nil : column(next)); if !domains.isEmpty, cells(domains.last?["table:cell-range-address"]) == nil { next += 1 } }
            let name = cells(s["chart:label-cell-address"])?.first?.text ?? grid.first?[safe: next]?.text ?? "", values = cells(s["chart:values-cell-range-address"]) ?? column(next)
            next += 1
            parts.append(XNode("tx", [XNode("strRef", [XNode("strCache", [XNode("pt", [XNode("v", [XNode(text: name)])], [("idx", "0")])])])]))
            parts.append(shape(s))
            let look = chartLook(s)
            if let l = look["chart:data-label-number"], l != "none" { parts.append(XNode("dLbls", [value(l == "percentage" ? "showPercent" : "showVal", "1")])) }
            var at = 0
            for p in s.all("data-point") {
                let n = min(max(p.int("chart:repeated") ?? 1, 1), 20_000)
                if p["chart:style-name"] != nil, n == 1 { parts.append(XNode("dPt", [value("idx", "\(at)"), shape(p)])) }
                at += n
            }
            if own == "scatter" || own == "bubble" { parts.append(XNode("xVal", [points(xs ?? categories, numbers: true)])); parts.append(XNode("yVal", [points(values, numbers: true)])) }
            else { parts.append(XNode("cat", [points(categories, numbers: false)])); parts.append(XNode("val", [points(values, numbers: true)])) }
            if own == "line" || own == "scatter" { parts.append(XNode("marker", [value("symbol", chartLook(s)["chart:symbol-type"] ?? chartLook(plot)["chart:symbol-type"] ?? "none")])) }
            if let last = byKind.last, last.0 == own { byKind[byKind.count - 1].1.append(XNode("ser", parts)) } else { byKind.append((own, [XNode("ser", parts)])) }
        }
        let groups = byKind.map { k, list -> XNode in
            let ids = [value("axId", "1"), value("axId", "2")]
            switch k {
            case "line": return XNode("lineChart", [value("grouping", grouping == "clustered" ? "standard" : grouping)] + list + ids)
            case "area": return XNode("areaChart", [value("grouping", grouping == "clustered" ? "standard" : grouping)] + list + ids)
            case "circle": return XNode("pieChart", list + [value("firstSliceAng", "0")])
            case "ring": return XNode("doughnutChart", list + [value("holeSize", "50")])
            case "scatter": return XNode("scatterChart", [value("scatterStyle", look["chart:lines"] == "false" ? "marker" : "lineMarker")] + list + ids)
            case "bubble": return XNode("bubbleChart", list + ids)
            case "radar", "filled-radar": return XNode("radarChart", [value("radarStyle", k == "radar" ? "standard" : "filled")] + list + ids)
            // Vertical means that the axes are swapped.
            default: return XNode("barChart", [value("barDir", look["chart:vertical"] == "true" ? "bar" : "col"), value("grouping", grouping)] + list + [value("overlap", grouping == "clustered" ? "0" : "100"), value("gapWidth", "100")] + ids)
            }
        }
        func axis(_ dimension: String, _ name: String, _ id: String, _ other: String) -> XNode {
            let a = plot.all("axis").first { $0["chart:dimension"] == dimension }, l = chartLook(a)
            var parts = [value("axId", id), value("crossAx", other), value("delete", l["chart:visible"] == "false" || a == nil ? "1" : "0"), value("axPos", dimension == "x" ? "b" : "l")]
            var scaling: [XNode] = []
            if let v = l["chart:minimum"] { scaling.append(value("min", v)) }
            if let v = l["chart:maximum"] { scaling.append(value("max", v)) }
            parts.append(XNode("scaling", scaling))
            if let g = a?.all("grid"), g.contains(where: { $0["chart:class"] != "minor" }) { parts.append(XNode("majorGridlines")) }
            if let t = words(a?.first("title")) { parts.append(t) }
            return XNode(name, parts)
        }
        var chart: [XNode] = []
        if let t = words(c.first("title")) { chart.append(t) }
        chart.append(XNode("plotArea", groups + [axis("x", kind == "scatter" || kind == "bubble" ? "valAx" : "catAx", "1", "2"), axis("y", "valAx", "2", "1")]))
        if let l = c.first("legend") { chart.append(XNode("legend", [value("legendPos", ["start": "l", "top": "t", "bottom": "b"][l["chart:legend-position"] ?? ""] ?? "r")])) }
        return Chart.svg(XNode("chartSpace", [XNode("chart", chart)] + (styles.look("chart", c["chart:style-name"], "graphic-properties")["draw:fill"] == nil && styles.look("chart", c["chart:style-name"], "graphic-properties")["draw:fill-color"] == nil ? [] : [shape(c)])), w, h, drawing: drawing)
    }
}
