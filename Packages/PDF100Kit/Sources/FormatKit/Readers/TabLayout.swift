import Foundation

/// Tab stops for a web page, which knows none.
enum TabLayout {
    struct Stop { var at: Double; var kind = "left"; var leader = "none" }
    /// Text between two tabs, with a guess at its width and the look of the tab that follows.
    struct Segment { var html: String; var width: Double; var tab = CSS() }

    static func arrange(_ segments: [Segment], _ stops: [Stop], first: Double, width: Double) -> String {
        let count = segments.count - 1, plain = segments.dropLast().map { $0.html + mark($0.tab) }.joined() + (segments.last?.html ?? "")
        let usable = stops.filter { $0.at > max(first, 0) }.sorted { $0.at < $1.at }
        guard count > 0, let lastStop = usable.last else { return plain }
        if lastStop.kind == "right", count == 1 || usable.count == 1 && count < 4 || usable.count == count && usable.dropLast().allSatisfy({ $0.kind == "left" }) {
            // Text, dots, page number.
            let dots = rule(lastStop.leader, segments[count - 1].tab)
            return "<span style=\"display:flex;align-items:baseline;max-width:100%;width:\(HTML.pt(min(lastStop.at, width) - min(first, 0)))\"><span style=\"flex:0 1 auto\">\(placed(segments.dropLast(), usable, first: first))</span><span style=\"flex:1 1 auto;min-width:6pt;margin:0 2pt;\(dots)\"></span><span style=\"flex:none;text-indent:0\">\(segments.last?.html ?? "")</span></span>"
        }
        if count == 2, lastStop.kind == "right", usable.count == 2, usable[0].kind == "center" {
            return "<span style=\"display:flex;width:\(HTML.pt(min(lastStop.at, width)));max-width:100%\">" + zip(segments, ["left", "center", "right"]).map { "<span style=\"flex:1 1 0;text-align:\($1)\">\($0.html)</span>" }.joined() + "</span>"
        }
        return usable.contains { ["left", "center", "right", "decimal"].contains($0.kind) } ? placed(segments[...], usable, first: first) : plain
    }
    /// The line that fills a tab: its own underline, or the leader of its stop.
    private static func rule(_ leader: String, _ tab: CSS) -> String {
        if let line = tab["text-decoration"], line.contains("underline") {
            let style = ["double", "dotted", "dashed"].first { line.contains($0) } ?? "solid"
            return "border-bottom:\(style == "double" ? "2.25" : ".75")pt \(style) \(tab["color"] ?? "currentColor");"
        }
        return switch leader { case "dot", "middleDot": "border-bottom:1.2pt dotted currentColor;"; case "hyphen": "border-bottom:.75pt dashed currentColor;"; case "underscore", "heavy": "border-bottom:.75pt solid currentColor;"; default: "" }
    }
    /// A tab without a stop. Browsers draw no underline below a tab at the end of a line, so an underlined one becomes a box.
    private static func mark(_ tab: CSS) -> String {
        let line = rule("none", tab)
        return line.isEmpty ? "\t" : "<span style=\"display:inline-block;width:36pt;\(line)\"></span>"
    }
    /// Gives each stretch between two tabs the width up to its tab stop.
    private static func placed(_ segments: ArraySlice<Segment>, _ stops: [Stop], first: Double) -> String {
        var out = "", at = first
        for (i, s) in segments.enumerated() {
            guard i < segments.count - 1 else { out += s.html; break }
            // The width of the text is an estimate. If it's longer than the stop, the next stop is taken.
            guard let stop = stops.first(where: { $0.at > at + (s.html.isEmpty ? 0.5 : min(s.width, 200) * 0.7) }) else { out += s.html + mark(s.tab); at += s.width + 36; continue }
            let ahead = segments[segments.startIndex + i + 1].width
            let target = stop.kind == "center" ? stop.at - ahead / 2 : stop.kind == "right" || stop.kind == "decimal" ? stop.at - ahead : stop.at
            let line = rule(stop.leader, s.tab), width = "text-indent:0;min-width:\(HTML.pt(max(target - at, 4)))"
            // A line runs from the end of the text to the stop.
            if line.isEmpty { out += "<span style=\"display:inline-block;\(width)\">\(s.html)</span>" } else {
                out += "<span style=\"display:inline-flex;align-items:baseline;max-width:100%;\(width)\">\(s.html.isEmpty ? "" : "<span style=\"flex:0 1 auto\">\(s.html)</span>")<span style=\"flex:1 1 auto;\(line)\"></span></span>"
            }
            at = max(target, at + 4)
        }
        return out
    }
}
