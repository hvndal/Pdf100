import Foundation

/// The facts about a JPEG that a PDF needs to show it without decoding and recompressing it.
struct JPEGInfo: Equatable {
    var width = 0
    var height = 0
    /// 1 gray, 3 color, 4 CMYK.
    var components = 0
    var bits = 8
    /// EXIF orientation, 1 to 8.
    var orientation = 1
    /// Pixels per inch, if the file states it.
    var dpi: Double?
    var hasAdobeMarker = false
    var adobeTransform = 0
    /// Three components stored as plain RGB, without the usual color transform.
    var isPlainRGB = false
    /// Baseline, extended or progressive Huffman coding. PDF readers can't show the rarer kinds.
    var isCommonCoding = false
    var profile: Data?
    /// Notes of the camera or an editor, such as the place where the photo was taken.
    var hasNotes = false

    var canEmbed: Bool { isCommonCoding && bits == 8 && width > 0 && height > 0 && [1, 3, 4].contains(components) }
    var isSideways: Bool { orientation >= 5 }
    /// Size in pixels as people see it.
    var uprightWidth: Int { isSideways ? height : width }
    var uprightHeight: Int { isSideways ? width : height }

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) << 8 | Int(b[i + 1]) : 0 }
        var i = 2
        var chunks: [Int: Data] = [:]
        var chunkTotal = 0
        var jfifDPI: Double?
        var exifDPI: Double?
        var found = false
        while i + 3 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0 || marker == 0x01 || (0xD0...0xD8).contains(marker) { i += 2; continue }
            if marker == 0xD9 || marker == 0xDA { break }
            let length = u16(i + 2)
            let start = i + 4, end = i + 2 + length
            guard length >= 2, end <= b.count else { break }
            if marker == 0xE1 || marker == 0xED || marker == 0xFE { hasNotes = true }
            switch marker {
            case 0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF:
                guard length >= 8 else { return nil }
                isCommonCoding = marker <= 0xC2
                bits = Int(b[start]); height = u16(start + 1); width = u16(start + 3); components = Int(b[start + 5])
                if components == 3, start + 12 < end { isPlainRGB = [b[start + 6], b[start + 9], b[start + 12]] == [0x52, 0x47, 0x42] }
                found = true
            case 0xE0:
                if length >= 14, Array(b[start..<start + 5]) == Array("JFIF\0".utf8) {
                    let unit = b[start + 7], x = Double(u16(start + 8))
                    if x > 1 { jfifDPI = unit == 1 ? x : unit == 2 ? x * 2.54 : nil }
                }
            case 0xE1:
                if length > 16, Array(b[start..<start + 6]) == Array("Exif\0\0".utf8) {
                    let exif = Self.exif(Array(b[start + 6..<end]))
                    if let o = exif.orientation { orientation = o }
                    exifDPI = exif.dpi
                }
            case 0xE2:
                if length > 16, Array(b[start..<start + 12]) == Array("ICC_PROFILE\0".utf8) {
                    chunks[Int(b[start + 12])] = Data(b[start + 14..<end])
                    chunkTotal = Int(b[start + 13])
                }
            case 0xEE:
                if length >= 14, Array(b[start..<start + 5]) == Array("Adobe".utf8) { hasAdobeMarker = true; adobeTransform = Int(b[start + 11]) }
            default: break
            }
            i = end
        }
        guard found else { return nil }
        if hasAdobeMarker { isPlainRGB = components == 3 && adobeTransform == 0 }
        dpi = jfifDPI ?? exifDPI
        if chunkTotal > 0, chunks.count == chunkTotal {
            let whole = (1...chunkTotal).reduce(into: Data()) { $0 += chunks[$1] ?? Data() }
            if whole.count == chunks.values.reduce(0, { $0 + $1.count }), Self.matches(whole, components: components) { profile = whole }
        }
    }

    /// A profile for another number of channels would make the picture unreadable.
    private static func matches(_ profile: Data, components: Int) -> Bool {
        let b = [UInt8](profile.prefix(40))
        guard b.count == 40, Array(b[36..<40]) == Array("acsp".utf8) else { return false }
        let space = String(decoding: b[16..<20], as: UTF8.self)
        return space == ["GRAY", "", "RGB ", "CMYK"][max(0, min(3, components - 1))]
    }

    private static func exif(_ b: [UInt8]) -> (orientation: Int?, dpi: Double?) {
        guard b.count > 14 else { return (nil, nil) }
        let little = b[0] == 0x49
        func u16(_ i: Int) -> Int { i >= 0 && i + 1 < b.count ? (little ? Int(b[i + 1]) << 8 | Int(b[i]) : Int(b[i]) << 8 | Int(b[i + 1])) : 0 }
        func u32(_ i: Int) -> Int { little ? u16(i + 2) << 16 | u16(i) : u16(i) << 16 | u16(i + 2) }
        guard u16(2) == 42 else { return (nil, nil) }
        let ifd = u32(4)
        guard ifd >= 8, ifd + 2 <= b.count else { return (nil, nil) }
        var orientation: Int?
        var resolution: Double?
        var unit = 2
        for n in 0..<min(u16(ifd), 200) {
            let e = ifd + 2 + n * 12
            guard e + 12 <= b.count else { break }
            switch u16(e) {
            case 0x0112: if (1...8).contains(u16(e + 8)) { orientation = u16(e + 8) }
            case 0x011A:
                let p = u32(e + 8)
                if p + 8 <= b.count, u32(p + 4) > 0 { resolution = Double(u32(p)) / Double(u32(p + 4)) }
            case 0x0128: unit = u16(e + 8)
            default: break
            }
        }
        return (orientation, resolution.flatMap { $0 > 1 ? (unit == 3 ? $0 * 2.54 : unit == 2 ? $0 : nil) : nil })
    }
}
