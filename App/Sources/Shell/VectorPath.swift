import Foundation

/// Reads the small part of the SVG path language the logo uses: M, L, H, V, Q and Z with absolute numbers.
enum VectorPath {
    enum Step: Equatable {
        case move(Double, Double), line(Double, Double), quad(cx: Double, cy: Double, x: Double, y: Double), close
    }
    static func parse(_ text: String) -> [Step] {
        var steps: [Step] = [], numbers: [Double] = [], command: Character = " ", x = 0.0, y = 0.0
        func flush() {
            var n = numbers[...]
            func take() -> Double { n.popFirst() ?? 0 }
            switch command {
            case "M", "L":
                var first = command == "M"
                while n.count >= 2 { x = take(); y = take(); steps.append(first ? .move(x, y) : .line(x, y)); first = false }
            case "H": while !n.isEmpty { x = take(); steps.append(.line(x, y)) }
            case "V": while !n.isEmpty { y = take(); steps.append(.line(x, y)) }
            case "Q": while n.count >= 4 { let cx = take(), cy = take(); x = take(); y = take(); steps.append(.quad(cx: cx, cy: cy, x: x, y: y)) }
            case "Z": steps.append(.close)
            default: break
            }
            numbers = []
        }
        var word = ""
        func endWord() { if let v = Double(word) { numbers.append(v) }; word = "" }
        for c in text {
            if c.isLetter { endWord(); flush(); command = c } else if c == "-" { endWord(); word = "-" } else if c.isNumber || c == "." { word.append(c) } else { endWord() }
        }
        endWord(); flush()
        return steps
    }
}
