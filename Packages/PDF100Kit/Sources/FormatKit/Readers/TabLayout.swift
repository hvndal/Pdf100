import Foundation

/// Tab stops for a web page, which knows none.
enum TabLayout {
    struct Stop { var at: Double; var kind = "left"; var leader = "none" }
    /// Text between two tabs, with a guess at its width.
    struct Segment { var html: String; var width: Double }

    static func arrange(_ segments: [Segment], _ stops: [Stop], first: Double, width: Double) -> String {
        let count = segments.count - 1, plain = segments.map(\.html).joined(separator: "\t")
        let usable = stops.filter { $0.at > max(first, 0) }.sorted { $0.at < $1.at }
        guard count > 0, let lastStop = usable.last else { return plain }
        if lastStop.kind == "right", count == 1 || usable.count == 1 && count < 4 || usable.count == count && usable.dropLast().allSatisfy({ $0.kind == "left" }) {
            // Text, dots, page number.
            let dots: String = switch lastStop.leader { case "dot", "middleDot": "border-bottom:1.2pt dotted currentColor;"; case "hyphen": "border-bottom:.75pt dashed currentColor;"; case "underscore", "heavy": "border-bottom:.75pt solid currentColor;"; default: "" }
            return "<span style=\"display:flex;align-items:baseline;max-width:100%;width:\(HTML.pt(min(lastStop.at, width) - min(first, 0)))\"><span style=\"flex:0 1 auto\">\(placed(segments.dropLast(), usable, first: first))</span><span style=\"flex:1 1 auto;min-width:6pt;margin:0 2pt;\(dots)\"></span><span style=\"flex:none;text-indent:0\">\(segments.last?.html ?? "")</span></span>"
        }
        if count == 2, lastStop.kind == "right", usable.count == 2, usable[0].kind == "center" {
            return "<span style=\"display:flex;width:\(HTML.pt(min(lastStop.at, width)));max-width:100%\">" + zip(segments, ["left", "center", "right"]).map { "<span style=\"flex:1 1 0;text-align:\($1)\">\($0.html)</span>" }.joined() + "</span>"
        }
        return usable.contains { ["left", "center", "right", "decimal"].contains($0.kind) } ? placed(segments[...], usable, first: first) : plain
    }
    /// Gives each stretch between two tabs the width up to its tab stop.
    private static func placed(_ segments: ArraySlice<Segment>, _ stops: [Stop], first: Double) -> String {
        var out = "", at = first
        for (i, s) in segments.enumerated() {
            guard i < segments.count - 1 else { out += s.html; break }
            // The width of the text is an estimate. If it's longer than the stop, the next stop is taken.
            guard let stop = stops.first(where: { $0.at > at + (s.html.isEmpty ? 0.5 : min(s.width, 200) * 0.7) }) else { out += s.html + "\t"; at += s.width + 36; continue }
            let ahead = segments[segments.startIndex + i + 1].width
            let target = stop.kind == "center" ? stop.at - ahead / 2 : stop.kind == "right" || stop.kind == "decimal" ? stop.at - ahead : stop.at
            out += "<span style=\"display:inline-block;text-indent:0;min-width:\(HTML.pt(max(target - at, 4)))\">\(s.html)</span>"
            at = max(target, at + 4)
        }
        return out
    }
}
