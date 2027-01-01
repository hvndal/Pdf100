import Foundation

/// Tells fonts with serifs from those without, so that a stand-in looks like its neighbors.
enum FontFamily {
    /// Well-known families with serifs, slab serifs and their Chinese, Japanese and Korean relatives. Written as names compare here: small letters without spaces and signs.
    private static let serifs = """
        times georgia garamond cambria constantia palatino bookantiqua bookman baskerville didot bodoni caslon centuryschoolbook newcentury centuryold minion charter cochin hoefler iowan newyork athelas \
        clarendon rockwell slab merriweather playfair libertin crimson tinos nimbusrom fraunces cormorant spectral arvo domine caladea gelasio frankruehl cmr cmbx cmti sfrm lmroman latinmodernroman stix \
        perpetua sabon bembo goudy plantin galliard janson melior tiempos canela publico lyontext freighttext egyptienne americantypewriter trajan cardo alegreya vollkorn literata bitter sitka davidlibre \
        mincho simsun songti stsong fangsong mingliu lisong kozmin ryumin batang myungjo myeongjo gungsuh
        """.split(separator: " ").map(String.init)
    /// Too short to look for inside other names.
    private static let whole: Set<String> = ["lora", "david", "song", "ming", "roman"]

    static func isSerif(_ name: String) -> Bool {
        let parts = name.lowercased().split { !$0.isLetter }, n = parts.joined()
        if n.contains("sans") || n.contains("gothic") { return false }
        return n.contains("serif") || serifs.contains(where: n.contains) || parts.first.map { whole.contains(String($0)) } == true
    }
}
