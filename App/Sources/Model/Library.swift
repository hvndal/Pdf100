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
}

/// The person's files. All work happens on copies in this folder; originals elsewhere are never changed.
@MainActor @Observable final class Library {
    private(set) var items: [LibraryItem] = []
    private(set) var isLoading = true
    static let folder = URL.documentsDirectory
    static let sharedInbox = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.pdf100.app")?.appending(path: "Inbox")

    func refresh() async {
        let folder = Self.folder
        items = await Task.detached { Self.scan(folder) }.value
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

    /// Copies files in from anywhere, including other apps' folders. Returns the copies.
    @discardableResult func add(_ urls: [URL]) async throws -> [InputFile] {
        let folder = Self.folder
        let copies = try await Task.detached { try Self.copy(urls, to: folder) }.value
        await refresh()
        return copies.map { InputFile(url: $0) }
    }
    /// All or nothing. If one file can't be copied, the copies made before it go away again, so none stay behind unseen.
    nonisolated static func copy(_ urls: [URL], to folder: URL) throws -> [URL] {
        var made: [URL] = []
        do {
            return try urls.map { url -> URL in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return url }
                let to = free(url.lastPathComponent, in: folder)
                made.append(to)
                try FileManager.default.copyItem(at: url, to: to)
                try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: to.path)
                return to
            }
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
        guard let clean = FileNameText.clean(name), clean != item.name else { return }
        try FileManager.default.moveItem(at: item.url, to: Self.free("\(clean).\(item.url.pathExtension)", in: Self.folder))
        Task { await refresh() }
    }
    /// Removes a file and returns a way to bring it back, which says if that worked.
    func delete(_ item: LibraryItem) throws -> @MainActor () -> Bool {
        let bin = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.moveItem(at: item.url, to: bin)
        items.removeAll { $0.id == item.id }
        return { [weak self] in
            // Another file may have taken the name by now.
            let isBack = (try? FileManager.default.moveItem(at: bin, to: Self.free(item.url.lastPathComponent, in: Self.folder))) != nil
            Task { await self?.refresh() }
            return isBack
        }
    }
    nonisolated static func free(_ name: String, in folder: URL) -> URL {
        let u = folder.appending(path: name), base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var out = u, n = 2
        while FileManager.default.fileExists(atPath: out.path) { out = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1 }
        return out
    }
}
