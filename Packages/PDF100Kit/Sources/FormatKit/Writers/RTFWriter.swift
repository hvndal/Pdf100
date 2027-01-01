import Foundation

public enum RTFWriter {
    public static func write(_ doc: RichDocument) throws -> Data {
        var w = Builder(doc)
        return Data(w.build().utf8)
    }

    private struct Builder {
        let doc: RichDocument
        var fonts = ["Helvetica"], colors: [String] = []
        var breakBefore = false
        var orderedLists = 0
        let page = Paper.size
        let margin = 72.0
        init(_ doc: RichDocument) { self.doc = doc }

        mutating func build() -> String {
            let blue = color("0563C1")
            var body = ""
            for p in doc.parts {
                switch p {
                case .list(let items):
                    if items.contains(where: \.ordered) { orderedLists += 1 }
                    var counters = [Int](repeating: 0, count: 9)
                    for i in items {
                        for l in (i.level + 1)..<10 where l < 9 { counters[l] = 0 }
                        counters[i.level] += 1
                        // Programs that don't know RTF lists show the text in \listtext instead.
                        let number = WordNumbering.text(counters[i.level], ["decimal", "lowerLetter", "lowerRoman"][i.level % 3])
                        let label = i.ordered ? "\(number)." : "\\u8226\\'95"
                        let indent = 720 * (i.level + 1), rtl = RichDocument.isRightToLeft(i.runs)
                        let side = rtl ? "\\rtlpar\\qr\\fi-360\\ri\(indent)\\lin\(indent)" : "\\fi-360\\li\(indent)\\lin\(indent)"
                        body += "{\\pard\(pageBreak())\\s7\\sa60\\ls\(i.ordered ? orderedLists + 1 : 1)\\ilvl\(i.level)\(side){\\listtext\\tab \(label)\\tab}\(runs(i.runs, rightToLeft: rtl))\\par}\n"
                    }
                case .block(let b): body += block(b, blue)
                }
            }
            var s = "{\\rtf1\\ansi\\ansicpg1252\\uc1\\deff0\n{\\fonttbl"
            for (i, f) in fonts.enumerated() {
                let family = HTML.font(f).hasSuffix("monospace") ? "\\fmodern" : HTML.font(f).hasSuffix("sans-serif") ? "\\fswiss" : "\\froman"
                s += "{\\f\(i)\(family)\\fcharset0 \(escape(f.replacingOccurrences(of: ";", with: "")));}"
            }
            s += "}\n{\\colortbl;"
            for c in colors { let v = UInt32(c, radix: 16) ?? 0; s += "\\red\(v >> 16 & 255)\\green\(v >> 8 & 255)\\blue\(v & 255);" }
            s += "}\n{\\stylesheet{\\s0 Normal;}"
            for l in 1...6 { s += "{\\s\(l)\\outlinelevel\(l - 1) heading \(l);}" }
            s += "{\\s7 List Paragraph;}}\n" + lists
            s += "{\\info{\\title \(escape(doc.title))}\(doc.author.isEmpty ? "" : "{\\author \(escape(doc.author))}")}\n"
            func twips(_ v: Double) -> Int { Int((v * 20).rounded()) }
            s += "\\paperw\(twips(page.width))\\paperh\(twips(page.height))\\margl\(twips(margin))\\margr\(twips(margin))\\margt\(twips(margin))\\margb\(twips(margin))\\widowctrl\\f0\\fs22\n"
            return s + body + "}"
        }

        var lists: String {
            func levels(_ make: (Int) -> String) -> String { (0..<9).map(make).joined() }
            var s = "{\\*\\listtable{\\list\\listtemplateid1\\listhybrid"
            s += levels { "{\\listlevel\\levelnfc23\\levelnfcn23\\leveljc0\\levelfollow0\\levelstartat1{\\leveltext\\'01\\u8226\\'95;}{\\levelnumbers;}\\fi-360\\li\(720 * ($0 + 1))}" } + "\\listid1}"
            var overrides = "{\\listoverride\\listid1\\listoverridecount0\\ls1}"
            for i in 0..<orderedLists {
                let id = i + 2
                s += "{\\list\\listtemplateid\(id)\\listhybrid" + levels { l in
                    let format = [0, 4, 2][l % 3]
                    return "{\\listlevel\\levelnfc\(format)\\levelnfcn\(format)\\leveljc0\\levelfollow0\\levelstartat1{\\leveltext\\'02\\'0\(l).;}{\\levelnumbers\\'01;}\\fi-360\\li\(720 * (l + 1))}"
                } + "\\listid\(id)}"
                overrides += "{\\listoverride\\listid\(id)\\listoverridecount0\\ls\(id)}"
            }
            return s + "}\n{\\*\\listoverridetable\(overrides)}\n"
        }

        mutating func color(_ hex: String) -> Int {
            if let i = colors.firstIndex(of: hex) { return i + 1 }
            colors.append(hex)
            return colors.count
        }
        mutating func font(_ name: String) -> Int {
            if let i = fonts.firstIndex(of: name) { return i }
            fonts.append(name)
            return fonts.count - 1
        }
        mutating func pageBreak() -> String { defer { breakBefore = false }; return breakBefore ? "\\pagebb" : "" }

        mutating func block(_ b: RichDocument.Block, _ blue: Int) -> String {
            switch b {
            case .heading(let level, let r):
                let l = min(max(level, 1), 6)
                let size = [40, 32, 28, 24, 22, 22][l - 1], rtl = RichDocument.isRightToLeft(r)
                let side = rtl ? "\\rtlpar\\qr\\ab\\afs\(size)" : ""
                return "{\\pard\(pageBreak())\\s\(l)\\outlinelevel\(l - 1)\\keepn\\sb\(l == 1 ? 360 : 240)\\sa100\\b\\fs\(size)\(side) \(runs(r, rightToLeft: rtl))\\par}\n"
            case .paragraph(let r, let alignment):
                let rtl = RichDocument.isRightToLeft(r)
                let q = switch alignment { case .left: rtl ? "\\qr" : "\\ql"; case .center: "\\qc"; case .right: "\\qr"; case .justify: "\\qj" }
                return "{\\pard\(pageBreak())\(rtl ? "\\rtlpar" : "")\(q)\\sa140\\sl264\\slmult1 \(runs(r, rightToLeft: rtl))\\par}\n"
            case .listItem(let r, _, _): return "{\\pard\\sa140 \(runs(r, rightToLeft: RichDocument.isRightToLeft(r)))\\par}\n"
            case .pageBreak: breakBefore = true; return ""
            case .image(let id, let width, let height):
                guard let d = doc.images[id], let t = Picture.type(d), t == "png" || t == "jpg" else { return "" }
                let size = RichDocument.fit(width, height, data: d, maxWidth: page.width - 2 * margin, maxHeight: page.height - 2 * margin - 20)
                let pixels = Picture.size(d) ?? (Int(size.width), Int(size.height))
                let gw = Int((size.width * 20).rounded()), gh = Int((size.height * 20).rounded())
                // Sizes in the file are hundredths of a millimeter at 96 dpi, the goal is twips.
                return "{\\pard\(pageBreak())\\sa140{\\pict\\\(t == "png" ? "pngblip" : "jpegblip")\\picw\(pixels.width * 2646 / 100)\\pich\(pixels.height * 2646 / 100)\\picwgoal\(gw)\\pichgoal\(gh)\n\(hex(d))}\\par}\n"
            case .table(let rows, let header): return table(rows, header)
            }
        }

        mutating func table(_ rows: [[[RichDocument.Run]]], _ header: Bool) -> String {
            let shares = RichDocument.columnShares(rows)
            guard !shares.isEmpty else { return "" }
            var s = breakBefore ? "{\\pard\(pageBreak())\\par}\n" : ""
            let total = (page.width - 2 * margin) * 20
            let shade = color("F2F2F2"), edge = color("A6A6A6"), mirrored = RichDocument.isRightToLeft(rows)
            for (i, row) in rows.enumerated() {
                let isHeader = header && i == 0
                s += "{\\trowd\(mirrored ? "\\rtlrow" : "")\\trgaph108\\trkeep\(isHeader ? "\\trhdr" : "")"
                var right = 0.0
                for share in shares {
                    right += share * total
                    s += ["t", "l", "b", "r"].map { "\\clbrdr\($0)\\brdrs\\brdrw10\\brdrcf\(edge)" }.joined() + (isHeader ? "\\clcbpat\(shade)" : "") + "\\cellx\(Int(right.rounded()))"
                }
                for c in shares.indices {
                    var cell = c < row.count ? row[c] : []
                    if isHeader { for k in cell.indices { cell[k].bold = true } }
                    let rtl = RichDocument.isRightToLeft(cell) || mirrored && !LayoutBidi.isLTR(cell.plainText)
                    s += "\\pard\\intbl\(rtl ? "\\rtlpar\\qr" : "")\\sb40\\sa40 {\(runs(cell, rightToLeft: rtl))}\\cell"
                }
                s += "\\row}\n"
            }
            return s + "{\\pard\\sa100\\par}\n"
        }

        mutating func runs(_ list: [RichDocument.Run], rightToLeft: Bool) -> String {
            var out = ""
            for r in list.merged {
                var p = ""
                if let f = r.font, !f.isEmpty { p += "\\f\(font(f))" }
                if let s = r.size, s.isFinite { p += "\\fs\(Int((min(max(s, 1), 1638) * 2).rounded()))" }
                if r.bold { p += "\\b" }
                if r.italic { p += "\\i" }
                if r.underline || r.target != nil { p += "\\ul" }
                if let c = r.target != nil ? "0563C1" : r.hexColor { p += "\\cf\(color(c))" }
                // Right-to-left text has its own size and style words in RTF.
                var other = ""
                if let s = r.size, s.isFinite { other += "\\afs\(Int((min(max(s, 1), 1638) * 2).rounded()))" }
                if let f = r.font, !f.isEmpty { other = "\\af\(font(f))" + other }
                if r.bold { other += "\\ab" }
                if r.italic { other += "\\ai" }
                let text = RichDocument.directions(r.text, base: rightToLeft).map { part in
                    let words = part.rightToLeft ? "\\rtlch" + other + "\\ltrch" + p + "\\rtlch" : p
                    return "{\(words)\(words.isEmpty ? "" : " ")\(escape(part.text))}"
                }.joined()
                if let t = r.target { out += "{\\field{\\*\\fldinst{HYPERLINK \"\(escape(t))\"}}{\\fldrslt\(text)}}" } else { out += text }
            }
            return out
        }

        func escape(_ s: String) -> String {
            var out = ""
            out.reserveCapacity(s.utf8.count)
            for u in s.utf16 {
                switch u {
                case 0x5C: out += "\\\\"
                case 0x7B: out += "\\{"
                case 0x7D: out += "\\}"
                case 9: out += "\\tab "
                case 10: out += "\\line "
                case 0xA0: out += "\\~"
                case 32...126: out.unicodeScalars.append(Unicode.Scalar(UInt8(u)))
                case 0..<32, 127: break
                // Negative above 32767: RTF numbers are signed 16 bit. "?" is for readers without Unicode.
                default: out += "\\u\(Int16(bitPattern: u))?"
                }
            }
            return out
        }
        private func hex(_ d: Data) -> String {
            let digits = Array("0123456789abcdef".utf8)
            var out: [UInt8] = []
            out.reserveCapacity(d.count * 2 + d.count / 64)
            for (i, b) in d.enumerated() {
                if i > 0, i % 64 == 0 { out.append(10) }
                out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)])
            }
            return String(decoding: out, as: UTF8.self)
        }
    }
}
