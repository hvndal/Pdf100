import Foundation

/// A black and white picture, one bit per dot. A set bit is black.
struct BitImage {
    let width, height, rowBytes: Int
    var bits: [UInt8]
    init(width: Int, height: Int) {
        self.width = width; self.height = height
        rowBytes = (width + 7) / 8
        bits = [UInt8](repeating: 0, count: rowBytes * height)
    }
    func isBlack(_ x: Int, _ y: Int) -> Bool { bits[y * rowBytes + x >> 3] & (0x80 >> UInt8(x & 7)) != 0 }
    mutating func setBlack(_ x: Int, _ y: Int) { bits[y * rowBytes + x >> 3] |= 0x80 >> UInt8(x & 7) }
}

/// Fax compression (CCITT Group 4), the smallest lossless form for black and white pages that every PDF reader knows.
enum FaxEncoder {
    /// Data for a stream with /CCITTFaxDecode and /K -1.
    static func encode(_ image: BitImage) -> Data {
        var w = BitWriter()
        let width = image.width
        // Positions where the color changes, starting from white. Two sentinels save bounds checks.
        var above: [Int] = [width, width, width]
        for y in 0..<image.height {
            let row = changes(image, y)
            encode(row, above, width, &w)
            above = row
        }
        w.put(0x001, 12); w.put(0x001, 12)
        return w.finish()
    }

    private static func changes(_ image: BitImage, _ y: Int) -> [Int] {
        var out: [Int] = []
        var x = 0, black = false
        let start = y * image.rowBytes
        image.bits.withUnsafeBufferPointer { p in
            while x < image.width {
                if x & 7 == 0 {
                    // Whole bytes of one color go fast.
                    let same: UInt8 = black ? 0xFF : 0
                    while x + 8 <= image.width, p[start + x >> 3] == same { x += 8 }
                    if x >= image.width { break }
                }
                let dot = p[start + x >> 3] & (0x80 >> UInt8(x & 7)) != 0
                if dot != black { out.append(x); black = dot }
                x += 1
            }
        }
        out.append(image.width); out.append(image.width); out.append(image.width)
        return out
    }

    private static func encode(_ row: [Int], _ above: [Int], _ width: Int, _ w: inout BitWriter) {
        var a0 = -1, black = false, i = 0, j = 0
        while a0 < width {
            // a1: the next change on this row. b1: the first change above, right of a0, to the opposite color.
            while i < row.count - 1, row[i] <= a0, row[i] < width { i += 1 }
            while (i & 1 == 1) != black, i < row.count - 1, row[i] < width { i += 1 }
            let a1 = row[i]
            while j > 0, above[j - 1] > a0 { j -= 1 }
            while j < above.count - 1, above[j] <= a0, above[j] < width { j += 1 }
            if (j & 1 == 1) != black, above[j] < width { j += 1 }
            let b1 = above[j]
            let b2 = j + 1 < above.count ? above[j + 1] : width
            if b2 < a1 { w.put(0b0001, 4); a0 = b2; continue }
            let d = a1 - b1
            if abs(d) <= 3 {
                switch d {
                case 0: w.put(0b1, 1)
                case 1: w.put(0b011, 3)
                case 2: w.put(0b000011, 6)
                case 3: w.put(0b0000011, 7)
                case -1: w.put(0b010, 3)
                case -2: w.put(0b000010, 6)
                default: w.put(0b0000010, 7)
                }
                a0 = a1; black.toggle()
            } else {
                let a2 = i + 1 < row.count ? row[i + 1] : width
                w.put(0b001, 3)
                run(a1 - max(a0, 0), black, &w)
                run(a2 - a1, !black, &w)
                a0 = a2
            }
        }
    }
    private static func run(_ length: Int, _ black: Bool, _ w: inout BitWriter) {
        let table = black ? blackCodes : whiteCodes
        var n = length
        while n > 2623 { w.put(table[103]); n -= 2560 }
        if n > 63 { w.put(table[63 + n / 64]); n %= 64 }
        w.put(table[n])
    }

    struct BitWriter {
        private var out: [UInt8] = []
        private var hold: UInt32 = 0
        private var count = 0
        mutating func put(_ entry: UInt32) { put(entry & 0xFFFF, Int(entry >> 16)) }
        mutating func put(_ value: UInt32, _ bits: Int) {
            hold = hold << UInt32(bits) | value; count += bits
            while count >= 8 { out.append(UInt8(truncatingIfNeeded: hold >> UInt32(count - 8))); count -= 8 }
        }
        mutating func finish() -> Data { if count > 0 { put(0, 8 - count) }; return Data(out) }
    }

    // Run length codes from ITU-T T.4: runs 0 to 63, then 64 to 2560 in steps of 64. High half: number of bits. Low half: the code.
    private static let whiteCodes: [UInt32] = [
        0x80035, 0x60007, 0x40007, 0x40008, 0x4000b, 0x4000c, 0x4000e, 0x4000f, 0x50013, 0x50014, 0x50007, 0x50008, 0x60008, 0x60003, 0x60034, 0x60035, 0x6002a, 0x6002b, 0x70027, 0x7000c,
        0x70008, 0x70017, 0x70003, 0x70004, 0x70028, 0x7002b, 0x70013, 0x70024, 0x70018, 0x80002, 0x80003, 0x8001a, 0x8001b, 0x80012, 0x80013, 0x80014, 0x80015, 0x80016, 0x80017, 0x80028,
        0x80029, 0x8002a, 0x8002b, 0x8002c, 0x8002d, 0x80004, 0x80005, 0x8000a, 0x8000b, 0x80052, 0x80053, 0x80054, 0x80055, 0x80024, 0x80025, 0x80058, 0x80059, 0x8005a, 0x8005b, 0x8004a,
        0x8004b, 0x80032, 0x80033, 0x80034, 0x5001b, 0x50012, 0x60017, 0x70037, 0x80036, 0x80037, 0x80064, 0x80065, 0x80068, 0x80067, 0x900cc, 0x900cd, 0x900d2, 0x900d3, 0x900d4, 0x900d5,
        0x900d6, 0x900d7, 0x900d8, 0x900d9, 0x900da, 0x900db, 0x90098, 0x90099, 0x9009a, 0x60018, 0x9009b, 0xb0008, 0xb000c, 0xb000d, 0xc0012, 0xc0013, 0xc0014, 0xc0015, 0xc0016, 0xc0017,
        0xc001c, 0xc001d, 0xc001e, 0xc001f,
    ]
    private static let blackCodes: [UInt32] = [
        0xa0037, 0x30002, 0x20003, 0x20002, 0x30003, 0x40003, 0x40002, 0x50003, 0x60005, 0x60004, 0x70004, 0x70005, 0x70007, 0x80004, 0x80007, 0x90018, 0xa0017, 0xa0018, 0xa0008, 0xb0067,
        0xb0068, 0xb006c, 0xb0037, 0xb0028, 0xb0017, 0xb0018, 0xc00ca, 0xc00cb, 0xc00cc, 0xc00cd, 0xc0068, 0xc0069, 0xc006a, 0xc006b, 0xc00d2, 0xc00d3, 0xc00d4, 0xc00d5, 0xc00d6, 0xc00d7,
        0xc006c, 0xc006d, 0xc00da, 0xc00db, 0xc0054, 0xc0055, 0xc0056, 0xc0057, 0xc0064, 0xc0065, 0xc0052, 0xc0053, 0xc0024, 0xc0037, 0xc0038, 0xc0027, 0xc0028, 0xc0058, 0xc0059, 0xc002b,
        0xc002c, 0xc005a, 0xc0066, 0xc0067, 0xa000f, 0xc00c8, 0xc00c9, 0xc005b, 0xc0033, 0xc0034, 0xc0035, 0xd006c, 0xd006d, 0xd004a, 0xd004b, 0xd004c, 0xd004d, 0xd0072, 0xd0073, 0xd0074,
        0xd0075, 0xd0076, 0xd0077, 0xd0052, 0xd0053, 0xd0054, 0xd0055, 0xd005a, 0xd005b, 0xd0064, 0xd0065, 0xb0008, 0xb000c, 0xb000d, 0xc0012, 0xc0013, 0xc0014, 0xc0015, 0xc0016, 0xc0017,
        0xc001c, 0xc001d, 0xc001e, 0xc001f,
    ]
}
