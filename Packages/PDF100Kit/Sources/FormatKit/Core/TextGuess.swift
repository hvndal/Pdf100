import Foundation

/// Finds the code page of text that names none and isn't Unicode, by how well its letters fit the languages that use each page.
enum TextGuess {
    private struct Language {
        /// The log of each byte's share among the letters of this language.
        var fit: [Double], tag: String
    }
    private struct Page { var code: Int, languages: [Language], isLower: [Bool], isUpper: [Bool] }

    /// Letters beyond A to Z, the most frequent ones first. The first Western entry stands for lists of names from many countries.
    private static let alphabets: [(code: Int, letters: [(tag: String, letters: String)])] = [
        (1252, [("", "éäöüáíóßèñçåøæàúêãõôâîûëïùìòýœðþ"), ("de", "üäöß"), ("fr", "éèàêçùôâîûïëœ"), ("es", "óíáéñú¿ü¡"), ("pt", "ãçáéíóõêúâàô"), ("it", "àèùòìé"), ("nl", "ëéïöèü"), ("sv", "äöåé"), ("da", "øåæé"), ("fi", "äöå"), ("is", "íáðéöóúýþæ"), ("ca", "éàóíèçòúï"), ("sq", "ëç")]),
        (1250, [("pl", "łąężóśćńź"), ("cs", "íáěéžřčšýůúňťóď"), ("sk", "áíčžéýšúľťôňäďóĺŕ"), ("hu", "áéöőóüíűú"), ("ro", "ăîşţâ"), ("hr", "čšžćđ")]),
        (1254, [("tr", "ıüşçğöiâî")]),
        (1257, [("lt", "ėšųįžąūčę"), ("lv", "āīēšūņļžķģč"), ("et", "äõüöšž")]),
        (1251, [("ru", "оеаинтсрвлкмдпуяыьгзбчйхжшюцщэфъё"), ("uk", "оаинвітерсклудмпязьбгйчхжюєцїшщфґ"), ("bg", "аиоентрсвлкдпмзгъуябчйжцщшхюфь"), ("sr", "аоиенрјстукдвпмљбгзчшћжцхњђфџ")]),
        (20866, [("ru", "оеаинтсрвлкмдпуяыьгзбчйхжшюцщэфъё")]),
        (866, [("ru", "оеаинтсрвлкмдпуяыьгзбчйхжшюцщэфъё")]),
        (1253, [("el", "αοιετσνηυρπκμλςωγάίδέόχήθώύβφξζψϊ")]),
        (1255, [("he", "יוהלאתמברשנםדחעקפגטזסכןצךףץ")]),
        (1256, [("ar", "ايلنومرتةبعدسكفقحجأشصطخىضإذئغءثظزؤآ"), ("fa", "ايرندمتهوسشبگكلزخعپفقآجصضحچطغظثذژ")]),
        (874, [("th", "านรอกเ่งมยลวดท้สตะปบิคีหัแจพใขชื์ไุธโูำฟผถศซฐญณษฉฎฮ็ๆๅ")]),
    ]
    private static let pages: [Page] = alphabets.map { code, letters in
        let text = (0..<128).map { TextDecoding.known(Data([UInt8($0 + 128)]), codePage: code) ?? "" }, low = text.map { $0.lowercased() }
        return Page(code: code, languages: letters.map { tag, letters in
            let order = letters.unicodeScalars.map { String($0) }, sum = order.indices.reduce(0) { $0 + 1 / Double($1 + 4) }
            return Language(fit: low.map { c in order.firstIndex(of: c).map { log(1 / Double($0 + 4) / sum) } ?? (signs.contains(c) ? -4 : -9) }, tag: tag)
        }, isLower: text.map { $0 != $0.uppercased() }, isUpper: text.map { $0 != $0.lowercased() })
    }
    /// Signs that touch words in every language. They say little, since most pages have them in the same place.
    private static let signs: Set<String> = ["‘", "’", "‚", "“", "”", "„", "«", "»", "‹", "›", "–", "—", "…", "€", "§", "©", "®", "™", "°", "´", "•", "·", "\u{A0}", "\u{AD}"]

    /// The most likely code page. It is sure if the text is plain Western or in the language of the device.
    static func codePage(_ data: Data, language: String? = Locale.preferredLanguages.first) -> (code: Int, isSure: Bool) {
        // A part of the file is enough, from the first letter that matters.
        guard var start = data.firstIndex(where: { $0 > 127 }) else { return (1252, true) }
        while start > data.startIndex, isLetter(data[start - 1]) { start -= 1 }
        let sample = [UInt8](data[start..<min(start + 100_000, data.endIndex)]), own = (language ?? "").lowercased()
        if let code = asian(sample, own) { return code }
        let words = sample.split { !isLetter($0) && $0 < 128 }.filter { w in
            guard w.count > 1, w.contains(where: { $0 > 127 }) else { return false }
            // As in m²
            return !([0xB2, 0xB3].contains(w[w.endIndex - 1]) && ["m", "mm", "cm", "dm", "km"].contains(String(decoding: w.dropLast(), as: UTF8.self).lowercased()))
        }
        var counts = [Int](repeating: 0, count: 128)
        for w in words { for b in w where b > 127 { counts[Int(b) - 128] += 1 } }
        let total = counts.reduce(0, +)
        guard total > 0 else { return (1252, true) }
        let latin: Set<Int> = [1250, 1252, 1254, 1257]
        var best = (score: -Double.infinity, code: 1252, tag: "", fit: 0.0)
        for page in pages {
            // A capital after a small letter shows a wrong page, and so do two scripts in one word.
            var breaks = 0
            for w in words {
                var wasLower = false, last: UInt8 = 0
                for b in w {
                    let i = Int(b) - 128, upper = i < 0 ? b < 97 : page.isUpper[i]
                    if wasLower, upper, i >= 0 { breaks += 1 }
                    if !latin.contains(page.code), last > 0, (last > 127) != (b > 127) { breaks += 1 }
                    wasLower = i < 0 ? b >= 97 : page.isLower[i]
                    last = b
                }
            }
            for l in page.languages {
                let fit = counts.indices.reduce(0) { $0 + Double(counts[$1]) * l.fit[$1] } - 4 * Double(breaks)
                // Western text is the most common, and so is the language of the device.
                let score = fit + (page.code == 1252 ? 3 : 0) + (!l.tag.isEmpty && own.hasPrefix(l.tag) ? 4 : 0)
                if score > best.score { best = (score, page.code, l.tag, fit / Double(total)) }
            }
        }
        return (best.code, best.code == 1252 ? best.fit > -4.5 : !best.tag.isEmpty && own.hasPrefix(best.tag))
    }
    private static func isLetter(_ b: UInt8) -> Bool { b > 127 || (b | 32 >= 97 && b | 32 <= 122) }

    /// Chinese, Japanese and Korean, where most letters take two bytes.
    private static func asian(_ b: [UInt8], _ language: String) -> (code: Int, isSure: Bool)? {
        /// Shares of the pairs: frequent letters, kana, second bytes below 128, pairs right behind another one. Nil if the bytes don't form pairs.
        func read(_ leads: (UInt8) -> Bool, _ second: (UInt8) -> Bool, _ frequent: (UInt8, UInt8) -> Bool, _ kana: (UInt8, UInt8) -> Bool) -> (pairs: Int, frequent: Double, kana: Double, low: Double, joined: Double)? {
            var i = 0, pairs = 0, good = 0, kanaCount = 0, low = 0, bad = 0, joined = 0, end = -1
            while i < b.count {
                if b[i] < 128 { i += 1; continue }
                guard i + 1 < b.count else { break }
                if leads(b[i]), second(b[i + 1]) {
                    pairs += 1
                    if frequent(b[i], b[i + 1]) { good += 1 }
                    if kana(b[i], b[i + 1]) { kanaCount += 1 }
                    if b[i + 1] < 128 { low += 1 }
                    if end == i { joined += 1 }
                    i += 2; end = i
                } else { bad += 1; i += 1 }
            }
            guard pairs > 2, bad * 50 <= pairs else { return nil }
            let n = Double(pairs)
            return (pairs, Double(good) / n, Double(kanaCount) / n, Double(low) / n, Double(joined) / n)
        }
        func isHigh(_ x: UInt8) -> Bool { x > 0xA0 && x < 0xFF }
        func isAny(_ x: UInt8) -> Bool { x >= 0x40 && x != 0x7F && x != 0x80 && x < 0xFF }
        func found(_ code: Int, _ tag: String) -> (code: Int, isSure: Bool) { (code, language.hasPrefix(tag)) }
        // Shift JIS
        if let r = read({ (0x81...0x9F).contains($0) || (0xE0...0xEF).contains($0) }, { $0 >= 0x40 && $0 != 0x7F && $0 < 0xFD }, { a, _ in (0x81...0x83).contains(a) || (0x88...0x97).contains(a) }, { a, x in a == 0x82 && (0x9F...0xF1).contains(x) || a == 0x83 && x < 0x97 }),
           r.frequent > 0.85, r.kana > 0.1 || r.joined > 0.4 { return found(932, "ja") }
        if let r = read(isHigh, isHigh, { a, _ in a == 0xA1 || a == 0xA4 || a == 0xA5 || (0xB0...0xCF).contains(a) }, { a, _ in a == 0xA4 || a == 0xA5 }), r.frequent > 0.85, r.kana > 0.05 { return found(51932, "ja") }
        // Big5 also uses second bytes from the ASCII range.
        if let r = read(isHigh, { (0x40...0x7E).contains($0) || isHigh($0) }, { a, _ in a == 0xA1 || (0xA4...0xC6).contains(a) }, { _, _ in false }), r.frequent > 0.85, r.low > 0.1, r.low < 0.7 { return found(950, "zh") }
        if let r = read(isHigh, isHigh, { a, _ in a == 0xA1 || a == 0xA3 || (0xB0...0xC8).contains(a) }, { _, _ in false }), r.frequent > 0.97, r.pairs > 7 || language.hasPrefix("ko") { return found(949, "ko") }
        if let r = read({ $0 > 0x80 && $0 < 0xFF }, isAny, { a, x in (a == 0xA1 || a == 0xA3 || (0xB0...0xD7).contains(a)) && isHigh(x) }, { _, _ in false }), r.frequent > 0.85 { return found(936, "zh") }
        return nil
    }
}
