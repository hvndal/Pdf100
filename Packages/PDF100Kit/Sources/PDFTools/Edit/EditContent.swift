import CoreGraphics
import Foundation
import QPDFKit
import ToolModel

/// A line of text or a picture that is part of a page.
public struct EditableItem: Identifiable, Sendable {
    public enum Kind: Sendable, Hashable { case text(String), image }
    public let id: String
    public let kind: Kind
    public let rect: PageMark.Rect
    public let fontSize: Double
    public let isBold: Bool
}

/// Lists what the "Edit text and images" tool can change.
public enum EditableContent {
    public static func items(_ file: InputFile, page: Int) throws -> [EditableItem] {
        let doc = try PDFSource.structure(file)
        guard page >= 0, page < doc.pageCount else { return [] }
        let content = try PageContent(document: doc, page: page, paths: false)
        let g = doc.geometry(ofPage: page)
        return images(content, g).map { n, box in EditableItem(id: "image-\(n)", kind: .image, rect: g.rect(box), fontSize: 0, isBold: false) }
            + lines(content, g).map { n, line in EditableItem(id: "text-\(n)", kind: .text(line.text), rect: g.rect(line.box), fontSize: line.size, isBold: content.glyphs[line.glyphs[0]].font.isBold) }
    }

    /// Lines a person can see. The hidden text of a scan is left alone: changing it would not change the picture.
    static func lines(_ content: PageContent, _ g: PageGeometry) -> [(Int, ContentLine)] {
        let visible = g.visible
        return content.lines(includeInvisible: false).enumerated().filter { _, l in
            !l.glyphs.isEmpty && !l.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && l.box.overlaps(visible)
        }.map { ($0.offset, $0.element) }
    }
    static func images(_ content: PageContent, _ g: PageGeometry) -> [(Int, ContentRect)] {
        var out: [(Int, ContentRect)] = []
        for (n, image) in content.images.enumerated() {
            let box = image.box
            guard box.width >= 4, box.height >= 4, box.overlaps(g.visible) else { continue }
            out.append((n, box.intersection(g.visible)))
        }
        return out
    }
}

/// Tool 78: changes words and pictures that are already part of a page.
struct EditContentRunner: ToolRunner {
    static let tools: [ToolID] = ["edit-content"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile()
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        var notes = EditSupport.notes(doc)
        let groups = EditSupport.marks(job, pageCount: doc.pageCount)
        guard !groups.isEmpty else { throw ToolError("Nothing was changed yet", "Tap a line of text or a picture on the page first.") }
        let donor = EditSupport.donor(into: doc)
        var texts = 0, pictures = 0
        var added: [(page: Int, marks: [PageMark])] = []
        for (n, group) in groups.enumerated() {
            try Task.checkCancellation()
            let changes = group.marks.filter { m in
                switch m.kind { case .replaceText, .replaceImage: return true; default: return false }
            }
            if !changes.isEmpty {
                let page = Changes(doc: doc, page: group.page, donor: donor)
                try page.apply(changes)
                texts += page.texts; pictures += page.pictures
                notes += page.notes
            }
            let others = group.marks.filter(PlaceMarksRunner.isPlaceable)
            if !others.isEmpty { added.append((page: group.page, marks: others)) }
            job.report(.page(n + 1, of: groups.count))
        }
        if !added.isEmpty { try PlaceMarksRunner.add(added, on: doc) }
        guard texts + pictures > 0 || !added.isEmpty else {
            throw ToolError("Nothing could be changed", notes.first ?? "Open the page again and pick the text or picture once more.")
        }
        let parts = [texts > 0 ? EditSupport.count(texts, "line of text", "lines of text") : nil, pictures > 0 ? EditSupport.count(pictures, "picture", "pictures") : nil].compactMap { $0 }
        let message = parts.isEmpty ? "Your changes are saved." : "\(parts.joined(separator: " and ")) changed."
        let url = try job.save(doc.write(), "\(file.name) edited")
        return ToolResult(files: [url], message: message, notes: uniqueNotes(notes))
    }

    /// The work on one page.
    private final class Changes {
        let doc: QPDFDocument, page: Int, donor: TextEditor.Donor
        var texts = 0, pictures = 0, notes: [String] = []
        init(doc: QPDFDocument, page: Int, donor: @escaping TextEditor.Donor) { self.doc = doc; self.page = page; self.donor = donor }

        func apply(_ marks: [PageMark]) throws {
            let content = try PageContent(document: doc, page: page, paths: false)
            guard content.problems.isDisjoint(with: ["syntax", "nesting", "size"]) else {
                throw ToolError("Page \(page + 1) can't be edited", "Its content is damaged. Repairing the file first may help.", fix: "repair")
            }
            let g = doc.geometry(ofPage: page)
            let editor = TextEditor(content, donor: donor)
            let lines = EditableContent.lines(content, g), images = EditableContent.images(content, g)
            var used: Set<Int> = [], usedImages: Set<Int> = []
            for m in marks {
                let box = g.box(m.rect)
                switch m.kind {
                case let .replaceText(original, new):
                    let known = CJKRadicals.fold(original)
                    let free: [(Int, ContentLine)] = lines.filter { !used.contains($0.0) }
                    let same: [(Int, ContentLine)] = free.filter { $0.1.text == known }
                    let near: [(Int, ContentLine)] = free.filter { $0.1.box.overlaps(box) }
                    guard let hit = Self.nearest(same.isEmpty ? near : same, to: box, box: { $0.1.box }) else {
                        notes.append("“\(short(original))” on page \(page + 1) wasn't found and stays as it was.")
                        continue
                    }
                    used.insert(hit.0)
                    if hit.1.text == new { continue }
                    do { try editor.replace(hit.1, with: new); texts += 1 } catch TextEditor.Failure.unsupportedCharacters(let s) {
                        notes.append("“\(short(s))” on page \(page + 1) couldn't be written, because no font here has all its characters. That line stays as it was.")
                    }
                case let .replaceImage(data):
                    let free: [(Int, ContentRect)] = images.filter { !usedImages.contains($0.0) && $0.1.overlaps(box) }
                    guard let hit = Self.nearest(free, to: box, box: { $0.1 }) else {
                        notes.append("A picture on page \(page + 1) wasn't found and stays as it was.")
                        continue
                    }
                    usedImages.insert(hit.0)
                    try replace(content.images[hit.0], in: content, with: data, geometry: g)
                    pictures += 1
                default: break
                }
            }
            editor.apply()
            if editor.usedSubstitute { notes.append("The original font on page \(page + 1) doesn't include every letter you typed, so those words use a similar one.") }
            check(editor.growth, content, g)
            guard content.isChanged else { return }
            try content.commit()
        }

        private func short(_ s: String) -> String { s.count > 40 ? s.prefix(38) + "…" : s }

        private static func nearest<T>(_ list: [T], to box: ContentRect, box of: (T) -> ContentRect) -> T? {
            func distance(_ x: T) -> Double { let b = of(x); return abs(b.midX - box.midX) + abs(b.midY - box.midY) + abs(b.width - box.width) + abs(b.height - box.height) }
            return list.min { distance($0) < distance($1) }
        }

        /// Longer text keeps its place, so it can run into something or off the page. Say so.
        private func check(_ growth: [(line: ContentLine, by: Double)], _ content: PageContent, _ g: PageGeometry) {
            for (line, by) in growth {
                let d = line.direction, b = line.box
                // Hebrew and Arabic grow to the left.
                let edge = line.startsRight ? line.start : line.end, by = line.startsRight ? -by : by
                var reach = ContentRect(around: [edge, ContentPoint(edge.x + d.x * by, edge.y + d.y * by)])
                if abs(d.x) > abs(d.y) { reach.bottom = min(reach.bottom, b.bottom); reach.top = max(reach.top, b.top) } else { reach.left = min(reach.left, b.left); reach.right = max(reach.right, b.right) }
                if !g.visible.inset(-1).contains(reach) {
                    notes.append("“\(short(line.text))” on page \(page + 1) is now longer than the page is wide, so its end is cut off. Use fewer words there.")
                    continue
                }
                let own = Set(line.glyphs), core = reach.inset(min(reach.width, reach.height) * 0.2)
                let hits = core.isEmpty ? false : content.glyphs.enumerated().contains { i, x in !own.contains(i) && !x.isSpace && !content.shows[x.show].isInvisible && x.box.overlaps(core) }
                if hits { notes.append("The longer text on page \(page + 1) may overlap what stands next to it. Check that line.") }
            }
        }

        private func replace(_ image: ContentImage, in content: PageContent, with data: Data?, geometry g: PageGeometry) throws {
            let scope = content.scopes[image.scope]
            guard let data else { scope.edits[image.op] = ""; return }
            guard let picture = EditSupport.picture(data), picture.width > 0, picture.height > 0 else { throw ToolError("The new picture couldn't be read", "Pick another one.") }
            // Whatever way the old picture was stored, the new one has to look upright.
            let turn = PictureFit.upright(image.matrix.then(g.toDisplay))
            let shown = turn.then(image.matrix)
            let fit = PictureFit.inside(width: shown.scaleX, height: shown.scaleY, picture: Double(picture.width) / Double(picture.height))
            let size = CGSize(width: 100 * Double(picture.width) / Double(max(picture.width, picture.height)), height: 100 * Double(picture.height) / Double(max(picture.width, picture.height)))
            let canvas = try PDFCanvas()
            canvas.page(size) { c in
                c.interpolationQuality = .high
                c.draw(picture, in: CGRect(origin: .zero, size: size))
            }
            let form = try doc.pageAsXObject(from: QPDFDocument(data: canvas.finish()), index: 0)
            let place = PDFMatrix(1 / Double(size.width), 0, 0, 1 / Double(size.height), 0, 0).then(fit).then(turn)
            scope.edits[image.op] = "q \(place.operatorText) \(scope.add(form, category: "/XObject", prefix: "P100X")) Do Q"
        }
    }
}
