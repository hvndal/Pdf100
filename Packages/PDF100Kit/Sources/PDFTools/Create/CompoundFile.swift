import Foundation

/// Reads the container that Office files used before 2007: a small file system inside one file.
struct CompoundFile {
    static func looksLikeOne(_ data: Data) -> Bool { data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) }

    private let b: [UInt8]
    private let sector: Int
    private let fat: [UInt32]
    private var mini: [UInt32] = []
    private var miniStream: [UInt8] = []
    private var entries: [String: (start: Int, size: Int)] = [:]
    var names: Set<String> { Set(entries.keys) }

    init?(_ data: Data) {
        guard Self.looksLikeOne(data), data.count >= 512 else { return nil }
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> Int { i + 1 < bytes.count ? Int(bytes[i]) | Int(bytes[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
        let shift = u16(30)
        guard shift == 9 || shift == 12 else { return nil }
        let sectorSize = 1 << shift
        let sectorCount = bytes.count / sectorSize
        b = bytes; sector = sectorSize
        // Sectors that hold the allocation table: 109 in the header, the rest in a chain.
        var tables = (0..<109).map { u32(76 + $0 * 4) }
        var next = u32(68)
        var guardCount = 0
        while next < 0xFFFF_FFFA, guardCount <= sectorCount {
            let at = (Int(next) + 1) * sectorSize
            guard at + sectorSize <= bytes.count else { break }
            tables += (0..<(sectorSize / 4 - 1)).map { u32(at + $0 * 4) }
            next = u32(at + sectorSize - 4)
            guardCount += 1
        }
        var table: [UInt32] = []
        for t in tables where t < 0xFFFF_FFFA {
            let at = (Int(t) + 1) * sectorSize
            guard at + sectorSize <= bytes.count, table.count <= sectorCount + sectorSize else { continue }
            for n in 0..<(sectorSize / 4) { table.append(u32(at + n * 4)) }
        }
        fat = table
        let directory = chain(Int(u32(48)))
        var root: (start: Int, size: Int)?
        for at in stride(from: 0, to: directory.count - 127, by: 128) {
            let length = Int(directory[at + 64]) | Int(directory[at + 65]) << 8
            let type = directory[at + 66]
            guard length >= 2, length <= 64, type == 2 || type == 5 else { continue }
            let units = stride(from: at, to: at + length - 2, by: 2).map { UInt16(directory[$0]) | UInt16(directory[$0 + 1]) << 8 }
            func value(_ i: Int) -> Int { Int(directory[i]) | Int(directory[i + 1]) << 8 | Int(directory[i + 2]) << 16 | Int(directory[i + 3]) << 24 }
            let place = (start: value(at + 116), size: value(at + 120))
            if type == 5 { root = place } else if entries[String(decoding: units, as: UTF16.self)] == nil { entries[String(decoding: units, as: UTF16.self)] = place }
        }
        if let root { miniStream = Array(chain(root.start).prefix(root.size)) }
        let miniTable = chain(Int(u32(60)))
        mini = stride(from: 0, to: miniTable.count - 3, by: 4).map { (i: Int) -> UInt32 in
            let low: UInt32 = UInt32(miniTable[i]) | UInt32(miniTable[i + 1]) << 8
            let high: UInt32 = UInt32(miniTable[i + 2]) | UInt32(miniTable[i + 3]) << 8
            return low | high << 16
        }
    }

    private func chain(_ start: Int) -> [UInt8] {
        var out: [UInt8] = []
        var at = start
        var steps = 0
        while at >= 0, at < fat.count, steps <= fat.count {
            let from = (at + 1) * sector
            guard from < b.count else { break }
            out += b[from..<min(b.count, from + sector)]
            at = fat[at] < 0xFFFF_FFFA ? Int(fat[at]) : -1
            steps += 1
        }
        return out
    }

    func stream(_ name: String) -> [UInt8]? {
        guard let entry = entries[name] else { return nil }
        if entry.size >= 4096 { return Array(chain(entry.start).prefix(entry.size)) }
        var out: [UInt8] = []
        var at = entry.start
        var steps = 0
        while at >= 0, at < mini.count, steps <= mini.count, out.count < entry.size {
            let from = at * 64
            guard from < miniStream.count else { break }
            out += miniStream[from..<min(miniStream.count, from + 64)]
            at = mini[at] < 0xFFFF_FFFA ? Int(mini[at]) : -1
            steps += 1
        }
        return Array(out.prefix(entry.size))
    }

    /// True if the document inside needs a password, whatever Office version made it.
    var isProtected: Bool {
        if names.contains("EncryptedPackage") || names.contains("EncryptedSummary") { return true }
        if let word = stream("WordDocument"), word.count > 12 { return word[11] & 1 != 0 }
        if let user = stream("Current User"), user.count > 16 { return Array(user[12..<16]) == [0xDF, 0xC4, 0xD1, 0xF3] }
        if let book = stream("Workbook") {
            var at = 0
            // The password record sits near the start, before any content.
            for _ in 0..<40 where at + 4 <= book.count {
                if Int(book[at]) | Int(book[at + 1]) << 8 == 0x2F { return true }
                at += 4 + (Int(book[at + 2]) | Int(book[at + 3]) << 8)
            }
        }
        return false
    }
}
