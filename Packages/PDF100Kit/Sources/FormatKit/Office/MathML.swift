import Foundation

/// Office equations as MathML, which web views draw by themselves.
enum MathML {
    static func html(_ n: XNode, block: Bool) -> String {
        "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"\(block ? "block" : "inline")\"><mrow>\(row(n))</mrow></math>"
    }
    private static func row(_ n: XNode?) -> String { n?.elements.map(item).joined() ?? "" }
    private static func group(_ n: XNode?) -> String { "<mrow>\(row(n))</mrow>" }

    private static func item(_ n: XNode) -> String {
        func p(_ name: String) -> XNode? { n.first(n.name + "Pr")?.first(name) }
        func char(_ name: String, _ standard: String) -> String { p(name).map { $0["val"] ?? "" } ?? standard }
        func op(_ s: String, _ extra: String = "") -> String { s.isEmpty ? "" : "<mo\(extra)>\(HTML.escape(s))</mo>" }
        switch n.name {
        case "r":
            let upright = n.at("rPr", "sty")?["val"] == "p" || n.at("rPr", "nor") != nil
            return tokens(n.all("t").map(\.string).joined(), upright: upright, words: n.at("rPr", "nor") != nil)
        case "f":
            switch p("type")?["val"] {
            case "lin": return group(n.first("num")) + op("/") + group(n.first("den"))
            case "noBar": return "<mfrac linethickness=\"0\">\(group(n.first("num")))\(group(n.first("den")))</mfrac>"
            default: return "<mfrac>\(group(n.first("num")))\(group(n.first("den")))</mfrac>"
            }
        case "sSup": return "<msup>\(group(n.first("e")))\(group(n.first("sup")))</msup>"
        case "sSub": return "<msub>\(group(n.first("e")))\(group(n.first("sub")))</msub>"
        case "sSubSup": return "<msubsup>\(group(n.first("e")))\(group(n.first("sub")))\(group(n.first("sup")))</msubsup>"
        case "sPre": return "<mmultiscripts>\(group(n.first("e")))<mprescripts/>\(group(n.first("sub")))\(group(n.first("sup")))</mmultiscripts>"
        case "rad":
            if p("degHide")?.isOn == true || n.first("deg")?.elements.contains(where: { $0.name != "ctrlPr" }) != true { return "<msqrt>\(row(n.first("e")))</msqrt>" }
            return "<mroot>\(group(n.first("e")))\(group(n.first("deg")))</mroot>"
        case "nary":
            let sign = op(char("chr", "∫"), " largeop=\"true\" movablelimits=\"false\""), under = p("limLoc")?["val"] != "subSup" && !"∫∬∭∮".contains(char("chr", "∫"))
            let sub = p("subHide")?.isOn != true, sup = p("supHide")?.isOn != true
            let tag = under ? (sub && sup ? "munderover" : sub ? "munder" : "mover") : (sub && sup ? "msubsup" : sub ? "msub" : "msup")
            let head = sub || sup ? "<\(tag)>\(sign)\(sub ? group(n.first("sub")) : "")\(sup ? group(n.first("sup")) : "")</\(tag)>" : sign
            return head + group(n.first("e"))
        case "d":
            let parts = n.all("e").map(group).joined(separator: op(char("sepChr", "|"), " separator=\"true\""))
            return "<mrow>\(op(char("begChr", "("), " fence=\"true\" stretchy=\"true\""))\(parts)\(op(char("endChr", ")"), " fence=\"true\" stretchy=\"true\""))</mrow>"
        case "func": return group(n.first("fName")) + op("\u{2061}") + group(n.first("e"))
        case "acc": return "<mover accent=\"true\">\(group(n.first("e")))\(op(char("chr", "\u{302}")))</mover>"
        case "bar": return p("pos")?["val"] == "bot" ? "<munder>\(group(n.first("e")))<mo>_</mo></munder>" : "<mover>\(group(n.first("e")))<mo>¯</mo></mover>"
        case "groupChr": return char("pos", "bot") == "top" ? "<mover>\(group(n.first("e")))\(op(char("chr", "⏟"), " stretchy=\"true\""))</mover>" : "<munder>\(group(n.first("e")))\(op(char("chr", "⏟"), " stretchy=\"true\""))</munder>"
        case "limLow": return "<munder>\(group(n.first("e")))\(group(n.first("lim")))</munder>"
        case "limUpp": return "<mover>\(group(n.first("e")))\(group(n.first("lim")))</mover>"
        case "m": return "<mtable>" + n.all("mr").map { "<mtr>" + $0.all("e").map { "<mtd>\(group($0))</mtd>" }.joined() + "</mtr>" }.joined() + "</mtable>"
        case "eqArr": return "<mtable columnalign=\"left\">" + n.all("e").map { "<mtr><mtd>\(group($0))</mtd></mtr>" }.joined() + "</mtable>"
        case "borderBox": return "<menclose notation=\"box\">\(row(n.first("e")))</menclose>"
        case "phant": return p("show")?.isOn == false ? "<mphantom>\(row(n.first("e")))</mphantom>" : group(n.first("e"))
        case "oMath", "oMathPara", "box", "e", "ins", "smartTag", "sdt", "sdtContent", "num", "den": return row(n)
        default: return ""
        }
    }
    private static func tokens(_ s: String, upright: Bool, words: Bool) -> String {
        if words { return "<mtext>\(HTML.escape(s).replacingOccurrences(of: " ", with: "&#160;"))</mtext>" }
        var out = "", c = Array(s), i = 0
        while i < c.count {
            if c[i].isNumber {
                var j = i
                while j < c.count, c[j].isNumber || ((c[j] == "." || c[j] == ",") && j + 1 < c.count && c[j + 1].isNumber) { j += 1 }
                out += "<mn>\(HTML.escape(String(c[i..<j])))</mn>"; i = j
            } else if c[i].isLetter {
                var j = i + 1
                // Function names stay together, variables stand alone.
                if upright { while j < c.count, c[j].isLetter { j += 1 } }
                out += "<mi\(upright ? " mathvariant=\"normal\"" : "")>\(HTML.escape(String(c[i..<j])))</mi>"; i = j
            } else {
                if c[i] == "&" { i += 1; continue }
                out += c[i].isWhitespace ? "<mspace width=\".28em\"/>" : "<mo>\(HTML.escape(c[i] == "-" ? "−" : String(c[i])))</mo>"
                i += 1
            }
        }
        c = []
        return out
    }
}
