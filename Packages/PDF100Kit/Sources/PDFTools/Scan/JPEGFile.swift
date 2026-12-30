import Foundation

/// Reads and tidies JPEG files without touching the picture itself.
enum JPEGFile {
    struct Header { var width, height, components: Int }

    /// Size and number of color channels.
    static func header(_ data: Data) -> Header? {
        var found: Header?
        walk(data) { marker, body in
            // Every start-of-frame marker, leaving out the tables that share their range.
            if marker >= 0xC0, marker <= 0xCF, ![0xC4, 0xC8, 0xCC].contains(marker), body.count >= 6 {
                let b = [UInt8](body.prefix(6))
                found = Header(width: Int(b[3]) << 8 | Int(b[4]), height: Int(b[1]) << 8 | Int(b[2]), components: Int(b[5]))
                return false
            }
            return true
        }
        return found
    }

    struct Cleaned { var data: Data; var hadLocation = false; var hadCameraDetails = false; var removed = 0 }

    /// Drops notes that cameras and editors leave: Exif with place and time, XMP, Photoshop data, comments and extra pictures after the end.
    /// Keeps the color profile and the Adobe marker, because colors would change without them. Returns nil if there is nothing to drop or the file is odd.
    static func withoutHiddenData(_ data: Data, keepProfile: Bool = true) -> Cleaned? {
        let b = [UInt8](data)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var out = Data([0xFF, 0xD8]), result = Cleaned(data: Data()), i = 2
        while true {
            guard i + 1 < b.count, b[i] == 0xFF else { return nil }
            while i + 1 < b.count, b[i + 1] == 0xFF { i += 1 }
            guard i + 1 < b.count else { return nil }
            let marker = b[i + 1]
            if marker == 0xD9 {
                out.append(contentsOf: [0xFF, 0xD9])
                // Some phones store a second picture after the end, with its own location.
                if i + 2 < b.count, b[(i + 2)...].contains(where: { $0 != 0 && $0 != 10 && $0 != 13 }) { result.removed += b.count - i - 2 }
                break
            }
            if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { out.append(contentsOf: b[i..<(i + 2)]); i += 2; continue }
            guard i + 3 < b.count else { return nil }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            let end = i + 2 + length
            guard length >= 2, end <= b.count else { return nil }
            let body = b[(i + 4)..<end]
            let isProfile = keepProfile && marker == 0xE2 && body.starts(with: Array("ICC_PROFILE\0".utf8))
            let isNote = (marker >= 0xE1 && marker <= 0xEF && marker != 0xEE && !isProfile) || marker == 0xFE
            if isNote {
                result.removed += end - i
                if marker == 0xE1, body.starts(with: Array("Exif\0".utf8)) {
                    result.hadCameraDetails = true
                    if hasLocation(Array(body.dropFirst(6))) { result.hadLocation = true }
                }
            } else { out.append(contentsOf: b[i..<end]) }
            i = end
            if marker == 0xDA {
                // The picture data runs until the next real marker.
                let from = i
                while i + 1 < b.count, !(b[i] == 0xFF && b[i + 1] != 0 && b[i + 1] != 0xFF && !(b[i + 1] >= 0xD0 && b[i + 1] <= 0xD7)) { i += 1 }
                if i + 1 >= b.count {
                    // No end marker. Readers cope with that, so keep the rest as it is.
                    out.append(contentsOf: b[from...])
                    break
                }
                out.append(contentsOf: b[from..<i])
            }
        }
        guard result.removed > 0 else { return nil }
        result.data = out
        return result
    }

    /// True if the Exif block has a GPS directory.
    private static func hasLocation(_ t: [UInt8]) -> Bool {
        guard t.count > 8 else { return false }
        let little = t[0] == 0x49
        func u16(_ i: Int) -> Int { i + 1 < t.count ? (little ? Int(t[i + 1]) << 8 | Int(t[i]) : Int(t[i]) << 8 | Int(t[i + 1])) : 0 }
        func u32(_ i: Int) -> Int { little ? u16(i + 2) << 16 | u16(i) : u16(i) << 16 | u16(i + 2) }
        let start = u32(4)
        guard start + 2 <= t.count else { return false }
        for n in 0..<u16(start) where u16(start + 2 + n * 12) == 0x8825 { return true }
        return false
    }

    private static func walk(_ data: Data, _ visit: (UInt8, Data) -> Bool) {
        var i = data.startIndex + 2
        guard data.count > 4, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 else { return }
        while i + 3 < data.endIndex {
            guard data[i] == 0xFF else { return }
            let marker = data[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { i += 2; continue }
            if marker == 0xD9 || marker == 0xDA { return }
            let length = Int(data[i + 2]) << 8 | Int(data[i + 3])
            let end = i + 2 + length
            guard length >= 2, end <= data.endIndex else { return }
            if !visit(marker, data[(i + 4)..<end]) { return }
            i = end
        }
    }
}

/// Removes text and private boxes from JPEG 2000 files, which can hold the same notes as Exif.
enum JPEG2000File {
    static func withoutHiddenData(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 12, Array(b[4..<8]) == Array("jP  ".utf8) else { return nil }
        var out = Data(), i = 0, dropped = false
        while i + 8 <= b.count {
            var size = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let kind = Array(b[(i + 4)..<(i + 8)])
            if size == 1 {
                guard i + 16 <= b.count else { return nil }
                size = b[(i + 8)..<(i + 16)].reduce(0) { ($0 & 0xFF_FFFF_FFFF) << 8 | Int($1) }
            }
            if size == 0 { size = b.count - i }
            guard size >= 8, i + size <= b.count else { return nil }
            if kind == Array("uuid".utf8) || kind == Array("xml ".utf8) || kind == Array("uinf".utf8) { dropped = true } else { out.append(contentsOf: b[i..<(i + size)]) }
            i += size
        }
        return dropped && i == b.count ? out : nil
    }
}
