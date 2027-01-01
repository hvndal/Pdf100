import Foundation

/// The fillable form of a document: reading, filling, drawing and creating fields.
public final class PDFForm {
    public enum Kind: Equatable { case text(multiline: Bool), checkbox, radio([String]), choice([String]), signature, button }
    public struct Widget { public let object: PDFObject; public let page: Int; public let rect: ContentRect; public let state: String? }
    public struct Field {
        /// Fully qualified.
        public let name: String
        public let object: PDFObject
        public let kind: Kind
        public let flags: Int
        public var value: String
        public let widgets: [Widget]
        /// The description meant for people, if the author wrote one.
        public let title: String?
        public var isReadOnly: Bool { flags & 1 != 0 }
        public let maxLength: Int?
        /// Stored value for each radio option or list choice.
        let exports: [String]
        var isComb: Bool { flags & (1 << 24) != 0 && flags & (1 << 12) == 0 && flags & (1 << 13) == 0 && (maxLength ?? 0) > 0 }
        var isPassword: Bool { flags & (1 << 13) != 0 }
        var isCombo: Bool { flags & (1 << 17) != 0 }
        var isEditable: Bool { isCombo && flags & (1 << 18) != 0 }
        public var allowsSeveral: Bool { flags & (1 << 21) != 0 }
    }
    public enum Problem: Error, Equatable { case notAnOption(field: String, value: String), unknown(String) }

    public let document: QPDFDocument
    public private(set) var fields: [Field] = []
    public var acroForm: PDFObject? { document.root["/AcroForm"] }
    public var hasXFA: Bool { acroForm?["/XFA"] != nil }
    public var hasCalculations: Bool { (acroForm?["/CO"]?.count ?? 0) > 0 }

    public init(_ document: QPDFDocument) {
        self.document = document
        guard document.root["/AcroForm"]?.isDictionary == true else { return }
        var order: [String] = [], found: [String: (object: PDFObject, widgets: [Widget])] = [:]
        for p in 0..<document.pageCount {
            for a in document.page(p)["/Annots"]?.array ?? [] where a["/Subtype"]?.name == "/Widget" {
                guard let rect = ContentRect(a["/Rect"]?.numbers) else { continue }
                var owner = a, depth = 0
                while owner["/T"] == nil, let up = owner["/Parent"], depth < 32 { owner = up; depth += 1 }
                let name = PDFForm.name(owner)
                guard !name.isEmpty else { continue }
                if found[name] == nil { order.append(name); found[name] = (owner, []) }
                found[name]?.widgets.append(Widget(object: a, page: p, rect: rect, state: PDFForm.onState(a)))
            }
        }
        fields = order.compactMap { n in found[n].flatMap { PDFForm.field(n, $0.object, $0.widgets) } }
    }
    static func name(_ field: PDFObject) -> String {
        var parts: [String] = [], node: PDFObject? = field, depth = 0
        while let f = node, depth < 32 { if let t = f["/T"]?.string { parts.append(t) }; node = f["/Parent"]; depth += 1 }
        return parts.reversed().joined(separator: ".")
    }
    static func onState(_ w: PDFObject) -> String? {
        for key in ["/N", "/D"] { if let d = w["/AP"]?[key], d.isDictionary, !d.isStream, let k = d.keys.first(where: { $0 != "/Off" }) { return String(k.dropFirst()) } }
        if let s = w["/AS"]?.name, s != "/Off" { return String(s.dropFirst()) }
        return nil
    }
    private static func text(_ v: PDFObject?) -> String {
        guard let v else { return "" }
        if v.isStream { return v.streamData().map { String(decoding: $0, as: UTF8.self) } ?? "" }
        return v.string ?? v.name.map { String($0.dropFirst()) } ?? ""
    }
    private static func field(_ name: String, _ o: PDFObject, _ widgets: [Widget]) -> Field? {
        let flags = o.inherited("/Ff")?.int ?? 0, v = o.inherited("/V")
        var title = o["/TU"]?.string ?? widgets.lazy.compactMap { $0.object["/TU"]?.string }.first
        if title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { title = nil }
        func make(_ kind: Kind, _ value: String, exports: [String] = []) -> Field {
            Field(name: name, object: o, kind: kind, flags: flags, value: value, widgets: widgets, title: title, maxLength: o.inherited("/MaxLen")?.int, exports: exports)
        }
        switch o.inherited("/FT")?.name ?? widgets.first?.object.inherited("/FT")?.name {
        case "/Tx": return make(.text(multiline: flags & (1 << 12) != 0), text(v))
        case "/Sig": return make(.signature, v == nil ? "" : "Signed")
        case "/Btn":
            if flags & (1 << 16) != 0 { return make(.button, "") }
            var states: [String] = []
            for w in widgets { if let s = w.state, !states.contains(s) { states.append(s) } }
            let now = text(v), current = states.contains(now) ? now : widgets.lazy.compactMap { w in w.object["/AS"]?.name }.map { String($0.dropFirst()) }.first { states.contains($0) } ?? ""
            // Boxes that share a name but not a state work like radio buttons.
            guard flags & (1 << 15) != 0 || states.count > 1 else { return make(.checkbox, current.isEmpty ? "Off" : "On", exports: states) }
            var labels = states.map(PDFName.readable)
            if Set(labels).count < labels.count { labels = states }
            if let opt = o.inherited("/Opt")?.array {
                let named = states.enumerated().map { i, s in Int(s).flatMap { $0 < opt.count ? opt[$0].string : nil } ?? s }
                if Set(named).count == named.count { labels = named }
            }
            return make(.radio(labels), states.firstIndex(of: current).map { labels[$0] } ?? "", exports: states)
        case "/Ch":
            let opt = (o.inherited("/Opt")?.array ?? []).map { e -> (String, String) in
                if e.isArray, e.count >= 2 { return (text(e[0]), text(e[1])) }
                return (text(e), text(e))
            }
            let chosen = v?.isArray == true ? (v?.array ?? []).map { text($0) } : v == nil ? [] : [text(v)]
            return make(.choice(opt.map(\.1)), chosen.map { c in opt.first { $0.0 == c }?.1 ?? c }.joined(separator: "\n"), exports: opt.map(\.0))
        default: return nil
        }
    }

    // MARK: Filling

    /// Sets a field. Checkboxes take "On" and "Off", radio buttons and lists one of their options, or nothing. Lists that allow it take several options, one per line.
    /// - Returns: The value as stored; shorter than asked if the field limits its length.
    @discardableResult
    public func set(_ name: String, to value: String, setter: TextSetter) throws -> String {
        guard let i = fields.firstIndex(where: { $0.name == name }) else { throw Problem.unknown(name) }
        let f = fields[i], o = f.object
        var stored = value
        switch f.kind {
        case .signature, .button: return f.value
        case .text:
            if let m = f.maxLength, m > 0, value.count > m { stored = String(value.prefix(m)) }
            o["/V"] = document.newString(stored)
            o["/RV"] = nil
            if f.widgets.allSatisfy({ $0.object["/T"] == nil }) { for w in f.widgets { w.object["/V"] = nil } }
        case .checkbox:
            let on = value.lowercased() == "on"
            stored = on ? "On" : "Off"
            let state = f.exports.first ?? "Yes"
            for w in f.widgets { try setState(w.object, on ? w.state ?? state : nil, fallback: state, field: f, setter: setter) }
            o["/V"] = document.newName(on ? state : "Off")
        case let .radio(options):
            var state: String?
            if !value.isEmpty, value != "Off" {
                guard let k = options.firstIndex(of: value) ?? f.exports.firstIndex(of: value) else { throw Problem.notAnOption(field: name, value: value) }
                state = f.exports[k]; stored = options[k]
            } else { stored = "" }
            for w in f.widgets { try setState(w.object, w.state != nil && w.state == state ? state : nil, fallback: w.state ?? "Yes", field: f, setter: setter) }
            o["/V"] = document.newName(state ?? "Off")
        case let .choice(options):
            var picks: [String] = []
            for v in f.allowsSeveral ? value.split(separator: "\n").map(String.init) : value.isEmpty ? [] : [value] {
                if let k = options.firstIndex(of: v) ?? f.exports.firstIndex(of: v) { picks.append(f.exports[k]) } else if f.isEditable { picks.append(v) } else { throw Problem.notAnOption(field: name, value: v) }
            }
            if picks.isEmpty { o["/V"] = nil; o["/I"] = nil } else if picks.count == 1 { o["/V"] = document.newString(picks[0]) } else {
                let a = document.newArray(); for p in picks { a.append(document.newString(p)) }; o["/V"] = a
            }
            let indices = picks.compactMap { f.exports.firstIndex(of: $0) }.sorted()
            o["/I"] = indices.isEmpty || f.isCombo ? nil : document.newArray(numbers: indices.map(Double.init))
        }
        fields[i].value = stored
        if case .text = f.kind { try draw(fields[i], setter: setter) } else if case .choice = f.kind { try draw(fields[i], setter: setter) }
        return stored
    }
    /// Call after the last change: the appearances are complete, so readers must not redo them, and an XFA copy of the form would now disagree.
    public func finish(setter: TextSetter) throws {
        let redo = acroForm?["/NeedAppearances"]?.bool == true
        for f in fields {
            switch f.kind {
            case .text, .choice: if redo || f.widgets.contains(where: { $0.object["/AP"]?["/N"] == nil }) { try draw(f, setter: setter) }
            case .checkbox, .radio:
                for w in f.widgets where w.object["/AP"]?["/N"] == nil {
                    let s = w.object["/AS"]?.name.map { String($0.dropFirst()) }
                    try setState(w.object, s == "Off" ? nil : s, fallback: w.state ?? "Yes", field: f, setter: setter)
                }
            default: break
            }
        }
        acroForm?["/NeedAppearances"] = nil
        acroForm?["/XFA"] = nil
    }

    // MARK: Drawing

    struct Look { var width, height: Double; var border: Double; var background, line: [Double]?; var style: String; var matrix: PDFMatrix }
    private func look(_ w: PDFObject) -> Look? {
        guard let r = ContentRect(w["/Rect"]?.numbers), r.width > 0, r.height > 0 else { return nil }
        let mk = w["/MK"], turn = (((mk?["/R"]?.int ?? 0) % 360) + 360) % 360
        let line = mk?["/BC"]?.numbers.flatMap { $0.isEmpty ? nil : $0 }
        var border = w["/BS"]?["/W"]?.double ?? { let b = w["/Border"]?.array; return (b?.count ?? 0) >= 3 ? b?[2].double : nil }() ?? 1
        if line == nil { border = 0 }
        let size = turn % 180 == 0 ? (r.width, r.height) : (r.height, r.width)
        let matrix: PDFMatrix = switch turn { case 90: PDFMatrix(0, 1, -1, 0, r.width, 0); case 180: PDFMatrix(-1, 0, 0, -1, r.width, r.height); case 270: PDFMatrix(0, -1, 1, 0, 0, r.height); default: .identity }
        return Look(width: size.0, height: size.1, border: max(0, border), background: mk?["/BG"]?.numbers.flatMap { $0.isEmpty ? nil : $0 }, line: line, style: w["/BS"]?["/S"]?.name ?? "/S", matrix: matrix)
    }
    private func frame(_ k: Look, round: Bool = false) -> String {
        var out = "", b = k.border
        let whole = ContentRect(left: 0, bottom: 0, right: k.width, top: k.height)
        if let c = Draw.color(k.background, stroke: false) { out += c + " " + (round ? Draw.ellipse(whole) : Draw.n(0, 0, k.width, k.height) + " re") + " f\n" }
        if let c = Draw.color(k.line, stroke: true), b > 0 {
            b = min(b, min(k.width, k.height) / 2)
            out += "q " + c + " \(PDFNumber.text(b)) w " + (k.style == "/D" ? "[3] 0 d " : "")
            if round { out += Draw.ellipse(whole.inset(b / 2)) + " S Q\n" } else if k.style == "/U" { out += Draw.n(0, b / 2) + " m " + Draw.n(k.width, b / 2) + " l S Q\n" } else { out += Draw.n(b / 2, b / 2, k.width - b, k.height - b) + " re S Q\n" }
        }
        return out
    }
    struct TextLook { var font: ContentFont?; var style = ContentStyle(); var size = 0.0; var color = "0 g" }
    private func textLook(_ f: Field, _ w: PDFObject) -> TextLook {
        var out = TextLook()
        let da = w["/DA"]?.string ?? w.inherited("/DA")?.string ?? f.object.inherited("/DA")?.string ?? acroForm?["/DA"]?.string ?? ""
        for op in ContentLexer.operators(in: Array(da.utf8)).operators {
            switch op.name {
            case "Tf":
                out.size = abs(op.operands.last?.number ?? 0)
                guard let name = op.operands.first?.name else { break }
                if let o = acroForm?["/DR"]?["/Font"]?[name] ?? w["/AP"]?["/N"]?["/Resources"]?["/Font"]?[name] {
                    let font = ContentFont(o)
                    out.font = font; out.style = ContentStyle(font)
                } else {
                    let n = name.lowercased()
                    out.style = ContentStyle(isBold: n.contains("bold") || n.hasSuffix("bo"), isSerif: n.hasPrefix("/ti"), isFixedPitch: n.hasPrefix("/co"))
                }
            case "g", "rg", "k": out.color = op.operands.compactMap(\.number).map(PDFNumber.text).joined(separator: " ") + " " + op.name
            default: break
            }
        }
        return out
    }

    /// Draws a text, list or menu field with its current value.
    func draw(_ f: Field, setter: TextSetter) throws {
        for w in f.widgets {
            guard let k = look(w.object) else { continue }
            let t = textLook(f, w.object)
            setter.reset()
            var body = ""
            if case let .choice(options) = f.kind, !f.isCombo { body = try list(f, options, k, t, setter) } else { body = try text(f, k, t, setter) }
            let content = frame(k) + "/Tx BMC\n" + body + "EMC"
            let form = Draw.form(document, content, box: ContentRect(left: 0, bottom: 0, right: k.width, top: k.height), matrix: k.matrix, resources: setter.resources())
            w.object["/AP"] = document.newDictionary(["/N": form])
        }
        setter.reset()
    }
    private func text(_ f: Field, _ k: Look, _ t: TextLook, _ setter: TextSetter) throws -> String {
        var value = f.value
        if f.isPassword { value = String(repeating: "*", count: value.count) }
        guard !value.isEmpty else { return "" }
        let multiline = f.kind == .text(multiline: true), pad = max(1, k.border) * (k.style == "/B" || k.style == "/I" ? 2 : 1)
        let inner = max(1, k.width - 2 * pad - 2), up = t.font.map { $0.ascent } ?? 0.75, down = t.font.map { $0.descent } ?? -0.22
        let tall = up - down, align = f.object.inherited("/Q")?.int ?? f.widgets.first?.object["/Q"]?.int ?? acroForm?["/Q"]?.int ?? 0
        var size = t.size, out = "q \(Draw.n(pad, pad, max(0, k.width - 2 * pad), max(0, k.height - 2 * pad))) re W n\nBT \(t.color)\n"
        var pen = (0.0, 0.0)
        func place(_ x: Double, _ y: Double) { out += Draw.n(x - pen.0, y - pen.1) + " Td "; pen = (x, y) }
        func middle(_ size: Double) -> Double { (k.height - tall * size) / 2 - down * size }

        if f.isComb, let n = f.maxLength {
            let cell = k.width / Double(n)
            if size == 0 { size = max(4, min((k.height - 2 * pad) / tall, cell * 1.3)) }
            let skip = align == 1 ? (n - value.count) / 2 : align == 2 ? n - value.count : 0
            for (i, ch) in value.enumerated() {
                let l = try setter.line(String(ch), font: t.font, style: t.style)
                place(cell * (Double(i + skip) + 0.5) - l.width * size / 2, middle(size))
                out += setter.syntax(l, size: size) + "\n"
            }
            return out + "ET Q\n"
        }
        let left = pad + 1
        func x(_ l: TextSetter.Line) -> Double { align == 1 ? left + (inner - l.width * size) / 2 : align == 2 ? left + inner - l.width * size : left }
        if multiline {
            var lines: [TextSetter.Line] = []
            if size == 0 {
                size = 12
                while true {
                    lines = try setter.wrap(value, font: t.font, style: t.style, size: size, width: inner)
                    if Double(lines.count) * tall * size * 1.08 <= k.height - 2 * pad - 2 || size <= 4 { break }
                    size -= 0.5
                }
            } else { lines = try setter.wrap(value, font: t.font, style: t.style, size: size, width: inner) }
            var y = k.height - pad - 1 - up * size
            for l in lines { place(x(l), y); out += setter.syntax(l, size: size) + "\n"; y -= tall * size * 1.08 }
        } else {
            let l = try setter.line(value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " "), font: t.font, style: t.style)
            if size == 0 { size = max(4, min((k.height - 2 * pad) / tall * 0.9, 144, l.width > 0 ? inner / l.width : 144)) }
            place(x(l), middle(size))
            out += setter.syntax(l, size: size) + "\n"
        }
        return out + "ET Q\n"
    }
    private func list(_ f: Field, _ options: [String], _ k: Look, _ t: TextLook, _ setter: TextSetter) throws -> String {
        let pad = max(1, k.border), size = t.size == 0 ? 12 : t.size, up = t.font?.ascent ?? 0.75, down = t.font?.descent ?? -0.22, row = (up - down) * size * 1.1
        let chosen = Set(f.value.split(separator: "\n").map(String.init)), shown = max(1, Int((k.height - 2 * pad) / row))
        var top = f.object["/TI"]?.int ?? 0
        if let first = options.firstIndex(where: chosen.contains), first < top || first >= top + shown { top = first }
        top = max(0, min(top, options.count - 1))
        f.object["/TI"] = document.newInt(top)
        var out = "q \(Draw.n(pad, pad, max(0, k.width - 2 * pad), max(0, k.height - 2 * pad))) re W n\n"
        for (i, o) in options.enumerated().dropFirst(top).prefix(shown + 1) {
            let y = k.height - pad - Double(i - top + 1) * row
            if chosen.contains(o) { out += "0.6 0.75686 0.8549 rg \(Draw.n(pad, y, k.width - 2 * pad, row)) re f\n" }
            out += "BT \(t.color) \(Draw.n(pad + 2, y - down * size)) Td " + setter.syntax(try setter.line(o, font: t.font, style: t.style), size: size) + " ET\n"
        }
        return out + "Q\n"
    }

    /// Switches a checkbox or radio button, drawing its states if the file has none.
    private func setState(_ w: PDFObject, _ state: String?, fallback: String, field f: Field, setter: TextSetter) throws {
        let normal = w["/AP"]?["/N"]
        if normal == nil || normal?.isStream == true || normal?.has("/" + fallback) != true {
            let round: Bool
            if case .radio = f.kind { round = f.flags & (1 << 15) != 0 } else { round = false }
            try drawBox(w, state: fallback, round: round, setter: setter)
        }
        w["/AS"] = document.newName(state ?? "Off")
    }
    func drawBox(_ w: PDFObject, state: String, round: Bool, setter: TextSetter) throws {
        guard let k = look(w) else { return }
        let mark = w["/MK"]?["/CA"]?.string?.first ?? (round ? "l" : "4")
        let whole = ContentRect(left: 0, bottom: 0, right: k.width, top: k.height), side = min(k.width, k.height), pad = max(k.border, side * 0.08)
        let r = ContentRect(left: k.width / 2 - side / 2 + pad, bottom: k.height / 2 - side / 2 + pad, right: k.width / 2 + side / 2 - pad, top: k.height / 2 + side / 2 - pad)
        var color = "0 g"
        for op in ContentLexer.operators(in: Array((w.inherited("/DA")?.string ?? "").utf8)).operators where ["g", "rg", "k"].contains(op.name) { color = op.operands.compactMap(\.number).map(PDFNumber.text).joined(separator: " ") + " " + op.name }
        func p(_ x: Double, _ y: Double) -> String { Draw.n(r.left + x * r.width, r.bottom + y * r.height) }
        let shape: String
        switch mark {
        case "l": shape = Draw.ellipse(r.inset(r.width * 0.2)) + " f"
        case "8": shape = "\(PDFNumber.text(side * 0.11)) w 1 J \(color.replacingOccurrences(of: " g", with: " G").replacingOccurrences(of: " rg", with: " RG").replacingOccurrences(of: " k", with: " K")) \(p(0.18, 0.18)) m \(p(0.82, 0.82)) l \(p(0.18, 0.82)) m \(p(0.82, 0.18)) l S"
        case "n": shape = Draw.n(r.left + r.width * 0.2, r.bottom + r.height * 0.2, r.width * 0.6, r.height * 0.6) + " re f"
        case "u": shape = "\(p(0.5, 0.95)) m \(p(0.9, 0.5)) l \(p(0.5, 0.05)) l \(p(0.1, 0.5)) l h f"
        case "H":
            shape = (0..<10).map { i -> String in
                let a = Double.pi / 2 + Double(i) * Double.pi / 5, q = i % 2 == 0 ? 0.5 : 0.2
                return p(0.5 + q * cos(a), 0.5 + q * sin(a)) + (i == 0 ? " m" : " l")
            }.joined(separator: " ") + " h f"
        default: shape = "\(p(0.12, 0.52)) m \(p(0.24, 0.62)) l \(p(0.4, 0.38)) l \(p(0.8, 0.92)) l \(p(0.9, 0.84)) l \(p(0.42, 0.08)) l h f"
        }
        let states = document.newDictionary()
        states["/" + state] = Draw.form(document, frame(k, round: round) + "q \(color) \(shape) Q", box: whole, matrix: k.matrix)
        states["/Off"] = Draw.form(document, frame(k, round: round), box: whole, matrix: k.matrix)
        w["/AP"] = document.newDictionary(["/N": states])
    }

    // MARK: Creating

    public struct NewField { public var name: String; public var title: String; public var page: Int; public var rect: ContentRect; public var isCheckbox, isMultiline: Bool
        /// Number of single letter boxes, for fields made of them.
        public var comb: Int?
        public init(name: String, title: String, page: Int, rect: ContentRect, isCheckbox: Bool = false, isMultiline: Bool = false, comb: Int? = nil) { self.comb = comb; self.name = name; self.title = title; self.page = page; self.rect = rect; self.isCheckbox = isCheckbox; self.isMultiline = isMultiline } }

    /// Adds empty fields. Names already in use get a number.
    public static func add(_ list: [NewField], to document: QPDFDocument, setter: TextSetter) throws {
        let drawer = PDFForm(document), existing = Set(drawer.fields.map(\.name))
        let form = document.root["/AcroForm"] ?? document.makeIndirect(document.newDictionary())
        document.root["/AcroForm"] = form
        if form["/Fields"]?.isArray != true { form["/Fields"] = document.newArray() }
        if form["/DR"]?.isDictionary != true { form["/DR"] = document.newDictionary() }
        if form["/DR"]?["/Font"]?.isDictionary != true { form["/DR"]?["/Font"] = document.newDictionary() }
        if form["/DR"]?["/Font"]?["/Helv"] == nil { form["/DR"]?["/Font"]?["/Helv"] = try setter.standardFont(ContentStyle()).object }
        if form["/DA"] == nil { form["/DA"] = document.newBytes(Data("/Helv 0 Tf 0 g".utf8)) }
        var used = existing
        for n in list {
            // A period would split the name into levels.
            let base = n.name.replacingOccurrences(of: ".", with: " ").trimmingCharacters(in: .whitespaces)
            var name = base.isEmpty ? "Field" : base, k = 2
            while used.contains(name) { name = "\(base.isEmpty ? "Field" : base) \(k)"; k += 1 }
            used.insert(name)
            let page = document.page(n.page), size = n.isMultiline ? 0 : min(12, max(4, (n.rect.height - 2) / 1.2))
            let w = document.makeIndirect(document.newDictionary([
                "/Type": document.newName("Annot"), "/Subtype": document.newName("Widget"), "/FT": document.newName(n.isCheckbox ? "Btn" : "Tx"),
                "/T": document.newString(name), "/TU": document.newString(n.title.isEmpty ? name : n.title), "/F": document.newInt(4), "/P": page,
                "/Rect": document.newArray(numbers: n.rect.numbers), "/DA": document.newBytes(Data("/Helv \(PDFNumber.text(size)) Tf 0 g".utf8)),
            ]))
            let turn = PageGeometry(page: page).rotation
            if turn != 0 { w["/MK"] = document.newDictionary(["/R": document.newInt(turn)]) }
            if n.isMultiline { w["/Ff"] = document.newInt(1 << 12) }
            if let c = n.comb { w["/Ff"] = document.newInt(1 << 24); w["/MaxLen"] = document.newInt(c) }
            if n.isCheckbox {
                w["/V"] = document.newName("Off"); w["/AS"] = document.newName("Off")
                try drawer.drawBox(w, state: "Yes", round: false, setter: setter)
            } else {
                let r = n.rect, turned = turn % 180 != 0, bw = turned ? r.height : r.width, bh = turned ? r.width : r.height
                w["/AP"] = document.newDictionary(["/N": Draw.form(document, "/Tx BMC EMC", box: ContentRect(left: 0, bottom: 0, right: bw, top: bh))])
            }
            let annots = document.newArray()
            for a in page["/Annots"]?.array ?? [] { annots.append(a) }
            annots.append(w)
            page["/Annots"] = annots
            form["/Fields"]?.append(w)
        }
    }
}
