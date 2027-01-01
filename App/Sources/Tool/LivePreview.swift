import Observation
import PDFKit
import PDFTools
import QPDFKit
import SwiftUI
import ToolModel
import UIKit

/// Makes small copies of a file, so previews and estimates run the real tool without touching the whole document.
enum SampleCopy {
    /// `pages` are zero-based. Nil adds an empty page of the same size.
    static func make(_ file: InputFile, pages: [Int?], in folder: URL) throws -> InputFile {
        let document = try PDFSource.structure(file)
        let count = document.pageCount
        guard count > 0 else { throw ToolError.damaged }
        let real = pages.compactMap { $0 }.first ?? 0
        try document.selectPages(pages.map { min($0 ?? real, count - 1) })
        for (i, page) in pages.enumerated() where page == nil {
            let empty = document.page(i)
            empty["/Contents"] = nil
            empty["/Annots"] = nil
        }
        let url = folder.appendingPathComponent("\(UUID().uuidString).pdf")
        try document.write(to: url)
        return InputFile(url: url, name: file.name)
    }
}

/// The picture above the options of tools that change how a page looks. It is made by the tool itself.
@MainActor @Observable final class LivePreview {
    private(set) var image: UIImage?
    private(set) var isSlow = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var folder = JobFolder()
    /// The last sample, kept because most changes don't need other pages.
    @ObservationIgnored private var sample: (source: InputFile, pages: [Int?], copy: InputFile)?

    /// Call on every change. Only the last one within a quarter of a second does any work.
    func update(_ tool: Tool, file: InputFile, values: OptionValues, pageCount: Int, isReady: Bool) {
        task?.cancel()
        task = Task {
            if image != nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let timer = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { isSlow = true } }
            defer { timer.cancel(); if !Task.isCancelled { isSlow = false } }
            let plan = PreviewPlan(tool.id, values, pageCount: pageCount)
            // Until the options make sense, or if the tool can't handle this page, the page is shown as it is.
            var result: UIImage?
            if isReady { result = await draw(tool, file, values, plan) }
            if result == nil, !Task.isCancelled { result = await Thumbnails.shared.image(for: file, page: plan.pages.first.flatMap { $0 } ?? 0, width: 180) }
            guard !Task.isCancelled, let result else { return }
            withAnimation(Motion.quick) { image = result }
        }
    }
    func stop() { task?.cancel() }

    private func draw(_ tool: Tool, _ file: InputFile, _ values: OptionValues, _ plan: PreviewPlan) async -> UIImage? {
        var options = values
        for (key, value) in plan.overrides { options[key] = value }
        let home = folder.url
        do {
            let copy: InputFile
            if let sample, sample.source == file, sample.pages == plan.pages { copy = sample.copy } else {
                copy = try await Task.detached(priority: .userInitiated) { try SampleCopy.make(file, pages: plan.pages, in: home) }.value
                if let old = sample { try? FileManager.default.removeItem(at: old.copy.url) }
                sample = (source: file, pages: plan.pages, copy: copy)
            }
            try Task.checkCancellation()
            let work = home.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let result = try await ToolEngine.run(ToolJob(tool: tool.id, files: [copy], options: options, directory: work))
            guard let output = result.files.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return nil }
            let show = plan.show, scale = max(2, UITraitCollection.current.displayScale)
            let picture = try await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let document = try PDFSource.document(InputFile(url: output))
                guard let page = document.page(at: min(show, document.pageCount - 1)) else { return nil }
                let size = page.displaySize
                return try PageImage.render(page, dpi: 72 * min(210 * scale / max(1, size.width), 164 * scale / max(1, size.height)) * 1.2)
            }.value
            return picture.map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
        } catch { return nil }
    }
}

/// The grey panel with the page in the middle.
struct PreviewPanel: View {
    let preview: LivePreview
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.soft)
            if let image = preview.image {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                    .overlay { Rectangle().strokeBorder(Theme.line, lineWidth: 1) }
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                    .frame(maxWidth: 250, maxHeight: 162).id(ObjectIdentifier(image)).transition(.opacity)
            } else if preview.isSlow { Skeleton(radius: 4).frame(width: 120, height: 160) }
        }
        .frame(height: 190).accessibilityElement(children: .ignore).accessibilityLabel("Preview of the page").accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("preview")
    }
}

/// Works out how small Compress will make a file by compressing a few of its pages for real.
@MainActor @Observable final class SizeEstimate {
    /// By level. Nil inside means it is still being worked out.
    private(set) var texts: [String: String?] = [:]
    /// The file the texts are about, once all of them are there.
    @ObservationIgnored private var done: InputFile?
    /// Counts the estimates, so one that was replaced can't write into the next.
    @ObservationIgnored private var turn = 0

    func start(_ tool: Tool, file: InputFile, facts: FileFacts) async {
        guard done != file else { return }
        turn += 1; done = nil; texts = [:]
        guard let pages = facts.pages, pages > 0, facts.size > 0 else { return }
        let mine = turn, levels = ["light", "balanced", "strong"]
        for l in levels { texts[l] = .some(nil) }
        let folder = JobFolder(), home = folder.url, picks = Array(Set([0, pages / 2, pages - 1])).sorted()
        let copy = try? await Task.detached(priority: .utility, operation: { try SampleCopy.make(file, pages: picks, in: home) }).value
        guard mine == turn else { return }
        guard let sample = copy else { texts = [:]; return }
        let before = ToolRun.size([sample.url])
        for level in levels {
            var options = OptionValues(defaultsFor: tool); options["level"] = .string(level)
            let work = home.appendingPathComponent(level, isDirectory: true)
            let result = try? await ToolEngine.run(ToolJob(tool: tool.id, files: [sample], options: options, directory: work))
            guard mine == turn else { return }
            guard !Task.isCancelled else { texts = [:]; return }
            var text: String?
            if let result, before > 0 {
                let ratio = Double(ToolRun.size(result.files)) / Double(before)
                text = ratio > 0.95 ? "about the same" : "about \(Bytes.text(Int(Double(facts.size) * ratio)))"
            }
            withAnimation(Motion.settle) { if let text { texts[level] = .some(text) } else { texts.removeValue(forKey: level) } }
        }
        done = file
        withExtendedLifetime(folder) {}
    }
}
