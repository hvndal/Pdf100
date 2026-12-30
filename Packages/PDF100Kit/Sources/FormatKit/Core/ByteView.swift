import Foundation

/// Bounds checked little endian reads. Everything a binary parser takes from a file goes through here.
struct ByteView {
    let data: Data
    init(_ data: Data) { self.data = data }
    var count: Int { data.count }

    func u8(_ at: Int) throws -> Int {
        guard at >= 0, at < data.count else { throw FormatError.truncated }
        return Int(data[data.startIndex + at])
    }
    func u16(_ at: Int) throws -> Int { try u8(at) | u8(at + 1) << 8 }
    func u32(_ at: Int) throws -> Int { try u16(at) | u16(at + 2) << 16 }
    func u64(_ at: Int) throws -> Int {
        let low = try u32(at), high = try u32(at + 4)
        guard high < 1 << 30 else { throw FormatError.truncated }
        return low | high << 32
    }
    func bytes(_ at: Int, _ count: Int) throws -> Data {
        guard at >= 0, count >= 0, at <= data.count, count <= data.count - at else { throw FormatError.truncated }
        return data.subdata(in: (data.startIndex + at)..<(data.startIndex + at + count))
    }
}

extension FormatError {
    static let truncated = FormatError(.damaged, "The file is damaged or incomplete.")
    static func damaged(_ name: String) -> FormatError {
        FormatError(.damaged, name.isEmpty ? "The file is damaged or isn't the type its name says." : "\(name) is damaged or isn't the type its name says.")
    }
    static func locked(_ name: String) -> FormatError {
        FormatError(.protected, name.isEmpty ? "The file has a password. Save a copy without it, then try again." : "\(name) has a password. Save a copy without it, then try again.")
    }
}

extension Data {
    func hasPrefix(_ bytes: [UInt8]) -> Bool { count >= bytes.count && prefix(bytes.count).elementsEqual(bytes) }
    mutating func append16(_ v: Int) { append(UInt8(truncatingIfNeeded: v)); append(UInt8(truncatingIfNeeded: v >> 8)) }
    mutating func append32(_ v: Int) { append16(v); append16(v >> 16) }
}
