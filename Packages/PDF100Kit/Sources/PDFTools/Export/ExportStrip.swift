/// Works out how pages stack into tall pictures without passing what picture files and memory allow.
enum ExportStrip {
    struct Piece: Equatable { var item: Int; var top: Int; var height: Int }
    struct Part: Equatable { var height: Int; var pieces: [Piece] }
    struct Plan: Equatable { var width: Int; var parts: [Part]; var squeezed: Bool }

    /// JPEG stops at 65,535 pixels.
    static let longest = 65_000
    static let pixels = 40_000_000

    /// `ratios` are heights divided by widths. Every page gets the same width.
    static func plan(ratios: [Double], gap: Int, widest: Int) -> Plan {
        func heights(_ width: Int) -> [Int] { ratios.map { max(1, Int(($0 * Double(width)).rounded())) } }
        func total(_ width: Int) -> Int { heights(width).reduce(0, +) + gap * max(0, ratios.count - 1) }
        func fits(_ width: Int, _ height: Int) -> Bool { height <= longest && width * height <= pixels }
        var width = min(max(64, widest), 1600)
        // One picture is the point, so giving up some sharpness comes before splitting. Below this width text gets hard to read.
        let readable = min(width, 800)
        var trial = width
        while trial > readable, !fits(trial, total(trial)) { trial = max(readable, trial - 20) }
        if fits(trial, total(trial)) { width = trial }
        // A single page that is too long on its own has to get narrower in any case.
        var squeezed = false
        while width > 16, let tallest = heights(width).max(), !fits(width, tallest) { width = max(16, width * 9 / 10); squeezed = true }

        var parts: [Part] = [], open = Part(height: 0, pieces: [])
        for (i, h) in heights(width).enumerated() {
            let h = min(h, longest)
            let top = open.pieces.isEmpty ? 0 : open.height + gap
            if !open.pieces.isEmpty, !fits(width, top + h) {
                parts.append(open)
                open = Part(height: h, pieces: [Piece(item: i, top: 0, height: h)])
            } else {
                open.pieces.append(Piece(item: i, top: top, height: h))
                open.height = top + h
            }
        }
        if !open.pieces.isEmpty { parts.append(open) }
        return Plan(width: width, parts: parts, squeezed: squeezed)
    }
}
