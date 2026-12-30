import Foundation

/// Writes a ZIP straight to storage, one file at a time, so hundreds of page pictures never have to be in memory together.
/// Pictures are already compressed, so files go in as they are.
final class ExportZip {
    enum Problem: Error { case tooLarge }
    private let handle: FileHandle
    private var directory = Data()
    private var count = 0
    private var offset = 0
    private let time: Int, day: Int

    init(_ url: URL) throws {
        try Data().write(to: url)
        handle = try FileHandle(forWritingTo: url)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        time = (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
        day = max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
    }

    func add(_ name: String, _ data: Data) throws {
        let path = Data(name.utf8)
        guard count < 65_535, path.count < 65_536, offset + data.count + directory.count + 100_000 < 0xFFFF_FFFF else { throw Problem.tooLarge }
        var common = Data()
        put(20, 2, &common)
        put(path.contains { $0 > 127 } ? 0x0800 : 0, 2, &common)
        put(0, 2, &common); put(time, 2, &common); put(day, 2, &common)
        put(Int(Self.checksum(data)), 4, &common); put(data.count, 4, &common); put(data.count, 4, &common)
        put(path.count, 2, &common); put(0, 2, &common)
        var head = Data()
        put(0x0403_4B50, 4, &head)
        head.append(common); head.append(path)
        put(0x0201_4B50, 4, &directory); put(0x0314, 2, &directory)
        directory.append(common)
        put(0, 2, &directory); put(0, 2, &directory); put(0, 2, &directory)
        put(0o100644 << 16, 4, &directory); put(offset, 4, &directory)
        directory.append(path)
        try handle.write(contentsOf: head)
        try handle.write(contentsOf: data)
        offset += head.count + data.count
        count += 1
    }

    func finish() throws {
        var end = directory
        put(0x0605_4B50, 4, &end); put(0, 4, &end); put(count, 2, &end); put(count, 2, &end)
        put(directory.count, 4, &end); put(offset, 4, &end); put(0, 2, &end)
        try handle.write(contentsOf: end)
        try handle.close()
    }

    private func put(_ value: Int, _ bytes: Int, _ out: inout Data) { for i in 0..<bytes { out.append(UInt8(truncatingIfNeeded: value >> (8 * i))) } }

    private static let table: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }
    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in for b in bytes { c = t[Int((c ^ UInt32(b)) & 255)] ^ (c >> 8) } }
        }
        return c ^ 0xFFFF_FFFF
    }
}
