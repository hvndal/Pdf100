import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import ToolModel
import UIKit
import UniformTypeIdentifiers

/// The places a file can come from.
enum FileSource: String, Identifiable { case files, photos, camera, paste, web; var id: String { rawValue } }

extension FileKind {
    /// Everything a person can open on its own. A certificate is only useful while signing.
    static let openable: [FileKind] = allCases.filter { $0 != .certificate }
    var types: [UTType] { extensions.compactMap { UTType(filenameExtension: $0) } }
    var icon: String {
        switch self {
        case .pdf: "doc.text"
        case .jpg, .png, .heic, .webp, .tiff, .bmp, .gif: "photo"
        case .svg: "scribble.variable"
        case .epub: "book"
        case .comic: "books.vertical"
        case .html: "globe"
        case .excel, .csv: "tablecells"
        case .powerpoint: "play.rectangle"
        case .email: "envelope"
        case .certificate: "checkmark.seal"
        case .markdown, .text, .rtf, .word, .openDocument, .iWork: "doc.plaintext"
        }
    }
}

extension View {
    /// Opens one source of files directly, copies what the person picks into the app and hands it over.
    func fileSource(_ source: Binding<FileSource?>, kinds: [FileKind], allowsMany: Bool, onPick: @escaping ([InputFile]) -> Void) -> some View {
        modifier(FileSourceModifier(source: source, kinds: kinds, allowsMany: allowsMany, onPick: onPick))
    }
}

@MainActor private struct FileSourceModifier: ViewModifier {
    @Binding var source: FileSource?
    let kinds: [FileKind]
    let allowsMany: Bool
    let onPick: ([InputFile]) -> Void
    @Environment(AppModel.self) private var app
    @State private var photos: [PhotosPickerItem] = []
    @State private var address = ""
    @State private var problem: IntakeProblem?
    @State private var isAdding = false

    func body(content: Content) -> some View {
        pickers(content)
            .overlay { if isAdding { AddingPill().transition(.opacity) } }
            .animation(Motion.quick, value: isAdding)
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                photos = []
                run(expecting: items.count) { try await Intake.photos(items) }
            }
            .onChange(of: source) { _, now in
                if now == .paste { source = nil; run { try await Intake.pasted(limit: allowsMany ? .max : 1, kinds: kinds) } }
                if now == .web { address = "" }
            }
    }
    private func pickers(_ content: Content) -> some View {
        alerts(content)
            .fileImporter(isPresented: shows(.files), allowedContentTypes: contentTypes, allowsMultipleSelection: allowsMany) { picked($0) }
            .photosPicker(isPresented: shows(.photos), selection: $photos, maxSelectionCount: allowsMany ? 100 : 1, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
            .fullScreenCover(isPresented: shows(.camera)) {
                CameraScanView { files in
                    source = nil
                    // Scans are kept like any other file, wherever the scanner saved them.
                    let home = Library.folder.standardizedFileURL
                    if files.allSatisfy({ $0.url.deletingLastPathComponent().standardizedFileURL == home }) { hand(files) } else { run { files.map(\.url) } }
                }
            }
    }
    private func alerts(_ content: Content) -> some View {
        content
            .alert("Add from a web address", isPresented: shows(.web)) {
                TextField("example.com/file.pdf", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Download") { let typed = address; run { try await Intake.download(typed) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The app downloads this one file. Nothing is sent from your iPhone except the address.") }
            .alert(problem?.title ?? "", isPresented: showsProblem, presenting: problem) { _ in
                Button("OK") {}
            } message: { p in Text(p.message) }
    }
    private var showsProblem: Binding<Bool> { Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }) }

    private var contentTypes: [UTType] { let t = kinds.flatMap(\.types); return t.isEmpty ? [.item] : t }
    private func shows(_ s: FileSource) -> Binding<Bool> {
        Binding(get: { source == s }, set: { if !$0, source == s { source = nil } })
    }
    private func picked(_ result: Result<[URL], any Error>) {
        switch result {
        case let .success(urls): run { urls }
        case .failure: problem = IntakeProblem.unreadable
        }
    }
    /// Gathers files, turns pictures into a kind the tool takes if needed, copies them in and hands them over.
    /// `photos` is how many were picked, to tell the person if some of them couldn't be loaded.
    private func run(expecting photos: Int = 0, _ gather: @escaping () async throws -> [URL]) {
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                let found = try await gather()
                let fitted = await Intake.fit(found, to: kinds)
                guard !fitted.isEmpty else { problem = found.isEmpty ? IntakeProblem.nothing : IntakeProblem.wrongKind(kinds); return }
                let files = try await app.library.add(allowsMany ? fitted : Array(fitted.prefix(1)))
                Intake.cleanUp(found + fitted)
                if let note = Wording.leftOut(photos: max(0, photos - found.count), otherKinds: found.count - fitted.count) { app.say(note) }
                hand(files)
            } catch let p as IntakeProblem { problem = p } catch { problem = IntakeProblem.unreadable }
        }
    }
    private func hand(_ files: [InputFile]) {
        guard !files.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        onPick(files)
    }
}

private struct AddingPill: View {
    var body: some View {
        HStack(spacing: 10) { ProgressView(); Text("Adding").font(.rowTitle).foregroundStyle(Theme.ink) }
            .padding(.horizontal, 20).frame(height: 52)
            .background(Theme.card, in: .capsule).overlay { Capsule().strokeBorder(Theme.line) }
            .shadow(color: .black.opacity(0.1), radius: 16, y: 6)
            .accessibilityElement(children: .combine)
    }
}

/// What went wrong while adding a file, in plain words.
struct IntakeProblem: Error, Equatable {
    let title: String, message: String
    static let unreadable = IntakeProblem(title: "That file couldn't be added", message: "It may still be downloading from iCloud, or your iPhone may be full. Check it in the Files app and try again.")
    static let nothing = IntakeProblem(title: "There's nothing to paste", message: "Copy a file or a picture in another app, then come back.")
    static let address = IntakeProblem(title: "That address doesn't look right", message: "Check it for typing mistakes. It should look like example.com/file.pdf.")
    static let offline = IntakeProblem(title: "The download didn't work", message: "Check your connection and the address, then try again.")
    static let page = IntakeProblem(title: "That link opens a web page, not a file", message: "To save the page itself, use the Web page to PDF tool.")
    static func wrongKind(_ kinds: [FileKind]) -> IntakeProblem {
        let names = kinds.prefix(4).map { "." + ($0.extensions.first ?? "") }.joined(separator: ", ")
        return IntakeProblem(title: "That kind of file won't work here", message: kinds.count > 4 ? "Pick a PDF, a picture or an Office file." : "Pick a file ending in \(names).")
    }
}

/// Turns what was picked, pasted or downloaded into files.
enum Intake {
    private static func scratch() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: "Intake/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Removes the temporary copies made here. Files from other places are left alone.
    static func cleanUp(_ urls: [URL]) {
        for u in urls where u.path.contains("/Intake/") { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
    }
    static func store(_ url: URL, named name: String? = nil) throws -> URL {
        let to = try scratch().appending(path: name ?? url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: to)
        return to
    }

    // MARK: Photos
    static func photos(_ items: [PhotosPickerItem]) async throws -> [URL] {
        var urls: [URL] = []
        for item in items { if let p = try? await item.loadTransferable(type: PickedPhoto.self) { urls.append(p.url) } }
        guard !urls.isEmpty else { throw IntakeProblem(title: "The photos couldn't be added", message: "They may still be downloading from iCloud. Check your connection and try again.") }
        return urls
    }

    // MARK: Paste
    @MainActor static func pasted(limit: Int, kinds: [FileKind]) async throws -> [URL] {
        let providers = UIPasteboard.general.itemProviders
        var urls: [URL] = []
        for p in providers.prefix(limit) {
            let known = p.registeredTypeIdentifiers.compactMap { id -> (id: String, kind: FileKind, ext: String)? in
                guard let type = UTType(id) else { return nil }
                // Copied words have no file ending of their own.
                guard let ext = type.preferredFilenameExtension ?? (type.conforms(to: .plainText) ? "txt" : nil), let kind = FileKind.of(extension: ext) else { return nil }
                return (id, kind, ext)
            }
            guard let best = known.first(where: { kinds.contains($0.kind) }) ?? known.first, let data = await data(of: p, best.id) else { continue }
            let name = p.suggestedName.map { ($0.replacingOccurrences(of: "/", with: "-") as NSString).deletingPathExtension } ?? "Pasted"
            let to = try scratch().appending(path: "\(name).\(best.ext)")
            try data.write(to: to)
            urls.append(to)
        }
        guard !urls.isEmpty else { throw IntakeProblem.nothing }
        return urls
    }
    @MainActor private static func data(of provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { (done: CheckedContinuation<Data?, Never>) in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in done.resume(returning: data) }
        }
    }

    // MARK: Web
    static func download(_ typed: String) async throws -> [URL] {
        guard let address = WebAddress.url(from: typed) else { throw IntakeProblem.address }
        let got: (URL, URLResponse)
        do { got = try await URLSession.shared.download(from: address) } catch { throw IntakeProblem.offline }
        let file = got.0, response = got.1
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw IntakeProblem.offline }
        let suggested = response.suggestedFilename ?? address.lastPathComponent
        var name = suggested
        if FileKind.of(extension: (suggested as NSString).pathExtension) == nil, let mime = response.mimeType, let ext = UTType(mimeType: mime)?.preferredFilenameExtension {
            name = "\((suggested as NSString).deletingPathExtension).\(ext)"
        }
        if FileKind.of(extension: (name as NSString).pathExtension) == .html { throw IntakeProblem.page }
        return [try store(file, named: name)]
    }

    // MARK: Fitting pictures
    /// Keeps files of the right kind. Pictures of another kind are converted if the tool takes pictures at all.
    static func fit(_ urls: [URL], to kinds: [FileKind]) async -> [URL] {
        await Task.detached { urls.compactMap { url -> URL? in
            guard let kind = FileKind.of(extension: url.pathExtension) else { return nil }
            if kinds.isEmpty || kinds.contains(kind) { return url }
            guard FileKind.images.contains(kind), let target = [FileKind.jpg, .png, .heic].first(where: kinds.contains) else { return nil }
            return convert(url, to: target)
        } }.value
    }
    /// A copy of a picture in another format, turned the right way up. See-through areas become white in formats without them.
    static func convert(_ url: URL, to kind: FileKind) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let image = UIImage(contentsOfFile: url.path), image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = kind != .png
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let flat = UIGraphicsImageRenderer(size: size, format: format).image { c in
            if kind != .png { UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size)) }
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let data: Data? = kind == .png ? flat.pngData() : kind == .heic ? flat.heicData() : flat.jpegData(compressionQuality: 0.92)
        guard let data, let folder = try? scratch() else { return nil }
        let to = folder.appending(path: "\(url.deletingPathExtension().lastPathComponent).\(kind.rawValue)")
        do { try data.write(to: to) } catch { return nil }
        return to
    }
}

/// Copies a picked photo to a file without holding it in memory.
struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in PickedPhoto(url: try Intake.store(received.file)) }
    }
}
