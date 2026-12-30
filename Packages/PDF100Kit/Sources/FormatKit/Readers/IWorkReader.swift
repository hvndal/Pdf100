import Foundation

/// What a Pages, Numbers or Keynote file shows of itself: all pages as a PDF, or a picture of the first page.
public enum IWorkPreview { case pdf(Data), image(Data) }

public enum IWorkReader {
    /// - url: The file, or its folder if it was saved as a package.
    public static func preview(_ url: URL) throws -> IWorkPreview {
        let name = url.lastPathComponent
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw FormatError.damaged(name) }
        var parts: [String: () -> Data?] = [:]
        if isFolder.boolValue {
            let root = url.resolvingSymlinksInPath().path
            guard let list = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { throw FormatError.damaged(name) }
            for case let file as URL in list {
                // Links could lead out of the package.
                guard let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true, (v.fileSize ?? 0) < 1 << 30, parts.count < 100_000 else { continue }
                let path = file.resolvingSymlinksInPath().path
                guard path.hasPrefix(root + "/") else { continue }
                parts[String(path.dropFirst(root.count + 1))] = { try? Data(contentsOf: file, options: .mappedIfSafe) }
            }
        } else {
            let zip: ZipReader
            do { zip = try ZipReader(url: url) } catch let e as FormatError where e.reason == .damaged { throw FormatError.damaged(name) }
            for p in zip.paths { parts[p] = { zip.optional(p) } }
        }
        func has(_ end: String) -> Bool { parts.keys.contains { $0.lowercased().hasSuffix(end) } }
        guard has(".iwa") || has("index.zip") || has(".apxl") || has("index.xml") || has("index.xml.gz") || has(".iwph") || has("preview.jpg") || has("preview.pdf") || has("thumbnail.jpg") else {
            throw FormatError(.unsupported, "\(name) isn't a Pages, Numbers or Keynote file.")
        }
        // The hint for the password only exists in files that have one.
        if has(".iwph") { throw FormatError.locked(name) }
        for (path, load) in parts.sorted(by: { $0.key < $1.key }) where path.lowercased().hasSuffix("quicklook/preview.pdf") || path.lowercased() == "preview.pdf" {
            if let d = load(), d.prefix(1024).range(of: Data("%PDF-".utf8)) != nil { return .pdf(d) }
        }
        var best: (data: Data, pixels: Int)?
        for (path, load) in parts {
            let file = path.lowercased().split(separator: "/").last ?? ""
            guard file.hasPrefix("preview") || file.hasPrefix("thumbnail"), ["jpg", "jpeg", "png", "tiff"].contains((String(file) as NSString).pathExtension), let d = load(), Picture.type(d) != nil else { continue }
            let pixels = Picture.size(d).map { $0.width * $0.height } ?? 1
            if pixels > best?.pixels ?? 0 { best = (d, pixels) }
        }
        if let best { return .image(best.data) }
        throw FormatError(.unsupported, "\(name) was saved without a preview. Open it in its own app and export it as PDF.")
    }
}
