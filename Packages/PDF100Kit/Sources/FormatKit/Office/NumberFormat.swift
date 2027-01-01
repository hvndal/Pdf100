import Foundation

/// Shows a number the way a spreadsheet format such as `#,##0.00;[Red]-#,##0.00` or `d. mmm yyyy` asks for.
enum NumberFormat {
    /// The text and, when the format sets one, a color name.
    static func show(_ value: Double, _ code: String, uses1904: Bool = false, region: Region = .current) -> (text: String, color: String?) {
        guard value.isFinite else { return ("", nil) }
        // This code stands for the long date of the device, whatever follows it.
        let sections = split(["[$-F800]", "[$-X-SYSDATE]"].contains { code.uppercased().hasPrefix($0) } ? region.longDate : code)
        var pick = 0, v = value
        let conditions = sections.map(\.condition)
        if conditions.contains(where: { $0 != nil }) {
            pick = sections.indices.first { i in conditions[i].map { $0.test(value) } ?? (i == sections.count - 1 || conditions[(i + 1)...].allSatisfy { $0 == nil } && i >= (conditions.lastIndex { $0 != nil } ?? 0)) } ?? sections.count - 1
            if pick > 0, value < 0, conditions[pick] == nil { v = value }
        } else if value < 0, sections.count > 1 { pick = 1; v = -value }
        else if value == 0, sections.count > 2 { pick = 2 }
        let s = sections[min(pick, sections.count - 1)]
        // A section made for negative numbers brings its own sign.
        if let c = s.condition, value < 0, c.isNegativeOnly { v = -value }
        return (render(v, s.tokens, uses1904: uses1904, region, s.language ?? region.language), s.color)
    }
    static func text(_ value: Double, _ code: String, uses1904: Bool = false, region: Region = .current) -> String { show(value, code, uses1904: uses1904, region: region).text }
    /// Text goes through the fourth section, if there is one.
    static func text(_ value: String, _ code: String) -> String {
        guard code.contains("@") || code.contains(";") else { return value }
        let sections = split(code)
        guard let s = sections.count > 3 ? sections[3] : sections.last(where: { $0.tokens.contains { $0 == .text } }) else { return value }
        guard s.tokens.contains(.text) || sections.count > 3 else { return value }
        return s.tokens.map { t in switch t { case .text: value; case .literal(let l): l; case .space: " "; default: "" } }.joined()
    }
    static func isDate(_ code: String) -> Bool { split(code).first?.tokens.contains { if case .date = $0 { return true }; return false } ?? false }

    /// What a spreadsheet leaves to the device: separators, the order of a short date and the names of months.
    struct Region {
        var decimal = ".", group = ",", language = "en", shortDate = "m/d/yyyy", longDate = "dddd, mmmm d, yyyy"
        static let current = Region(.current, language: Locale.preferredLanguages.first)

        init(_ locale: Locale, language: String? = nil) {
            self.language = language ?? locale.identifier
            // Digits are written as 0 to 9, so the Arabic separators would look out of place.
            if let d = locale.decimalSeparator, let g = locale.groupingSeparator, d != "٫" { decimal = d; group = g }
            let f = DateFormatter()
            f.locale = locale; f.calendar = Calendar(identifier: .gregorian); f.timeStyle = .none
            f.dateStyle = .short
            if let code = Region.code(f.dateFormat) { shortDate = code }
            f.dateStyle = .full
            if let code = Region.code(f.dateFormat) { longDate = code }
        }
        /// A date pattern of the system as a spreadsheet format. The year is always written in full.
        private static func code(_ pattern: String?) -> String? {
            var out = "", quoted = false, last: Character = " "
            for c in pattern ?? "" {
                defer { last = c }
                if c == "'" { quoted.toggle(); out += "\""; continue }
                if quoted { out.append(c); continue }
                switch c {
                case "y": if last != "y" { out += "yyyy" }
                case "M", "L": out += "m"
                case "d": out += "d"
                case "E", "c": if last != c { out += "dddd" }
                case "G": break
                default: out.append(c)
                }
            }
            return !quoted && out.contains("d") && out.contains("m") && out.contains("y") ? out : nil
        }
    }

    /// Charts write format 14 out in US order.
    static func stored(_ code: String) -> String { code == "m/d/yyyy" ? Region.current.shortDate : code }
    /// The formats Excel only stores a number for. Number 14 and 22 follow the region of the device.
    static func builtIn(_ region: Region = .current) -> [Int: String] { standard.merging([14: region.shortDate, 22: region.shortDate + " h:mm"]) { $1 } }
    private static let standard: [Int: String] = [0: "General", 1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 5: "$#,##0;($#,##0)", 6: "$#,##0;[Red]($#,##0)", 7: "$#,##0.00;($#,##0.00)", 8: "$#,##0.00;[Red]($#,##0.00)", 9: "0%", 10: "0.00%", 11: "0.00E+00", 12: "# ?/?", 13: "# ??/??",
        15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM", 20: "h:mm", 21: "h:mm:ss", 37: "#,##0 ;(#,##0)", 38: "#,##0 ;[Red](#,##0)", 39: "#,##0.00;(#,##0.00)", 40: "#,##0.00;[Red](#,##0.00)",
        41: "_(* #,##0_);_(* (#,##0);_(* \"-\"_);_(@_)", 42: "_($* #,##0_);_($* (#,##0);_($* \"-\"_);_(@_)", 43: "_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)", 44: "_($* #,##0.00_);_($* (#,##0.00);_($* \"-\"??_);_(@_)", 45: "mm:ss", 46: "[h]:mm:ss", 47: "mm:ss.0", 48: "##0.0E+0", 49: "@"]

    // MARK: Reading the format

    private enum Token: Equatable { case literal(String), digit(Character), point, comma, percent, exponent(plus: Bool), date(String), elapsed(String), ampm(String), slash, general, text, space, fraction(String) }
    private struct Condition {
        var op: String, value: Double
        func test(_ v: Double) -> Bool { switch op { case "<": v < value; case "<=": v <= value; case ">": v > value; case ">=": v >= value; case "<>": v != value; default: v == value } }
        var isNegativeOnly: Bool { op.hasPrefix("<") && op != "<>" && value <= 0 }
    }
    private struct Section { var tokens: [Token] = []; var color: String?; var condition: Condition?; var language: String? }
    /// Formats repeat on every cell of a column, so they are read once.
    private final class Memory: @unchecked Sendable { let lock = NSLock(); var known: [String: [Section]] = [:] }
    private static let memory = Memory()

    private static func split(_ code: String) -> [Section] {
        memory.lock.lock()
        defer { memory.lock.unlock() }
        if let s = memory.known[code] { return s }
        let s = read(String(code.prefix(500)))
        if memory.known.count > 5000 { memory.known = [:] }
        memory.known[code] = s
        return s
    }
    private static func read(_ code: String) -> [Section] {
        var out = [Section()], c = Array(code), i = 0
        if c.isEmpty { c = Array("General") }
        func add(_ t: Token) {
            if case .literal(let b) = t, case .literal(let a)? = out[out.count - 1].tokens.last { out[out.count - 1].tokens[out[out.count - 1].tokens.count - 1] = .literal(a + b) } else { out[out.count - 1].tokens.append(t) }
        }
        while i < c.count {
            let ch = c[i], low = Character(ch.lowercased())
            func run() -> Int { var j = i; while j < c.count, c[j].lowercased() == String(low) { j += 1 }; return j - i }
            switch ch {
            case ";": out.append(Section())
            case "\"":
                var s = ""; i += 1
                while i < c.count, c[i] != "\"" { s.append(c[i]); i += 1 }
                add(.literal(s))
            case "\\": if i + 1 < c.count { i += 1; add(.literal(String(c[i]))) }
            case "_": i += 1; add(.space)
            case "*": i += 1
            case "[":
                guard let end = c[i...].firstIndex(of: "]") else { break }
                let inner = String(c[(i + 1)..<end]), l = inner.lowercased()
                if ["h", "hh", "m", "mm", "s", "ss"].contains(l) { add(.elapsed(l)) }
                else if inner.hasPrefix("$") {
                    let sign = inner.dropFirst().prefix { $0 != "-" }, tag = inner.dropFirst(sign.count + 2).prefix { $0 != "," }
                    add(.literal(String(sign)))
                    if let l = language(String(tag)) { out[out.count - 1].language = l }
                }
                else if let f = inner.first, "<>=".contains(f) {
                    let op = String(inner.prefix { "<>=".contains($0) })
                    if let v = Double(inner.dropFirst(op.count)) { out[out.count - 1].condition = Condition(op: op, value: v) }
                } else if let color = RGBA.named[l] { out[out.count - 1].color = color }
                i = end
            case "0", "#", "?": add(.digit(ch))
            case ".": add(.point)
            case ",": add(.comma)
            case "%": add(.percent)
            case "@": add(.text)
            case "/": add(.slash)
            default:
                let rest = String(c[i..<min(i + 7, c.count)]).lowercased()
                if rest == "general" { add(.general); i += 6 }
                else if low == "e", i + 1 < c.count, c[i + 1] == "+" || c[i + 1] == "-" { add(.exponent(plus: c[i + 1] == "+")); i += 1 }
                else if rest.hasPrefix("am/pm") { add(.ampm(String(c[i..<(i + 5)]))); i += 4 }
                else if rest.hasPrefix("a/p") { add(.ampm(String(c[i..<(i + 3)]))); i += 2 }
                else if "ymdhs".contains(low) { let n = run(); add(.date(String(repeating: low, count: n))); i += n - 1 }
                else { add(.literal(String(ch))) }
            }
            i += 1
        }
        for k in out.indices { settle(&out[k].tokens) }
        return out
    }
    /// The language in `[$-407]` or `[$-de-DE]`.
    private static func language(_ tag: String) -> String? {
        guard !tag.isEmpty, !tag.lowercased().hasPrefix("x-") else { return nil }
        if tag.contains("-") || tag.count < 3 { return tag }
        // The upper digits choose a calendar and the shape of the digits. Codes from F000 on are no languages.
        guard let code = Int(tag, radix: 16).map({ $0 & 0xFFFF }), code > 0, code < 0xF000 else { return nil }
        let name = Locale.identifier(fromWindowsLocaleCode: code)
        return name == nil || name == "root" ? nil : name
    }
    /// Decides what is a minute, a fraction or a plain slash.
    private static func settle(_ t: inout [Token]) {
        let dated = t.contains { switch $0 { case .date, .elapsed, .ampm: true; default: false } }
        if dated {
            for i in t.indices {
                switch t[i] {
                case .slash: t[i] = .literal("/")
                case .date(let d) where d.first == "m" && d.count < 3:
                    // "m" means minutes next to hours or seconds.
                    let before = t[..<i].last { switch $0 { case .date, .elapsed: true; default: false } }, after = t[(i + 1)...].first { switch $0 { case .date, .elapsed: true; default: false } }
                    func starts(_ x: Token?, _ c: Character) -> Bool { switch x { case .date(let d), .elapsed(let d): d.first == c; default: false } }
                    if starts(before, "h") || starts(after, "s") { t[i] = .date(d == "m" ? "n" : "nn") }
                default: break
                }
            }
        } else if let i = t.firstIndex(of: .slash) {
            var a = i, b = i + 1, bottom = ""
            while a > 0, case .digit = t[a - 1] { a -= 1 }
            while b < t.count {
                if case .digit(let c) = t[b] { bottom.append(c) } else if case .literal(let l) = t[b], let n = Int(l), n > 0 { bottom += l } else { break }
                b += 1
            }
            if a < i, b > i + 1 { t.replaceSubrange(a..<b, with: [.fraction(bottom)]) } else { t[i] = .literal("/") }
        }
    }

    // MARK: Writing

    private static func render(_ value: Double, _ t: [Token], uses1904: Bool, _ region: Region, _ language: String) -> String {
        func general(_ v: Double) -> String { NumberFormat.general(v).replacingOccurrences(of: ".", with: region.decimal) }
        if t.contains(where: { switch $0 { case .date, .elapsed, .ampm: true; default: false } }) { return date(value, t, uses1904: uses1904, region, language) }
        if t.contains(.general) { return t.map { switch $0 { case .general: general(value); case .literal(let l): l; case .percent: "%"; case .space: " "; default: "" } }.joined() }
        if let i = t.firstIndex(where: { if case .fraction = $0 { return true }; return false }), case .fraction(let bottom) = t[i] { return fraction(value, t, at: i, bottom) }
        guard t.contains(where: { if case .digit = $0 { return true }; return false }) else {
            let s = t.map { switch $0 { case .literal(let l): l; case .percent: "%"; case .space: " "; case .text: general(value); case .point: region.decimal; case .comma: region.group; default: "" } }.joined()
            return s
        }
        var v = abs(value)
        for x in t where x == .percent { v *= 100 }
        // Which digits stand before and after the point, and which commas scale by a thousand.
        let point = t.firstIndex(of: .point) ?? t.firstIndex { if case .exponent = $0 { return true }; return false } ?? t.count
        let exponent = t.firstIndex { if case .exponent = $0 { return true }; return false }
        func isDigit(_ i: Int) -> Bool { if case .digit = t[i] { return true }; return false }
        let whole = t.indices.filter { $0 < point && isDigit($0) }, decimals = t.indices.filter { $0 > point && $0 < (exponent ?? t.count) && isDigit($0) }
        let lastDigit = (whole + decimals).last ?? 0
        var grouped = false
        for i in t.indices where t[i] == .comma {
            if i > lastDigit || (i < point && i > (whole.last ?? 0)) { v /= 1000 } else if i < point { grouped = true }
        }
        var power = 0
        if exponent != nil, v > 0 {
            let step = max(whole.count, 1)
            power = Int(log10(v).rounded(.down))
            if step > 1 { power = Int((Double(power) / Double(step)).rounded(.down)) * step }
            v /= pow(10, Double(power))
            if Double(fixed(v, decimals.count)) ?? 0 >= pow(10, Double(step)) { v /= 10; power += 1 }
        }
        let parts = fixed(v, decimals.count).split(separator: ".").map(String.init)
        var digits = Array(parts[0] == "0" ? "" : parts[0]), after = Array(parts.count > 1 ? parts[1] : "")
        // Optional places at the end disappear when they are zero.
        for i in decimals.reversed() {
            guard case .digit(let kind) = t[i], after.last == "0" || after.last == " ", kind != "0" else { break }
            after.removeLast()
            if kind == "?" { after.insert(contentsOf: [], at: 0) }
        }
        var kinds: [Character] = whole.compactMap { if case .digit(let c) = t[$0] { return c }; return nil }
        while kinds.count > digits.count, let k = kinds.first { if k == "0" { break }; kinds.removeFirst(); if k == "?" { continue } }
        while digits.count < kinds.count { digits.insert("0", at: 0) }
        // Hand out the digits to their places. Extra ones go to the first place.
        var text = "", used = 0, nextAfter = 0
        let missing = whole.count - digits.count
        var wholeSeen = 0
        func put(_ c: Character) {
            text.append(c); used += 1
            let left = digits.count - used
            if grouped, left > 0, left % 3 == 0 { text += region.group }
        }
        for i in t.indices {
            switch t[i] {
            case .digit:
                if i < point {
                    if wholeSeen == 0, missing < 0 { for _ in 0..<(-missing) { put(digits[used]) } }
                    if wholeSeen >= missing, used < digits.count { put(digits[used]) }
                    wholeSeen += 1
                } else if exponent == nil || i < exponent! { if nextAfter < after.count { text.append(after[nextAfter]); nextAfter += 1 } }
            case .point:
                if wholeSeen == 0 { for c in digits { put(c) } }
                text += region.decimal
            case .comma: break
            case .percent: text += "%"
            case .exponent(let plus):
                let places = t[(i + 1)...].filter { if case .digit = $0 { return true }; return false }.count
                let e = String(abs(power))
                text += "E" + (power < 0 ? "-" : plus ? "+" : "") + String(repeating: "0", count: max(0, places - e.count)) + e
            case .literal(let l): text += l
            case .space: text += " "
            case .text: text += general(value)
            default: break
            }
        }
        // A rounded zero keeps no minus sign.
        let isZero = !text.contains { $0.isNumber && $0 != "0" }
        return (value < 0 && !(isZero && exponent == nil) ? "-" : "") + text
    }

    /// Fixed decimals, rounded half away from zero as spreadsheets do.
    static func fixed(_ v: Double, _ places: Int) -> String {
        let p = min(places, 30)
        guard v < 1e15 else { return String(format: "%.\(p)f", v) }
        // Going through the shortest text avoids 1.005 turning into 1.00.
        let scale = pow(10, Double(min(p, 15)))
        let scaled = v * scale
        if p <= 15, scaled < 9e15 {
            let nudged = (scaled + scaled.ulp * 2).rounded(.toNearestOrAwayFromZero)
            if p == 0 { return String(format: "%.0f", nudged) }
            let whole = (nudged / scale).rounded(.down), rest = nudged - whole * scale
            let tail = String(format: "%.0f", max(rest, 0))
            if tail.count <= p { return String(format: "%.0f", whole) + "." + String(repeating: "0", count: p - tail.count) + tail }
        }
        return String(format: "%.\(p)f", v)
    }

    /// Up to 11 digits, like an unformatted cell.
    static func general(_ v: Double) -> String {
        if v == 0 { return "0" }
        if v == v.rounded(), abs(v) < 1e11 { return String(Int64(v)) }
        let a = abs(v)
        if a >= 1e11 || a < 1e-9 {
            var s = String(format: "%.5E", v)
            if let e = s.firstIndex(of: "E") {
                var m = String(s[..<e])
                while m.last == "0" { m.removeLast() }
                if m.last == "." { m.removeLast() }
                s = m + s[e...]
            }
            return s
        }
        let whole = max(Int(log10(a).rounded(.down)) + 1, 1)
        var s = String(format: "%.\(max(0, 10 - whole))f", v)
        if s.contains(".") { while s.last == "0" { s.removeLast() }; if s.last == "." { s.removeLast() } }
        return s
    }

    private static func fraction(_ value: Double, _ t: [Token], at i: Int, _ bottom: String) -> String {
        let hasWhole = t[..<i].contains { if case .digit = $0 { return true }; return false }
        let a = abs(value)
        var whole = hasWhole ? a.rounded(.down) : 0
        let rest = a - whole
        var top = 0.0, under = 1.0
        if let fixed = Double(bottom), fixed > 0 { under = fixed; top = (rest * fixed).rounded() } else {
            var best = Double.infinity
            for d in 1...max(1, min(Int(pow(10, Double(min(bottom.count, 4)))) - 1, 9999)) {
                let n = (rest * Double(d)).rounded(), e = abs(rest - n / Double(d))
                if e < best - 1e-12 { best = e; top = n; under = Double(d) }
            }
        }
        if top == under, hasWhole { whole += 1; top = 0 }
        var s = value < 0 ? "-" : ""
        if hasWhole, whole > 0 || top == 0 { s += general(whole) + (top > 0 ? " " : "") }
        if top > 0 || !hasWhole { s += general(top) + "/" + general(under) }
        for x in t[(i + 1)...] { if case .literal(let l) = x { s += l } }
        return s
    }

    // MARK: Dates

    private struct Names { var months: [String], shortMonths: [String], days: [String], shortDays: [String] }
    private final class NameMemory: @unchecked Sendable { let lock = NSLock(); var known: [String: Names] = [:] }
    private static let nameMemory = NameMemory()
    private static func names(_ language: String) -> Names {
        nameMemory.lock.lock()
        defer { nameMemory.lock.unlock() }
        if let n = nameMemory.known[language] { return n }
        let f = DateFormatter()
        // Spreadsheets write "Sep" in every kind of English.
        f.locale = Locale(identifier: language.hasPrefix("en") ? "en_US" : language); f.calendar = Calendar(identifier: .gregorian)
        var n = Names(months: f.monthSymbols ?? [], shortMonths: f.shortMonthSymbols ?? [], days: f.weekdaySymbols ?? [], shortDays: f.shortWeekdaySymbols ?? [])
        if n.months.count < 12 || n.shortMonths.count < 12 || n.days.count < 7 || n.shortDays.count < 7 {
            n = Names(months: (1...12).map(String.init), shortMonths: (1...12).map(String.init), days: Array(repeating: "", count: 7), shortDays: Array(repeating: "", count: 7))
        }
        nameMemory.known[language] = n
        return n
    }

    /// Days since 1970 to a calendar date.
    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097, doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }

    private static func date(_ value: Double, _ t: [Token], uses1904: Bool, _ region: Region, _ language: String) -> String {
        guard value >= 0, value < 2_958_466 else { return general(value).replacingOccurrences(of: ".", with: region.decimal) }
        let names = names(language)
        let decimals = { () -> Int in
            guard let p = t.firstIndex(of: .point) else { return 0 }
            return t[(p + 1)...].prefix { if case .digit = $0 { return true }; return false }.count
        }()
        // Rounded to what is shown, so 59.9999 seconds don't turn into 60.
        let unit = pow(10, Double(min(decimals, 3)))
        let showsSeconds = t.contains { switch $0 { case .date(let d), .elapsed(let d): d.first == "s"; default: false } }
        let total = showsSeconds ? (value * 86400 * unit).rounded() / unit : (value * 86400 + 0.0005).rounded(.down)
        let day = Int((total / 86400).rounded(.down)), seconds = total - Double(day) * 86400
        let hour = Int(seconds / 3600), minute = Int(seconds / 60) % 60, second = seconds - Double(hour * 3600 + minute * 60)
        // Excel counts a 29 February 1900 that never was.
        let date = uses1904 ? civil(day - 24107) : day == 60 ? (1900, 2, 29) : civil(day - (day < 60 ? 25568 : 25569))
        let weekday = uses1904 ? (day + 5) % 7 : (day + 6) % 7
        let half = t.contains { if case .ampm = $0 { return true }; return false }
        var out = "", skipping = false
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        for x in t {
            if skipping { if case .digit = x { continue }; skipping = false }
            switch x {
            case .literal(let l): out += l
            case .space: out += " "
            case .comma: out += ","
            case .slash: out += "/"
            case .percent: out += "%"
            case .point:
                if decimals > 0 {
                    let f = Int(((second - second.rounded(.down)) * unit).rounded())
                    out += region.decimal + String(repeating: "0", count: max(0, decimals - String(f).count)) + String(f)
                    skipping = true
                } else { out += "." }
            case .ampm(let s): out += s.count < 4 ? (hour < 12 ? "A" : "P") : hour < 12 ? "AM" : "PM"
            case .elapsed(let e):
                let n = e.first == "h" ? Int(total / 3600) : e.first == "m" ? Int(total / 60) : Int(total)
                out += e.count > 1 ? two(n) : "\(n)"
            case .date(let d):
                switch d.first {
                case "y": out += d.count > 2 ? String(format: "%04d", date.0) : two(date.0 % 100)
                case "m":
                    let m = min(max(date.1, 1), 12) - 1
                    out += d.count == 1 ? "\(date.1)" : d.count == 2 ? two(date.1) : d.count == 3 ? names.shortMonths[m] : d.count == 5 ? String(names.months[m].prefix(1)) : names.months[m]
                case "d": out += d.count == 1 ? "\(date.2)" : d.count == 2 ? two(date.2) : d.count == 3 ? names.shortDays[weekday] : names.days[weekday]
                case "h": let h = half ? (hour % 12 == 0 ? 12 : hour % 12) : hour; out += d.count > 1 ? two(h) : "\(h)"
                case "n": out += d.count > 1 ? two(minute) : "\(minute)"
                default: let s = Int(second); out += d.count > 1 ? two(s) : "\(s)"
                }
            default: break
            }
        }
        return out
    }
}
