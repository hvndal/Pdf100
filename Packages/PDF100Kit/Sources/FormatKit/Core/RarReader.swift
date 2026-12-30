import CArchive
import Foundation

public enum RarReader {
    /// Every file in a RAR archive, in the archive's own order. Reads RAR 4 and RAR 5.
    public static func entries(_ url: URL) throws -> [(path: String, data: Data)] {
        var out: [(path: String, data: Data)] = []
        try unpack(url) { path, next in
            var data = Data()
            while let piece = try next() { data.append(piece) }
            out.append((path, data))
        }
        return out
    }

    /// Unpacks every file into `folder` under a name of its own, for archives too large for memory.
    public static func extract(_ url: URL, to folder: URL) throws -> [(path: String, file: URL)] {
        var out: [(path: String, file: URL)] = []
        try unpack(url) { path, next in
            let file = folder.appendingPathComponent("\(out.count)")
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            while let piece = try next() { try handle.write(contentsOf: piece) }
            out.append((path, file))
        }
        return out
    }

    /// Calls `store` for each file. It has to ask for pieces of the content until there are none left.
    private static func unpack(_ url: URL, _ store: (_ path: String, _ next: () throws -> Data?) throws -> Void) throws {
        _ = utf8Locale
        guard let a = archive_read_new() else { throw FormatError(.damaged, "\(url.lastPathComponent) can't be opened.") }
        defer { archive_read_free(a) }
        archive_read_support_format_rar(a)
        archive_read_support_format_rar5(a)
        let opened = url.withUnsafeFileSystemRepresentation { path in archive_read_open_filename(a, path, 65536) }
        guard opened == 0 else { throw problem(a, url) }
        var total = 0, count = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 18)
        var entry: OpaquePointer?
        while true {
            let status = archive_read_next_header(a, &entry)
            if status == 1 { break }
            guard status == 0 || status == -20, let entry else { throw problem(a, url) }
            if archive_entry_is_encrypted(entry) != 0 { throw FormatError.locked(url.lastPathComponent) }
            // 0o100000 is a regular file. Folders and links have nothing to read.
            guard Int(archive_entry_filetype(entry)) & 0o170000 == 0o100000 else { continue }
            let path = ZipWriter.clean(name(entry) ?? String(format: "file %04d", count + 1))
            try store(path) {
                try Task.checkCancellation()
                let n = buffer.withUnsafeMutableBytes { archive_read_data(a, $0.baseAddress, $0.count) }
                if n == 0 { return nil }
                guard n > 0 else { throw problem(a, url) }
                total += n
                guard total <= ZipReader.maxTotal else { throw FormatError(.tooLarge, "\(url.lastPathComponent) unpacks to more data than the app can handle.") }
                return Data(buffer[..<n])
            }
            count += 1
        }
        guard count > 0 else { throw FormatError.damaged(url.lastPathComponent) }
    }

    /// libarchive converts file names through the C locale, which knows only ASCII until a UTF-8 one is chosen.
    private static let utf8Locale: Bool = ["UTF-8", "en_US.UTF-8", "C.UTF-8"].contains { (name: String) in setlocale(LC_CTYPE, name) != nil }

    private static func name(_ entry: OpaquePointer) -> String? {
        if let p = archive_entry_pathname_utf8(entry) { return String(cString: p) }
        if let w = archive_entry_pathname_w(entry) {
            var s = String.UnicodeScalarView(), i = 0
            while w[i] != 0 { if let u = Unicode.Scalar(UInt32(truncatingIfNeeded: w[i])) { s.append(u) }; i += 1 }
            return String(s)
        }
        if let p = archive_entry_pathname(entry) { return TextDecoding.string(Data(bytes: p, count: strlen(p))) }
        return nil
    }
    private static func problem(_ a: OpaquePointer, _ url: URL) -> FormatError {
        let text = archive_error_string(a).map { String(cString: $0).lowercased() } ?? ""
        if archive_read_has_encrypted_entries(a) > 0 || text.contains("encrypt") || text.contains("passphrase") { return FormatError.locked(url.lastPathComponent) }
        if text.contains("volume") || text.contains("split") { return FormatError(.unsupported, "\(url.lastPathComponent) is one part of a larger archive. Unpack all parts first.") }
        return FormatError.damaged(url.lastPathComponent)
    }
}
