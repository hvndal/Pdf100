import Foundation

/// Reads the radicals of Chinese and Japanese as the ordinary characters they look like.
///
/// Fonts often draw "日" (U+65E5) and the radical "⽇" (U+2F47) with one shape. A PDF stores shapes, and whoever writes down their
/// meaning has to pick one of the two characters. Some pick the radical, so a search for the ordinary word finds nothing.
/// Only radicals change here. One character always becomes one character of the same length, so positions in a text stay valid.
public enum CJKRadicals {
    /// U+2F00 to U+2FD5, in order.
    private static let kangxi = Array("""
        一丨丶丿乙亅二亠人儿入八冂冖冫几凵刀力勹匕匚匸十卜卩厂厶又口囗土士夂夊夕大女子宀寸小尢尸屮山巛工己巾干幺广廴廾弋弓彐彡彳心戈戶手支攴文斗斤方无日曰月木欠止歹殳毋比毛氏气水火爪父爻爿片牙牛犬\
        玄玉瓜瓦甘生用田疋疒癶白皮皿目矛矢石示禸禾穴立竹米糸缶网羊羽老而耒耳聿肉臣自至臼舌舛舟艮色艸虍虫血行衣襾見角言谷豆豕豸貝赤走足身車辛辰辵邑酉釆里金長門阜隶隹雨靑非面革韋韭音頁風飛食首香\
        馬骨高髟鬥鬯鬲鬼魚鳥鹵鹿麥麻黃黍黑黹黽鼎鼓鼠鼻齊齒龍龜龠
        """.unicodeScalars)
    /// U+2E80 to U+2EF3, in order, from Unicode's EquivalentUnifiedIdeograph.txt. A dash marks those without such a character, or with one that takes more room in UTF-16.
    private static let supplement = Array("""
        -厂乛乚乙亻冂-刀刂卜㔾小小兀尣尢-巳幺彑-忄心扌攵-旡日月歺母民氵氺灬爫爫丬牛犭王-目示礻-糹纟罓罒㓁冗-羊--耂肀聿肉-艹艹艹虎衤覀西见角-讠贝-车辶辶辶邑钅長镸长门-阝雨青韦页风飞食-飠饣-马骨鬼鱼鸟卤麦黄黾斉齐歯齿竜龙龜亀龟
        """.unicodeScalars)

    public static func fold(_ u: Unicode.Scalar) -> Unicode.Scalar {
        switch u.value {
        case 0x2F00...0x2FD5: return kangxi[Int(u.value) - 0x2F00]
        case 0x2E80...0x2EF3: let v = supplement[Int(u.value) - 0x2E80]; return v == "-" ? u : v
        default: return u
        }
    }
    public static func fold(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { fold($0) != $0 }) else { return s }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars { out.append(fold(u)) }
        return String(out)
    }

    /// For finding words only. Never for text a person gets to see, and not for telling two texts apart, where 黑 changed to 黒 is a change. "⼾" and "⿊" are one shape with "戶" and "黑" in some fonts, but with "戸" or "户" and "黒" in others,
    /// and nothing in the file says which. So the name "黒田" and its copy stored as "⿊⽥" are only found if all of these count as one.
    public static func key(_ u: Unicode.Scalar) -> Unicode.Scalar {
        switch u {
        case "\u{2F3E}", "\u{6237}", "\u{6238}": return "\u{6236}"
        case "\u{2FCA}", "\u{9ED2}": return "\u{9ED1}"
        default: return fold(u)
        }
    }
    public static func key(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { key($0) != $0 }) else { return s }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars { out.append(key(u)) }
        return String(out)
    }

    /// Where some words stand in the text of a page, in UTF-16 units. Ignores capitals, accents and line breaks, and takes radicals for ordinary characters.
    public static func ranges(of words: String, in text: String) -> [NSRange] {
        // A line can end inside a name, where the break is nothing, or between two names, where it is a space.
        let found = ranges(of: words, in: text, joined: true)
        let more = ranges(of: words, in: text, joined: false).filter { r in !found.contains { NSIntersectionRange($0, r).length > 0 } }
        return more.isEmpty ? found : (found + more).sorted { $0.location < $1.location }
    }
    private static func ranges(of words: String, in text: String, joined: Bool) -> [NSRange] {
        let (want, _) = flat(words.trimmingCharacters(in: .whitespacesAndNewlines), joined), (have, map) = flat(text, joined)
        let page = have as NSString
        guard !want.isEmpty else { return [] }
        var out: [NSRange] = [], at = 0
        while at < page.length {
            let r = page.range(of: want, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: at, length: page.length - at))
            guard r.location != NSNotFound, r.length > 0 else { break }
            let start = map[r.location], end = map[NSMaxRange(r) - 1] + 1
            out.append(NSRange(location: start, length: end - start))
            at = NSMaxRange(r)
        }
        return out
    }
    /// Folded text with single spaces, and where each unit came from. With `joined`, a line break inside Chinese or Japanese text is no space.
    private static func flat(_ s: String, _ joined: Bool) -> (text: String, map: [Int]) {
        func isBlank(_ c: UInt16) -> Bool { c == 32 || (9...13).contains(c) || c == 0xA0 || c == 0x3000 || c == 0x2028 || c == 0x2029 }
        func isBreak(_ c: UInt16) -> Bool { (10...13).contains(c) || c == 0x2028 || c == 0x2029 }
        func isUnspaced(_ c: UInt16) -> Bool { (0x2E80...0xA4CF).contains(c) || (0xD840...0xDFFF).contains(c) || (0xF900...0xFAFF).contains(c) || (0xFF00...0xFFEF).contains(c) }
        let all = Array(key(s).utf16)
        var units: [UInt16] = [], map: [Int] = [], i = 0
        while i < all.count {
            guard isBlank(all[i]) else { units.append(all[i]); map.append(i); i += 1; continue }
            var j = i, breaks = false
            while j < all.count, isBlank(all[j]) { breaks = breaks || isBreak(all[j]); j += 1 }
            let inside = i > 0 && j < all.count && isUnspaced(all[i - 1]) && isUnspaced(all[j])
            if !(joined && breaks && inside) { units.append(32); map.append(i) }
            i = j
        }
        return (String(decoding: units, as: UTF16.self), map)
    }
}
