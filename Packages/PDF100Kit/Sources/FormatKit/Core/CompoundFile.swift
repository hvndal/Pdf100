import Foundation

/// OLE compound file: the container of Outlook messages and old Office files. Read only.
final class CompoundFile {
    static let magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    final class Entry {
        let name: String, isStorage: Bool, start: Int, size: Int
        fileprivate(set) var children: [Entry] = []
        fileprivate let left, right, child: Int
        fileprivate init(name: String, isStorage: Bool, start: Int, size: Int, left: Int, right: Int, child: Int) {
            self.name = name; self.isStorage = isStorage; self.start = start; self.size = size; self.left = left; self.right = right; self.child = child
        }
        func child(_ name: String) -> Entry? { children.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    }
    private let view: ByteView
    private let sectorSize, miniSize, cutoff: Int
    private var fat: [Int] = [], miniFat: [Int] = []
    private var miniStream = Data()
    private(set) var root: Entry

    init(_ data: Data) throws {
        guard data.hasPrefix(CompoundFile.magic) else { throw FormatError.truncated }
        let v = ByteView(data)
        view = v
        let shift = try v.u16(30), miniShift = try v.u16(32)
        guard shift == 9 || shift == 12, miniShift == 6 else { throw FormatError.truncated }
        sectorSize = 1 << shift; miniSize = 64; cutoff = try v.u32(56)
        root = Entry(name: "", isStorage: true, start: 0, size: 0, left: -1, right: -1, child: -1)
        let sectors = data.count / sectorSize + 1

        var tables: [Int] = []
        for i in 0..<109 { let s = try v.u32(76 + 4 * i); if s < 0xFFFF_FFFC { tables.append(s) } }
        var next = try v.u32(68), guardCount = 0
        while next < 0xFFFF_FFFC, guardCount <= sectors {
            let at = (next + 1) * sectorSize
            for i in 0..<(sectorSize / 4 - 1) { let s = try v.u32(at + 4 * i); if s < 0xFFFF_FFFC { tables.append(s) } }
            next = try v.u32(at + sectorSize - 4); guardCount += 1
        }
        guard tables.count <= sectors else { throw FormatError.truncated }
        for t in tables { try fat.append(contentsOf: numbers(try sector(t))) }

        let directory = try chain(from: try v.u32(48), limit: data.count)
        let entries = try readEntries(ByteView(directory))
        guard let top = entries.first ?? nil else { throw FormatError.truncated }
        root = top
        var visited = Set<Int>()
        attach(entries, to: top, from: top.child, depth: 0, &visited)
        miniFat = try numbers(try chain(from: try v.u32(60), limit: data.count))
        miniStream = try chain(from: top.start, limit: data.count)
    }

    private func numbers(_ d: Data) throws -> [Int] { let v = ByteView(d); return try (0..<(d.count / 4)).map { try v.u32($0 * 4) } }
    private func sector(_ n: Int) throws -> Data {
        let at = (n + 1) * sectorSize
        guard at < view.count else { throw FormatError.truncated }
        // Some writers leave the last sector short.
        var d = try view.bytes(at, min(sectorSize, view.count - at))
        if d.count < sectorSize { d.append(Data(count: sectorSize - d.count)) }
        return d
    }
    private func chain(from start: Int, limit: Int) throws -> Data {
        var out = Data(), s = start
        while s < 0xFFFF_FFFC {
            guard s < fat.count, out.count <= limit + sectorSize else { throw FormatError.truncated }
            out.append(try sector(s)); s = fat[s]
        }
        return out
    }
    private func readEntries(_ v: ByteView) throws -> [Entry?] {
        try (0..<(v.count / 128)).map { i in
            let at = i * 128, kind = try v.u8(at + 66)
            guard kind == 1 || kind == 2 || kind == 5 else { return nil }
            let length = min(max(try v.u16(at + 64) - 2, 0), 62)
            func id(_ o: Int) throws -> Int { let n = try v.u32(at + o); return n >= 0xFFFF_FFFA ? -1 : n }
            return Entry(name: TextDecoding.utf16(try v.bytes(at, length), bigEndian: false), isStorage: kind != 2, start: try v.u32(at + 116), size: try v.u32(at + 120),
                         left: try id(68), right: try id(72), child: try id(76))
        }
    }
    private func attach(_ all: [Entry?], to parent: Entry, from index: Int, depth: Int, _ visited: inout Set<Int>) {
        var pending = [index]
        while let i = pending.popLast() {
            guard i >= 0, i < all.count, let e = all[i], visited.insert(i).inserted else { continue }
            parent.children.append(e)
            pending.append(e.left); pending.append(e.right)
            if e.isStorage, depth < 32 { attach(all, to: e, from: e.child, depth: depth + 1, &visited) }
        }
    }

    func data(_ e: Entry) throws -> Data {
        guard e.size <= view.count else { throw FormatError.truncated }
        if e.size >= cutoff {
            let d = try chain(from: e.start, limit: e.size)
            guard d.count >= e.size else { throw FormatError.truncated }
            return d.prefix(e.size)
        }
        var out = Data(), s = e.start
        while out.count < e.size {
            guard s >= 0, s < miniFat.count, s * miniSize < miniStream.count else { throw FormatError.truncated }
            out.append(miniStream.dropFirst(s * miniSize).prefix(miniSize)); s = miniFat[s]
        }
        return out.prefix(e.size)
    }
    func stream(_ name: String, in storage: Entry? = nil) -> Data? {
        guard let e = (storage ?? root).child(name), !e.isStorage else { return nil }
        return try? data(e)
    }
}
