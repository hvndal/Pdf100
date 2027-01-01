import CoreGraphics
import Foundation
import Observation
import ToolModel

/// A file kept in the app's Documents folder, which also shows in the Files app.
struct LibraryItem: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int
    let date: Date
    /// Nil until read, or if the file isn't a PDF.
    var pages: Int?
    var isLocked = false
    var id: String { url.lastPathComponent }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var kind: FileKind? { FileKind.of(extension: url.pathExtension) }
    var input: InputFile { InputFile(url: url) }
    /// True if every word is somewhere in the name, in any order.
    func matches(_ query: String) -> Bool {
        let name = url.lastPathComponent
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { name.localizedStandardContains($0) }
    }
}

/// The person's files. All work happens on copies in this folder; originals elsewhere are never changed.
@MainActor @Observable final class Library {
    private(set) var items: [LibraryItem] = []
    private(set) var isLoading = true
    /// Counts the looks at the folder, so an older one that ends late can't bring back an old list.
    @ObservationIgnored private var looks = 0
    static let folder = URL.documentsDirectory
    static let sharedInbox: URL? = {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.pdf100.app") { return group.appending(path: "Inbox") }
        #if DEBUG && targetEnvironment(simulator)
        // The tests are built without a signature, and without one there is no shared folder.
        return FileManager.default.temporaryDirectory.appending(path: "Shared")
        #else
        return nil
        #endif
    }()

    func refresh() async {
        let folder = Self.folder
        looks += 1
        let mine = looks
        let found = await Task.detached { Self.scan(folder) }.value
        guard mine == looks else { return }
        if found != items { items = found }
        isLoading = false
    }
    nonisolated private static func scan(_ folder: URL) -> [LibraryItem] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            var item = LibraryItem(url: url, size: v.fileSize ?? 0, date: v.contentModificationDate ?? .distantPast)
            if item.kind == .pdf, let d = CGPDFDocument(url as CFURL) { item.isLocked = !d.isUnlocked; item.pages = d.isUnlocked ? d.numberOfPages : nil }
            return item
        }.sorted { $0.date > $1.date }
    }

    /// Copies files in from anywhere, including other apps' folders. Returns the copies. Nothing stays behind if the task is cancelled.
    @discardableResult func add(_ urls: [URL]) async throws -> [InputFile] {
        let folder = Self.folder
        let work = Task.detached { try Self.copy(urls, to: folder) }
        let copies = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        await refresh()
        return copies.map { InputFile(url: $0) }
    }
    /// All or nothing. If one file can't be copied, the copies made before it go away again, so none stay behind unseen.
    nonisolated static func copy(_ urls: [URL], to folder: URL) throws -> [URL] {
        var made: [URL] = []
        do {
            let copies = try urls.map { url -> URL in
                try Task.checkCancellation()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return url }
                let to = free(FileContents.name(for: url), in: folder)
                made.append(to)
                try FileManager.default.copyItem(at: url, to: to)
                try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: to.path)
                return to
            }
            try Task.checkCancellation()
            return copies
        } catch {
            for url in made { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
    /// Saves data such as a photo or a scan as a new file.
    func add(_ data: Data, name: String) async throws -> InputFile {
        let to = Self.free(name, in: Self.folder)
        try data.write(to: to, options: .atomic); await refresh(); return InputFile(url: to)
    }
    func rename(_ item: LibraryItem, to name: String) throws {
        guard let clean = FileNameText.clean(name, for: item.url), clean != item.name else { return }
        try FileManager.default.moveItem(at: item.url, to: Self.free("\(clean).\(item.url.pathExtension)", in: Self.folder))
        Task { await refresh() }
    }
    /// A deleted file. It stays in a hidden folder until the offer to undo is over.
    struct Deleted: Sendable { let name: String; fileprivate let from: URL, now: URL }
    static let bin = FileManager.default.temporaryDirectory.appending(path: "Deleted", directoryHint: .isDirectory)
    @discardableResult func delete(_ item: LibraryItem) throws -> Deleted {
        try FileManager.default.createDirectory(at: Self.bin, withIntermediateDirectories: true)
        let gone = Deleted(name: item.name, from: item.url, now: Self.bin.appending(path: UUID().uuidString))
        try FileManager.default.moveItem(at: gone.from, to: gone.now)
        items.removeAll { $0.id == item.id }
        // A look at the folder that began before this would put it back in the list.
        looks += 1
        Task { await refresh() }
        return gone
    }
    /// Returns true if the file is back.
    func bringBack(_ gone: Deleted) -> Bool {
        // Another file may have taken the name by now.
        let isBack = (try? FileManager.default.moveItem(at: gone.now, to: Self.free(gone.from.lastPathComponent, in: Self.folder))) != nil
        Task { await refresh() }
        return isBack
    }
    static func throwAway(_ gone: [Deleted]) { for g in gone { try? FileManager.default.removeItem(at: g.now) } }

    nonisolated static func free(_ name: String, in folder: URL) -> URL {
        let u = folder.appending(path: name), base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var out = u, n = 2
        while FileManager.default.fileExists(atPath: out.path) { out = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1 }
        return out
    }

    // MARK: Leftovers

    private static var isTidy = false
    /// Removes what earlier runs left behind, for example because the app was closed in the middle of something. Does its work once, at launch.
    static func tidyUp(now: Date = Date()) {
        guard !isTidy else { return }
        isTidy = true
        let temporary = FileManager.default.temporaryDirectory, hour = now.addingTimeInterval(-3600)
        // The offer to undo ended with the earlier run.
        remove(from: bin, before: now)
        // Newer files in these places may still be on their way in.
        remove(from: temporary.appending(path: "Intake", directoryHint: .isDirectory), before: hour)
        remove(from: temporary, before: hour) { $0.hasPrefix("Scan-") }
        for inbox in handOvers { remove(from: inbox, before: hour) }
        if let sharedInbox { remove(from: sharedInbox, before: hour) { $0.hasPrefix(".") } }
    }
    /// Removes files that have been in a folder since before `date`.
    nonisolated static func remove(from folder: URL, before date: Date, where isLeftover: (String) -> Bool = { _ in true }) {
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? [] where isLeftover(url.lastPathComponent) {
            // When it got here. A copy keeps the other dates of its original, which can be years old.
            guard let arrived = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate, arrived < date else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
    /// The folders where iOS leaves its own copy when another app hands a file over. It never cleans them.
    private static var handOvers: [URL] {
        let temporary = FileManager.default.temporaryDirectory
        let others = ((try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasSuffix("-Inbox") }
        return [folder.appending(path: "Inbox", directoryHint: .isDirectory)] + others
    }
    /// True for a copy that iOS made, so it can go once the file is in the library.
    static func isHandOver(_ url: URL) -> Bool { handOvers.contains { isSame(url.deletingLastPathComponent(), $0) } }
    /// iOS writes the same folder as /var/… and as /private/var/…
    nonisolated static func isSame(_ a: URL, _ b: URL) -> Bool { a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path }
}

/// Tells what a file is from what's in it, for files without an ending that says so.
enum FileContents {
    static func kind(of url: URL) -> FileKind? {
        if let known = FileKind.of(extension: url.pathExtension) { return known }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let head = (try? file.read(upToCount: 1024)) ?? Data()
        // Office files are zip archives. The names of the parts are listed at the end.
        var tail = Data()
        if head.starts(with: Array("PK".utf8)), let size = try? file.seekToEnd() {
            try? file.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
            tail = (try? file.readToEnd()) ?? Data()
        }
        return kind(head: head, tail: tail)
    }
    static func kind(head: Data, tail: Data) -> FileKind? {
        func has(_ text: String, at i: Int = 0) -> Bool { head.dropFirst(i).starts(with: Array(text.utf8)) }
        // Some PDFs have a few stray bytes in front.
        if head.range(of: Data("%PDF-".utf8)) != nil { return .pdf }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpg }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
        if has("GIF8") { return .gif }
        if has("RIFF"), has("WEBP", at: 8) { return .webp }
        if has("ftyp", at: 4), ["heic", "heix", "mif1"].contains(where: { has($0, at: 8) }) { return .heic }
        if has("{\\rtf") { return .rtf }
        guard has("PK") else { return nil }
        if has("mimetypeapplication/epub+zip", at: 30) { return .epub }
        return [("word/document.xml", FileKind.word), ("xl/workbook.xml", .excel), ("ppt/presentation.xml", .powerpoint)].first { tail.range(of: Data($0.0.utf8)) != nil }?.1
    }
    /// The file's name, with the right ending if it had none that says what it is.
    static func name(for url: URL) -> String {
        let name = url.lastPathComponent, old = url.pathExtension
        guard FileKind.of(extension: old) == nil, let ext = kind(of: url)?.extensions.first else { return name }
        // "get.php" has an ending. "Invoice 12.03.2024" has a date.
        let base = old.count <= 5 && old.allSatisfy(\.isLetter) ? url.deletingPathExtension().lastPathComponent : name
        return "\(base).\(ext)"
    }
}
