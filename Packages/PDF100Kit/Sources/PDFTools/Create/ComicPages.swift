import FormatKit
import Foundation

/// A folder that is deleted when nothing uses it any more.
private final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("comic-" + UUID().uuidString, isDirectory: true)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Finds the pages of a comic book archive and what the book says about itself.
struct ComicPages {
    /// In reading order. Data is loaded one page at a time.
    let paths: [String]
    var title = ""
    /// Manga is read from right to left.
    var readsRightToLeft = false
    private let load: (String) throws -> Data

    init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        let head = try handle.read(upToCount: 8) ?? Data()
        try handle.close()
        let names: [String]
        // Many .cbr files are really ZIP and the other way round, so the content decides.
        if head.starts(with: Data("PK".utf8)) {
            let zip = try ZipReader(url: url)
            names = zip.paths
            load = { try zip.data($0) }
        } else if head.starts(with: Data("Rar!".utf8)) {
            // A RAR can only be read from start to end, so its pages wait on disk. All of them at once are too much for memory.
            let folder = try TemporaryFolder(), entries = try RarReader.extract(url, to: folder.url)
            names = entries.map(\.path)
            let files = Dictionary(entries.map { ($0.path, $0.file) }, uniquingKeysWith: { a, _ in a })
            load = { path in
                try withExtendedLifetime(folder) {
                    guard let file = files[path] else { throw FormatError(.damaged, "A page is missing.") }
                    return try Data(contentsOf: file)
                }
            }
        } else if head.starts(with: [0x37, 0x7A, 0xBC, 0xAF]) {
            throw FormatError(.unsupported, "It's a 7z archive. Save it as CBZ or CBR first.")
        } else {
            throw FormatError(.unsupported, "It isn't a comic book archive.")
        }
        paths = Self.pages(names)
        if let info = names.first(where: { ($0 as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }), let data = try? load(info) { read(TextDecoding.string(data)) }
    }

    func data(_ path: String) throws -> Data { try load(path) }

    /// Pictures only, page 2 before page 10.
    static func pages(_ names: [String]) -> [String] {
        let kinds: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "heif", "avif", "jxl"]
        return names.filter { path in
            let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
            guard let last = parts.last, !path.hasSuffix("/"), kinds.contains((String(last) as NSString).pathExtension.lowercased()) else { return false }
            return !parts.contains { $0 == "__MACOSX" || $0.hasPrefix(".") }
        }.sorted(by: comesBefore)
    }
    private static func comesBefore(_ a: String, _ b: String) -> Bool {
        // Folder by folder, so that a chapter's pages stay together.
        let x = a.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init), y = b.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        for (p, q) in zip(x, y) {
            let order = p.compare(q, options: [.numeric, .caseInsensitive], range: nil, locale: nil)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return x.count != y.count ? x.count < y.count : a < b
    }

    private mutating func read(_ xml: String) {
        func value(_ tag: String) -> String {
            (PageSource.first("<\(tag)>([^<]*)</\(tag)>", in: xml) ?? "").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let series = value("Series"), number = value("Number"), name = value("Title")
        title = [series + (series.isEmpty || number.isEmpty ? "" : " \(number)"), name].filter { !$0.isEmpty }.joined(separator: ": ")
        readsRightToLeft = value("Manga") == "YesAndRightToLeft"
    }
}
