import Foundation

/// Builds a ZIP file in memory. Entries keep the order they were added in.
public final class ZipWriter {
    private var body = Data()
    private var directory = Data()
    private var names: Set<String> = []
    private var count = 0
    private var problem: FormatError?
    private let time: Int, day: Int

    public init() {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        time = (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
        day = max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
    }

    /// Adds one file. A second file with the same path gets a number, so nothing is lost when the ZIP is opened.
    public func add(_ path: String, _ data: Data, compress: Bool = true) {
        guard problem == nil else { return }
        let name = unique(ZipWriter.clean(path)), nameBytes = Data(name.utf8)
        var stored = data, method = 0
        if compress, data.count > 32, !ZipWriter.isPacked(name) {
            let packed = Deflate.deflate(data)
            if packed.count < data.count { stored = packed; method = 8 }
        }
        guard nameBytes.count < 65536, count < 65535, body.count + stored.count + 65536 < 0xFFFF_FFFF, data.count < 0xFFFF_FFFF else {
            problem = FormatError(.tooLarge, "The ZIP file would be too large. Use fewer or smaller files.")
            return
        }
        let offset = body.count
        var common = Data()
        common.append16(20)
        common.append16(nameBytes.contains { $0 > 127 } ? 0x0800 : 0)
        common.append16(method); common.append16(time); common.append16(day)
        common.append32(Int(CRC32.of(data))); common.append32(stored.count); common.append32(data.count)
        common.append16(nameBytes.count); common.append16(0)
        body.append32(0x0403_4B50); body.append(common); body.append(nameBytes); body.append(stored)
        directory.append32(0x0201_4B50); directory.append16(0x0314); directory.append(common)
        directory.append16(0); directory.append16(0); directory.append16(0)
        directory.append32(0o100644 << 16); directory.append32(offset); directory.append(nameBytes)
        count += 1
    }

    public func finish() throws -> Data {
        if let problem { throw problem }
        guard body.count + directory.count < 0xFFFF_FFFF else { throw FormatError(.tooLarge, "The ZIP file would be too large. Use fewer or smaller files.") }
        var out = body
        out.append(directory)
        out.append32(0x0605_4B50); out.append32(0); out.append16(count); out.append16(count)
        out.append32(directory.count); out.append32(body.count); out.append16(0)
        return out
    }

    private func unique(_ path: String) -> String {
        // Phones and Macs ignore case, so "A.jpg" and "a.jpg" would overwrite each other.
        if names.insert(path.lowercased()).inserted { return path }
        let slash = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        let dot = path[slash...].lastIndex(of: ".") ?? path.endIndex
        var n = 2
        while true {
            let next = "\(path[..<dot]) \(n)\(path[dot...])"
            if names.insert(next.lowercased()).inserted { return next }
            n += 1
        }
    }
    static func clean(_ path: String) -> String {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { $0 != "." && $0 != ".." }
        return parts.isEmpty ? "file" : parts.joined(separator: "/")
    }
    /// Formats that are already compressed only get slower, not smaller.
    private static func isPacked(_ name: String) -> Bool {
        ["jpg", "jpeg", "png", "gif", "webp", "heic", "zip", "mp4", "mov", "mp3", "woff", "woff2"].contains((name as NSString).pathExtension.lowercased())
    }
}

/// Reads a ZIP file. Paths are cleaned, so none can point outside the folder it is unpacked to.
public final class ZipReader {
    private struct Entry { var offset, packed, size, method, flags, crc: Int }
    private let view: ByteView
    private var entries: [String: Entry] = [:]
    private var folded: [String: String] = [:]
    private var counted: Set<String> = []
    private var total = 0
    /// Parts that are there but couldn't be read, and were left out.
    private var damaged: Set<String> = []
    /// Files only, in the order of the ZIP's own list.
    public private(set) var paths: [String] = []

    static let maxTotal = 1 << 30
    static let maxEntry = 512 << 20

    public convenience init(url: URL) throws {
        let data: Data
        do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch { throw FormatError(.damaged, "\(url.lastPathComponent) can't be opened.") }
        try self.init(data)
    }

    private init() { view = ByteView(Data()) }
    /// Holds nothing. For documents that aren't packages.
    static var empty: ZipReader { ZipReader() }

    public init(_ data: Data) throws {
        view = ByteView(data)
        try readDirectory()
    }

    private func readDirectory() throws {
        let v = view
        guard v.count >= 22 else { throw FormatError.truncated }
        var end = -1
        var i = v.count - 22
        let stop = max(0, v.count - 22 - 65535)
        while i >= stop {
            if try v.u8(i) == 0x50, try v.u32(i) == 0x0605_4B50 { end = i; break }
            i -= 1
        }
        guard end >= 0 else { throw FormatError.truncated }
        var count = try v.u16(end + 10), size = try v.u32(end + 12), start = try v.u32(end + 16), tail = end
        if count == 0xFFFF || size == 0xFFFF_FFFF || start == 0xFFFF_FFFF, end >= 20, try v.u32(end - 20) == 0x0706_4B50 {
            var record = try v.u64(end - 12)
            if try record + 56 > v.count || v.u32(record) != 0x0606_4B50 { record = end - 76 }
            guard record >= 0, try v.u32(record) == 0x0606_4B50 else { throw FormatError.truncated }
            count = try v.u64(record + 32); size = try v.u64(record + 40); start = try v.u64(record + 48); tail = record
        }
        guard size <= tail else { throw FormatError.truncated }
        // Something may sit in front of the ZIP data, which moves every offset by the same amount.
        let shift = max(0, tail - size - start)
        var at = start + shift
        if try at + 4 > v.count || (count > 0 && v.u32(at) != 0x0201_4B50) { throw FormatError.truncated }
        for _ in 0..<min(count, v.count / 46 + 1) {
            guard try v.u32(at) == 0x0201_4B50 else { throw FormatError.truncated }
            let flags = try v.u16(at + 8), method = try v.u16(at + 10), crc = try v.u32(at + 16)
            var packed = try v.u32(at + 20), full = try v.u32(at + 24), offset = try v.u32(at + 42)
            let nameLength = try v.u16(at + 28), extraLength = try v.u16(at + 30), commentLength = try v.u16(at + 32)
            let nameData = try v.bytes(at + 46, nameLength)
            if packed == 0xFFFF_FFFF || full == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
                var e = at + 46 + nameLength
                let stop = e + extraLength
                while e + 4 <= stop {
                    let id = try v.u16(e), n = try v.u16(e + 2)
                    if id == 1 {
                        var f = e + 4
                        if full == 0xFFFF_FFFF { full = try v.u64(f); f += 8 }
                        if packed == 0xFFFF_FFFF { packed = try v.u64(f); f += 8 }
                        if offset == 0xFFFF_FFFF { offset = try v.u64(f) }
                        break
                    }
                    e += 4 + n
                }
            }
            at += 46 + nameLength + extraLength + commentLength
            let raw = String(data: nameData, encoding: .utf8) ?? CodePage.dos.decode(nameData)
            if raw.hasSuffix("/") || raw.hasSuffix("\\") || raw.isEmpty { continue }
            let path = ZipWriter.clean(raw)
            if entries[path] == nil { paths.append(path) }
            entries[path] = Entry(offset: offset + shift, packed: packed, size: full, method: method, flags: flags, crc: crc)
            if folded[path.lowercased()] == nil { folded[path.lowercased()] = path }
        }
    }

    public func contains(_ path: String) -> Bool { resolve(path) != nil }
    private func resolve(_ path: String) -> String? {
        if entries[path] != nil { return path }
        let clean = ZipWriter.clean(path)
        return entries[clean] != nil ? clean : folded[clean.lowercased()]
    }

    public func data(_ path: String) throws -> Data {
        guard let key = resolve(path), let e = entries[key] else { throw FormatError(.damaged, "A part of the file is missing: \(path)") }
        guard e.flags & 1 == 0 else { throw FormatError(.protected, "The file has a password. Save a copy without it, then try again.") }
        guard try view.u32(e.offset) == 0x0403_4B50 else { throw FormatError.truncated }
        let start = e.offset + 30 + (try view.u16(e.offset + 26)) + (try view.u16(e.offset + 28))
        let packed = try view.bytes(start, e.packed)
        let out: Data
        switch e.method {
        case 0: out = packed
        case 8:
            let tooLarge = FormatError(.tooLarge, "This file unpacks to more data than the app can handle.")
            guard e.size <= Self.maxEntry else { throw tooLarge }
            let room = counted.contains(key) ? Self.maxEntry : min(Self.maxEntry, Self.maxTotal - total)
            // Real documents stay far under 300 to 1. Small files may pass, since they can't hurt.
            let limit = min(room, max(64 << 20, packed.count * 300))
            guard limit > 0 else { throw tooLarge }
            out = try Deflate.inflate(packed, sizeHint: e.size, limit: limit)
            if counted.insert(key).inserted { total += out.count }
        default: throw FormatError(.unsupported, "This file uses a kind of compression the app can't read.")
        }
        guard Int(CRC32.of(out)) == e.crc else { throw FormatError.truncated }
        return out
    }
    /// For parts that may be left out of a file.
    func optional(_ path: String) -> Data? {
        guard contains(path) else { return nil }
        do { return try data(path) } catch { leaveOut(path); return nil }
    }
    func leaveOut(_ path: String) { damaged.insert(path) }
    /// Tells people about parts that were left out. `known` are those the caller already told them about.
    func damageNotes(except known: Set<String> = []) -> [String] {
        damaged.subtracting(known).isEmpty ? [] : ["Some parts of the file are damaged, so pictures, notes or styles may be missing."]
    }
}
