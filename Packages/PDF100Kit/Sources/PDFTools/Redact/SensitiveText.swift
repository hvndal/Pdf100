import Foundation
import QPDFKit

/// Finds private details in text: addresses, numbers with check digits, dates and chosen words.
struct SensitiveText {
    enum Kind: Int, CaseIterable, Sendable {
        // In order of certainty: where two overlap, the first one names the find.
        case word, email, card, id, date, phone
        func title(_ n: Int) -> String {
            switch self {
            case .word: n == 1 ? "chosen word" : "chosen words"
            case .email: n == 1 ? "email address" : "email addresses"
            case .card: n == 1 ? "card or account number" : "card and account numbers"
            case .id: n == 1 ? "ID number" : "ID numbers"
            case .date: n == 1 ? "date" : "dates"
            case .phone: n == 1 ? "phone number" : "phone numbers"
            }
        }
        var heading: String {
            switch self {
            case .word: "Chosen words"
            case .email: "Email addresses"
            case .card: "Card and account numbers"
            case .id: "ID numbers"
            case .date: "Dates"
            case .phone: "Phone numbers"
            }
        }
    }
    struct Match: Equatable, Sendable {
        var kind: Kind
        /// Positions among the text's Unicode scalars.
        var range: Range<Int>
        var text: String
    }

    var kinds: Set<Kind>
    var words: [String]
    init(kinds: Set<Kind>, words: [String] = []) {
        self.kinds = kinds
        self.words = words.map { CJKRadicals.fold($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !self.words.isEmpty { self.kinds.insert(.word) } else { self.kinds.remove(.word) }
    }

    /// `text` may hold line breaks anywhere; a number or name that runs over one is still found.
    func matches(in text: String) -> [Match] {
        // A name or a date written with radicals looks the same on the page, so it has to be found too. Positions stay the same.
        let scalars = text.unicodeScalars.map { CJKRadicals.fold($0) }
        guard !scalars.isEmpty else { return [] }
        let flat = Flat(scalars)
        var found: [Match] = []
        func add(_ kind: Kind, _ ranges: [Range<Int>]) {
            for r in ranges where !r.isEmpty {
                var s = String.UnicodeScalarView(); s.append(contentsOf: scalars[r])
                found.append(Match(kind: kind, range: r, text: String(s)))
            }
        }
        if kinds.contains(.word) { add(.word, Self.words(words, in: scalars)) }
        if kinds.contains(.email) { add(.email, Self.emails(scalars)) }
        if kinds.contains(.card) {
            let sure = Self.cards(flat) + Self.ibans(flat)
            // "Card 4111 1111 1111 1111 12/27" ends where the number does.
            add(.card, sure + Self.accounts(flat).filter { a in !sure.contains { $0.overlaps(a) } })
        }
        if kinds.contains(.id) { add(.id, Self.ids(flat)) }
        if kinds.contains(.date) { add(.date, Self.dates(flat)) }
        if kinds.contains(.phone) { add(.phone, Self.phones(flat)) }
        return Self.merged(found, scalars)
    }

    /// Overlapping finds become one, so they are counted once.
    private static func merged(_ found: [Match], _ scalars: [Unicode.Scalar]) -> [Match] {
        var out: [Match] = []
        for m in found.sorted(by: { ($0.range.lowerBound, $0.kind.rawValue) < ($1.range.lowerBound, $1.kind.rawValue) }) {
            guard let last = out.last, m.range.lowerBound < last.range.upperBound else { out.append(m); continue }
            let range = last.range.lowerBound..<max(last.range.upperBound, m.range.upperBound)
            var s = String.UnicodeScalarView(); s.append(contentsOf: scalars[range])
            out[out.count - 1] = Match(kind: last.kind.rawValue <= m.kind.rawValue ? last.kind : m.kind, range: range, text: String(s))
        }
        return out
    }

    // MARK: Text to search

    /// The text with every kind of space and dash made plain, one UTF-16 unit per scalar, so positions carry over.
    struct Flat {
        let text: String
        let units: [UInt16]
        init(_ scalars: [Unicode.Scalar]) {
            units = scalars.map { u in
                switch u.value {
                case 0x2010...0x2015, 0x2212, 0xFE58, 0xFE63, 0xFF0D, 0xAD: return 0x2D
                case 0x2019, 0x2018: return 0x27
                case 0xFF10...0xFF19: return UInt16(u.value - 0xFF10 + 0x30)
                case 0xFF20: return 0x40
                case 0xFF0B: return 0x2B
                default: return u.properties.isWhitespace ? 0x20 : u.value < 0xD800 || (0xE000...0xFFFF).contains(u.value) ? UInt16(u.value) : 0x25A1
                }
            }
            text = String(decoding: units, as: UTF16.self)
        }
        func digits(_ r: Range<Int>) -> [Int] { units[r].compactMap { $0 >= 0x30 && $0 <= 0x39 ? Int($0) - 0x30 : nil } }
    }
    private static func find(_ pattern: String, _ f: Flat, group: Int = 0, caseSensitive: Bool = false) -> [Range<Int>] {
        guard let r = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]) else { return [] }
        return r.matches(in: f.text, range: NSRange(location: 0, length: f.units.count)).compactMap { m in
            let g = m.range(at: group)
            return g.location == NSNotFound || g.length == 0 ? nil : g.location..<(g.location + g.length)
        }
    }

    // MARK: Emails

    private static func emails(_ scalars: [Unicode.Scalar]) -> [Range<Int>] {
        // An address may be broken after a dot, a dash or the @ sign. Such breaks are taken out first.
        var kept: [Unicode.Scalar] = [], map: [Int] = [], hasAt = false
        for (i, u) in scalars.enumerated() {
            if u == "\n" || u == "\r" {
                let next = i + 1 < scalars.count ? scalars[i + 1] : " "
                if next == "@" || kept.last == "@" { continue }
                if hasAt, let last = kept.last, last == "." || last == "-" || last == "_", !next.properties.isWhitespace { continue }
                hasAt = false
            } else if u.properties.isWhitespace { hasAt = false } else if u == "@" || u.value == 0xFF20 { hasAt = true }
            kept.append(u); map.append(i)
        }
        let f = Flat(kept)
        return find("[\\p{L}\\p{N}._%+'&-]*[\\p{L}\\p{N}_%+-]@[\\p{L}\\p{N}](?:[\\p{L}\\p{N}-]*[\\p{L}\\p{N}])?(?:\\.[\\p{L}\\p{N}](?:[\\p{L}\\p{N}-]*[\\p{L}\\p{N}])?)*\\.\\p{L}{2,}", f).map { map[$0.lowerBound]..<(map[$0.upperBound - 1] + 1) }
    }

    // MARK: Cards and accounts

    static func luhn(_ d: [Int]) -> Bool {
        var sum = 0
        for (i, v) in d.reversed().enumerated() { if i % 2 == 1 { sum += v * 2 > 9 ? v * 2 - 9 : v * 2 } else { sum += v } }
        return sum % 10 == 0
    }
    /// Whether an issuer hands out numbers like this. Keeps order numbers that pass the checksum by chance out.
    static func isCard(_ d: [Int]) -> Bool {
        guard d.count >= 12, d.count <= 19, Set(d).count > 1 else { return false }
        func lead(_ n: Int) -> Int { d.prefix(n).reduce(0) { $0 * 10 + $1 } }
        let n = d.count
        let known: Bool
        switch lead(1) {
        case 4: known = n == 13 || n == 16 || n == 19
        case 5: known = (51...55).contains(lead(2)) ? n == 16 : n >= 12 && [50, 56, 57, 58].contains(lead(2))
        case 2: known = n == 16 && (2221...2720).contains(lead(4)) || n == 16 && (2200...2204).contains(lead(4))
        case 3: known = [34, 37].contains(lead(2)) ? n == 15 : (3528...3589).contains(lead(4)) ? n >= 16 : n >= 14 && ([36, 38, 39].contains(lead(2)) || (300...305).contains(lead(3)))
        case 6: known = lead(2) == 62 || lead(4) == 6011 || lead(2) == 65 || (644...649).contains(lead(3)) ? n >= 16 : n >= 12
        default: known = false
        }
        return known && luhn(d)
    }
    private static func cards(_ f: Flat) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for run in find("(?<![\\d.,])\\d(?: ?-? ?\\d)*", f) {
            // Groups of digits, so an expiry date after the number doesn't hide it.
            var groups: [Range<Int>] = [], start = run.lowerBound
            for i in run where !(0x30...0x39).contains(f.units[i]) { if start < i { groups.append(start..<i) }; start = i + 1 }
            if start < run.upperBound { groups.append(start..<run.upperBound) }
            var a = 0
            while a < groups.count {
                var hit = -1
                for b in a..<min(groups.count, a + 19) {
                    let d = f.digits(groups[a].lowerBound..<groups[b].upperBound)
                    if d.count > 19 { break }
                    // Numbers in single digits or odd groups are fine, but not two numbers of a table glued together.
                    if isCard(d), b == a || groups[a...b].dropLast().allSatisfy({ $0.count == groups[a].count || $0.count >= 3 }) { hit = b }
                }
                if hit >= 0 { out.append(groups[a].lowerBound..<groups[hit].upperBound); a = hit + 1 } else { a += 1 }
            }
        }
        return out
    }
    private static let ibanLengths: [String: Int] = [
        "AD": 24, "AE": 23, "AL": 28, "AT": 20, "AZ": 28, "BA": 20, "BE": 16, "BG": 22, "BH": 22, "BR": 29, "BY": 28, "CH": 21, "CR": 22, "CY": 28, "CZ": 24, "DE": 22, "DK": 18, "DO": 28, "EE": 20,
        "EG": 29, "ES": 24, "FI": 18, "FO": 18, "FR": 27, "GB": 22, "GE": 22, "GI": 23, "GL": 18, "GR": 27, "GT": 28, "HR": 21, "HU": 28, "IE": 22, "IL": 23, "IQ": 23, "IS": 26, "IT": 27, "JO": 30,
        "KW": 30, "KZ": 20, "LB": 28, "LC": 32, "LI": 21, "LT": 20, "LU": 20, "LV": 21, "LY": 25, "MC": 27, "MD": 24, "ME": 22, "MK": 19, "MR": 27, "MT": 31, "MU": 30, "NL": 18, "NO": 15, "PK": 24,
        "PL": 28, "PS": 29, "PT": 25, "QA": 29, "RO": 24, "RS": 22, "SA": 24, "SC": 31, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "ST": 25, "SV": 28, "TL": 23, "TN": 24, "TR": 26, "UA": 29, "VA": 22, "VG": 24, "XK": 20]
    private static func ibans(_ f: Flat) -> [Range<Int>] {
        find("(?<![\\p{L}\\p{N}])[A-Z]{2}\\d{2}(?:[ -]?[A-Z0-9]){11,30}", f).compactMap { r in
            var plain: [UInt8] = []
            var end = r.lowerBound
            let country = String(decoding: f.units[r.lowerBound..<(r.lowerBound + 2)], as: UTF16.self).uppercased()
            guard let length = ibanLengths[country] else { return nil }
            for i in r {
                let u = f.units[i]
                guard u != 0x20, u != 0x2D else { continue }
                plain.append(UInt8(truncatingIfNeeded: u >= 0x61 ? u - 32 : u))
                end = i + 1
                if plain.count == length { break }
            }
            guard plain.count == length else { return nil }
            var rest = 0
            for c in plain[4...] + plain[..<4] {
                if c >= 0x41 { rest = (rest * 100 + Int(c) - 55) % 97 } else { rest = (rest * 10 + Int(c) - 48) % 97 }
            }
            return rest == 1 ? r.lowerBound..<end : nil
        }
    }
    /// Numbers that are only recognizable by the words before them.
    private static func accounts(_ f: Flat) -> [Range<Int>] {
        let number = "(?:[ .]*(?:no|nr|num|number|nummer|numero|número|n°|№)\\b)?[ .]*[:#]?[ ]*"
        return find("(?<!\\p{L})(?:(?:bank )?account|acct|a/c|iban|konto|kontonummer|routing|aba|sort code|blz|bankleitzahl|bsb|compte|cuenta|conto|conta|card|kreditkarte|kartennummer|carte|tarjeta)\(number)([\\dX*•][\\dX*• -]{4,30}[\\dX])(?![\\p{L}\\d])", f, group: 1)
            .filter { f.digits($0).count >= 4 }
    }

    // MARK: ID numbers

    private static func ids(_ f: Flat) -> [Range<Int>] {
        var out = find("(?<![\\d-])(?!000|666|9\\d\\d)\\d{3}([- ])(?!00)\\d{2}\\1(?!0000)\\d{4}(?![\\d-])", f) // US Social Security
        out += find("(?<![\\p{L}\\p{N}])[A-CEGHJ-PR-TW-Z][A-CEGHJ-NPR-TW-Z] ?\\d{2} ?\\d{2} ?\\d{2} ?[A-D](?![\\p{L}\\p{N}])", f) // UK National Insurance
        // Spanish DNI and NIE, with their check letter.
        out += find("(?<![\\p{L}\\p{N}])(?:\\d{8}|[XYZ]-?\\d{7})[- ]?[A-Z](?![\\p{L}\\p{N}])", f).filter { r in
            guard let first = f.units[r].first, let last = f.units[r].last else { return false }
            var d = f.digits(r)
            if let p = [0x58, 0x59, 0x5A].firstIndex(of: Int(first & 0xDF)), first > 0x39 { d.insert(p, at: 0) }
            let table = Array("TRWAGMYFPDXBNJZSQVHLCKE".utf16), n = d.reduce(0) { $0 * 10 + $1 }
            return table[n % 23] == last & 0xDF
        }
        out += find("(?<![\\p{L}\\p{N}])[A-Z]{6}\\d{2}[A-EHLMPRST]\\d{2}[A-Z]\\d{3}[A-Z](?![\\p{L}\\p{N}])", f) // Italian codice fiscale
        // French social security, with its check number.
        out += find("(?<![\\d.,])[12] ?\\d{2} ?(?:0[1-9]|1[0-2]|[2-9]\\d) ?\\d{2} ?\\d{3} ?\\d{3} ?\\d{2}(?!\\d)", f).filter { r in
            let d = f.digits(r)
            guard d.count == 15 else { return false }
            return 97 - d.prefix(13).reduce(0) { $0 * 10 + $1 } % 97 == d[13] * 10 + d[14]
        }
        out += find("(?<![\\d.,])[2-9]\\d{3}[ -]?\\d{4}[ -]?\\d{4}(?![\\d.,-])", f).filter { verhoeff(f.digits($0)) } // Indian Aadhaar
        out += find("(?<![\\p{L}\\p{N}])[A-Z]{3}[ABCFGHLJPT][A-Z]\\d{4}[A-Z](?![\\p{L}\\p{N}])", f, caseSensitive: true) // Indian PAN
        out += find("(?<![\\d.])\\d{3}\\.\\d{3}\\.\\d{3}-\\d{2}(?!\\d)", f) // Brazilian CPF
        out += find("[A-Z0-9<]{28,44}", f, caseSensitive: true).filter { r in f.units[r].filter { $0 == 0x3C }.count >= 2 } // The machine readable lines of a passport
        // Everything else needs a word that says what it is.
        let kinds = ["passport", "pass", "reisepass(?:nummer)?", "personalausweis(?:nummer)?", "ausweis(?:nummer)?", "(?:national |photo |identity |tax |taxpayer |patient |employee |student |member |medicare |medicaid |voter |customer |policy )(?:id|identity)(?: card)?", "identity card", "id card",
                     "id(?= ?(?:no|nr|num|#|:))", "ssn", "social security", "social insurance", "sin(?= ?(?:no|num|#|:))", "national insurance", "ni(?= ?(?:no|num))", "tin", "itin", "ein", "nhs", "nino", "driver'?s?'? licen[cs]e", "driving licen[cs]e", "licen[cs]e(?= ?(?:no|num|#))", "führerschein(?:nummer)?",
                     "steuer-?id(?:entifikationsnummer)?", "steuernummer", "sozialversicherungsnummer", "versicherungsnummer", "medical record", "mrn", "medicare", "medicaid", "policy(?= ?(?:no|num|#))", "vat", "ust-?id(?:nr)?", "bsn", "burgerservicenummer", "pesel", "cpf", "dni", "nie", "nif", "curp", "codice fiscale", "passeport", "pasaporte", "passaporto", "carte d'identité", "tfn", "tax file", "aadhaar"]
        let label = "(?<!\\p{L})(?:\(kinds.joined(separator: "|")))(?:[ .]*(?:no|nr|num|number|nummer|numero|número|n°|№|card)\\b)?[ .]*(?:is )?[:#]?[ ]*"
        out += find("\(label)((?:[A-Z]{1,3}[ -])?(?=[A-Z0-9]*\\d)[A-Z0-9]+(?:[./ -]?(?=[A-Z0-9]*\\d)[A-Z0-9]+)*)(?![\\p{L}\\p{N}])", f, group: 1).filter { r in f.digits(r).count >= 4 && r.count <= 30 }
        return out
    }
    /// The checksum of Aadhaar numbers.
    static func verhoeff(_ d: [Int]) -> Bool {
        let p = [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2], [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
                 [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1], [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8]]
        // Multiplication in the group of a pentagon's turns and flips.
        func times(_ a: Int, _ b: Int) -> Int { a < 5 ? (b < 5 ? (a + b) % 5 : (a + b - 5) % 5 + 5) : (b < 5 ? (a - 5 - b + 5) % 5 + 5 : (a - b + 5) % 5) }
        var c = 0
        for (i, v) in d.reversed().enumerated() { c = times(c, p[i % 8][v]) }
        return c == 0
    }

    // MARK: Dates

    private static let months: String = {
        var names: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
                                  "januar", "februar", "märz", "mai", "juni", "juli", "oktober", "dezember", "janvier", "février", "mars", "avril", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
                                  "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre", "gennaio", "febbraio", "aprile", "maggio", "giugno", "luglio", "settembre", "ottobre", "dicembre",
                                  "janeiro", "fevereiro", "março", "maio", "junho", "julho", "setembro", "outubro", "novembro", "dezembro", "januari", "februari", "maart", "mei", "augustus"]
        let f = DateFormatter()
        for n in (f.monthSymbols ?? []) + (f.shortMonthSymbols ?? []) { names.insert(n.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
        return names.filter { $0.count > 2 && $0.rangeOfCharacter(from: .decimalDigits) == nil }.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
    }()
    private static func dates(_ f: Flat) -> [Range<Int>] {
        var out = find("(?<![\\d.,/-])\\d{1,4}([./-]) ?\\d{1,2}\\1 ?\\d{1,4}(?![\\d/-]|[.,]\\d)", f).filter { r in
            let p = f.text.utf16Slice(r).split { !$0.isNumber }.map(String.init)
            guard p.count == 3, let a = Int(p[0]), let b = Int(p[1]), let c = Int(p[2]) else { return false }
            if p[0].count == 4 { return (1000...2999).contains(a) && (1...12).contains(b) && (1...31).contains(c) }
            guard p[0].count <= 2, p[2].count == 4 ? (1000...2999).contains(c) : p[2].count == 2 else { return false }
            return (1...12).contains(a) && (1...31).contains(b) || (1...12).contains(b) && (1...31).contains(a)
        }
        let day = "(?:0?[1-9]|[12]\\d|3[01])(?:st|nd|rd|th|er|º|\\.)?", year = "(?:,? ?(?:de |del )?(?:[12]\\d{3}|'\\d{2}))"
        out += find("(?<![\\p{L}\\d.,])\(day)[ -]?(?:of |de )?(?:\(months))\\b\\.?(?:\(year)|-\\d{2,4})?(?!\\p{L})", f)
        out += find("(?<!\\p{L})(?:\(months))\\.? \(day)(?!\\d)\(year)?(?![\\p{L}\\d])", f)
        out += find("(?<!\\p{L})(?:\(months))\\.?,? [12]\\d{3}(?!\\d)", f)
        out += find("\\d{2,4} ?年 ?\\d{1,2} ?月(?: ?\\d{1,2} ?日)?", f)
        return out
    }

    // MARK: Phones

    private static func phones(_ f: Flat) -> [Range<Int>] {
        func count(_ r: Range<Int>, _ allowed: ClosedRange<Int>) -> Bool { allowed.contains(f.digits(r).count) }
        let gap = "[ ./-]?"
        // With a country code.
        var out = find("(?<![\\w+])(?:\\+|00) ?\\(?[1-9]\\d{0,2}\\)?(?: ?[./-]? ?\\(?\\d+\\)?)+(?!\\w)", f).filter { count($0, 8...16) }
        // North America.
        out += find("(?<![\\d.,/-])(?:1[ .-])?(?:\\([2-9]\\d{2}\\) ?|[2-9]\\d{2}[ .-])[2-9]\\d{2}[ .-]\\d{4}(?![\\d.,-]\\d|\\d)", f)
        // Numbers with a leading zero, written in groups.
        out += find("(?<![\\d.,/-])(?:\\(0\\d{1,5}\\)|0\\d{1,5})(?:\(gap)\\d{2,8}){1,5}(?![\\d]|[.,]\\d)", f).filter { r in
            let hasGap = f.units[r].contains { !(0x30...0x39).contains($0) }
            return count(r, hasGap ? 9...13 : 10...11)
        }
        // Anything after a word that announces a number.
        out += find("(?<!\\p{L})(?:tel|telephone|telefon|teléfono|téléphone|telefono|phone|ph|mobile|mobil|mob|cell|fax|handy|whatsapp|call|sms)(?:[ .]*(?:no|nr|num|number|nummer)\\b)?[ .]*[:#]?[ ]*(\\+?\\(?\\d[\\d ()./-]{4,20}\\d)(?!\\d)", f, group: 1).filter { count($0, 5...16) }
        #if canImport(Darwin)
        if let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            for m in d.matches(in: f.text, range: NSRange(location: 0, length: f.units.count)) {
                let r = m.range.location..<(m.range.location + m.range.length)
                if count(r, 7...16) { out.append(r) }
            }
        }
        #endif
        // Other numbers can look like phone numbers. Those have their own switches.
        let others = dates(f) + cards(f) + ids(f) + ibans(f)
        return out.filter { r in !others.contains { $0.lowerBound <= r.lowerBound && $0.upperBound >= r.upperBound } }
    }

    // MARK: Words

    /// Ignores capitals, accents, line breaks and hyphens at the end of a line. Finds whole words only.
    private static func words(_ words: [String], in scalars: [Unicode.Scalar]) -> [Range<Int>] {
        // Chinese and Japanese lines end anywhere: inside a name, where the break is nothing, and between two names, where it is a space.
        let found = self.words(words, in: scalars, joined: false)
        return found + self.words(words, in: scalars, joined: true).filter { !found.contains($0) }
    }
    private static func words(_ words: [String], in scalars: [Unicode.Scalar], joined: Bool) -> [Range<Int>] {
        var cache: [Unicode.Scalar: [Unicode.Scalar]] = [:]
        func fold(_ raw: Unicode.Scalar) -> [Unicode.Scalar] {
            let u = CJKRadicals.key(raw)
            if let c = cache[u] { return c }
            let v: [Unicode.Scalar]
            switch u.properties.generalCategory {
            case .nonspacingMark, .enclosingMark, .format: v = []
            default:
                v = u.properties.isWhitespace ? [" "] : (0x2010...0x2015).contains(u.value) ? ["-"] : u.value == 0x2019 || u.value == 0x2018 ? ["'"]
                    : u.value == 0xDF || u.value == 0x1E9E ? ["s", "s"] : Array(String(u).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars).filter { $0.properties.generalCategory != .nonspacingMark }
            }
            cache[u] = v
            return v
        }
        func isUnspaced(_ u: Unicode.Scalar) -> Bool {
            switch u.value {
            case 0x3005...0x3007, 0x3040...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
            default: false
            }
        }
        var text: [Unicode.Scalar] = [], map: [Int] = [], i = 0
        while i < scalars.count {
            let u = scalars[i]
            // "confi-" at the end of a line and "dential" on the next one belong together.
            if u == "-" || u.value == 0x2010 || u.value == 0xAD {
                var j = i + 1
                while j < scalars.count, scalars[j] == " " { j += 1 }
                if j < scalars.count, scalars[j] == "\n" || scalars[j] == "\r" {
                    while j < scalars.count, scalars[j].properties.isWhitespace { j += 1 }
                    if j < scalars.count, scalars[j].properties.isAlphabetic { i = j; continue }
                }
            }
            if joined, u == "\n" || u == "\r", i > 0, isUnspaced(scalars[i - 1]) {
                var j = i
                while j < scalars.count, scalars[j].properties.isWhitespace { j += 1 }
                if j < scalars.count, isUnspaced(scalars[j]) { i = j; continue }
            }
            for v in fold(u) where v != " " || text.last != " " { text.append(v); map.append(i) }
            i += 1
        }
        func joins(_ a: Unicode.Scalar, _ b: Unicode.Scalar) -> Bool {
            // Chinese, Japanese and Thai don't put spaces between words.
            func isLetter(_ u: Unicode.Scalar) -> Bool { CharacterSet.alphanumerics.contains(u) && !(0x0E00...0x0E7F).contains(u.value) && !(0x3040...0x30FF).contains(u.value) && !(0x3400...0x9FFF).contains(u.value) }
            return isLetter(a) && isLetter(b)
        }
        var out: [Range<Int>] = []
        for word in words {
            var w: [Unicode.Scalar] = []
            for u in word.unicodeScalars { for v in fold(u) where v != " " || w.last != " " { w.append(v) } }
            guard let first = w.first, let last = w.last, w.count <= text.count else { continue }
            var at = 0
            while at + w.count <= text.count {
                if text[at] == first, text[at..<(at + w.count)].elementsEqual(w) {
                    let end = at + w.count
                    if at == 0 || !joins(text[at - 1], first), end == text.count || !joins(last, text[end]) {
                        out.append(map[at]..<(map[end - 1] + 1))
                        at = end
                        continue
                    }
                }
                at += 1
            }
        }
        return out
    }
}

private extension String {
    func utf16Slice(_ r: Range<Int>) -> Substring { self[String.Index(utf16Offset: r.lowerBound, in: self)..<String.Index(utf16Offset: r.upperBound, in: self)] }
}
